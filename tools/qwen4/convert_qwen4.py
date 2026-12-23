#!/usr/bin/env python3
"""Convert a Qwen4 MoE BF16 checkpoint (e.g. Qwen/Qwen4-35B-A3B) to Flash-MoE files.

Output directory:
  config.json             original config + a "flashmoe" section (format, n-gram hash constants)
  model_weights.bin/.json non-expert weights (MLX4 / Q8_0 / BF16 / F32), 64-byte aligned
  packed_experts/layer_XX.bin   routed experts, MLX4, Qwen3.5 Flash-MoE layout
  ngram/head_XX.bin       PLE n-gram table, one file per hash head, 72-byte MLX4 rows
  qsa_indexer.bin         sparse-attention indexer (which earlier tokens to attend to past indexer_budget)
  quant_report.json       per-tensor quantization error

The source is either a local directory with model.safetensors.index.json or a
Hugging Face repo id; a repo is read with HTTP range requests, so no copy of
the 113 GB checkpoint is ever stored. With --upload-repo every finished file is
uploaded (and with --delete-uploaded removed locally); a rerun skips files that
are already in the repo with the right size.

Skipped: vision tower, MTP head. A model converted before the indexer was supported only
needs the one small file: --parts indexer. Without it the engine attends to every token.
"""

from __future__ import annotations

import argparse
import concurrent.futures as cf
import json
import os
import re
import struct
import sys
import threading
import time
import urllib.request
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import q4format as qf  # noqa: E402

ALIGN = 64


def log(*a):
    print(time.strftime("%H:%M:%S"), *a, flush=True)


# ----------------------------------------------------------------------------
# Tensor sources
# ----------------------------------------------------------------------------

class Source:
    """Reads tensors from safetensors shards, locally or via HTTP ranges."""

    def __init__(self, src: str, revision: str = "main", token: str | None = None, threads: int = 8):
        self.src = src
        self.local = os.path.isdir(src)
        self.revision = revision
        self.token = token
        self.pool = cf.ThreadPoolExecutor(max_workers=threads)
        self.index = json.loads(self._read_small("model.safetensors.index.json"))["weight_map"]
        self.headers: dict[str, tuple[dict, int]] = {}
        self.bytes_read = 0
        self._lock = threading.Lock()

    # -- raw access ---------------------------------------------------------
    def _url(self, fname: str) -> str:
        return f"https://huggingface.co/{self.src}/resolve/{self.revision}/{fname}"

    def _req(self, fname: str, start: int | None = None, end: int | None = None) -> bytes:
        headers = {"User-Agent": "flashmoe-convert/1"}
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"
        if start is not None:
            headers["Range"] = f"bytes={start}-{end - 1}"
        last = None
        for attempt in range(8):
            try:
                req = urllib.request.Request(self._url(fname), headers=headers)
                with urllib.request.urlopen(req, timeout=120) as r:
                    data = r.read()
                if start is not None and len(data) != end - start:
                    raise IOError(f"short read {len(data)} != {end - start}")
                return data
            except Exception as e:  # noqa: BLE001 - network errors of all kinds are retried
                last = e
                time.sleep(min(60, 2 ** attempt))
        raise RuntimeError(f"failed to read {fname} [{start}:{end}]: {last}")

    def _read_small(self, fname: str) -> bytes:
        if self.local:
            return Path(self.src, fname).read_bytes()
        return self._req(fname)

    def read_range(self, fname: str, start: int, end: int) -> bytes:
        n = end - start
        with self._lock:
            self.bytes_read += n
        if self.local:
            with open(Path(self.src, fname), "rb") as f:
                f.seek(start)
                return f.read(n)
        chunk = 64 << 20
        if n <= chunk:
            return self._req(fname, start, end)
        parts = [(s, min(end, s + chunk)) for s in range(start, end, chunk)]
        futs = [self.pool.submit(self._req, fname, s, e) for s, e in parts]
        return b"".join(f.result() for f in futs)

    def header(self, fname: str):
        if fname not in self.headers:
            n = struct.unpack("<Q", self.read_range(fname, 0, 8))[0]
            h = json.loads(self.read_range(fname, 8, 8 + n))
            h.pop("__metadata__", None)
            self.headers[fname] = (h, 8 + n)
        return self.headers[fname]

    def meta(self, name: str):
        fname = self.index[name]
        h, base = self.header(fname)
        m = h[name]
        return fname, base + m["data_offsets"][0], base + m["data_offsets"][1], m["dtype"], m["shape"]

    def get(self, name: str) -> np.ndarray:
        """Return the tensor as float32 (BF16/F32/F16) or int64."""
        fname, s, e, dtype, shape = self.meta(name)
        raw = self.read_range(fname, s, e)
        return decode(raw, dtype, shape)

    def get_rows(self, name: str, r0: int, r1: int) -> np.ndarray:
        """Rows [r0, r1) of a 2-D tensor, as float32."""
        fname, s, e, dtype, shape = self.meta(name)
        row_bytes = (e - s) // shape[0]
        raw = self.read_range(fname, s + r0 * row_bytes, s + r1 * row_bytes)
        return decode(raw, dtype, [r1 - r0] + list(shape[1:]))


def decode(raw: bytes, dtype: str, shape) -> np.ndarray:
    if dtype == "BF16":
        return qf.bf16_to_f32(np.frombuffer(raw, np.uint16)).reshape(shape)
    if dtype == "F32":
        return np.frombuffer(raw, np.float32).reshape(shape).copy()
    if dtype == "F16":
        return np.frombuffer(raw, np.float16).astype(np.float32).reshape(shape)
    if dtype == "I64":
        return np.frombuffer(raw, np.int64).reshape(shape).copy()
    raise ValueError(f"unsupported dtype {dtype}")


# ----------------------------------------------------------------------------
# Uploader
# ----------------------------------------------------------------------------

class ReleaseUploader:
    """Uploads finished files as assets of a GitHub release (no Hugging Face account needed).

    Asset names are flat, so "packed_experts/layer_00.bin" becomes "packed_experts__layer_00.bin";
    the app maps the names back. Uses the gh CLI with GITHUB_TOKEN (the workflow's own token).
    Every asset must stay under GitHub's 2 GiB limit per file.
    """

    def __init__(self, tag: str, repo: str, delete: bool):
        import subprocess
        self.sp = subprocess
        self.tag, self.repo, self.delete = tag, repo, delete
        self.remote_sizes: dict[str, int] = {}
        out = self._gh("api", "--paginate", f"repos/{repo}/releases/tags/{tag}", "--jq", ".id", check=False)
        if not out.strip():
            raise RuntimeError(f"release {tag} not found in {repo} (the workflow creates it first)")
        rid = out.split()[0]
        assets = self._gh("api", "--paginate", f"repos/{repo}/releases/{rid}/assets?per_page=100",
                          "--jq", r'.[] | "\(.name)\t\(.size)\t\(.state)"')
        for line in assets.splitlines():
            name, size, state = line.split("\t")
            if state == "uploaded":
                self.remote_sizes[name] = int(size)
        log(f"upload target release {tag}: {len(self.remote_sizes)} files already present")

    def _gh(self, *args, check=True) -> str:
        r = self.sp.run(["gh", *args], capture_output=True, text=True)
        if check and r.returncode != 0:
            raise RuntimeError(f"gh {' '.join(args[:3])} failed: {r.stderr.strip()}")
        return r.stdout

    @staticmethod
    def asset(rel: str) -> str:
        return rel.replace("/", "__")

    def done(self, rel: str, expected_size: int | None) -> bool:
        return expected_size is not None and self.remote_sizes.get(self.asset(rel)) == expected_size

    def push(self, out_dir: Path, rel: str):
        path = out_dir / rel
        size = path.stat().st_size
        if size >= 2 * 1024 ** 3:
            raise RuntimeError(f"{rel} is {size} bytes; GitHub release assets must be under 2 GiB")
        name = self.asset(rel)
        staged = out_dir / ".upload" / name
        staged.parent.mkdir(exist_ok=True)
        os.replace(path, staged)          # the asset takes the file's name
        for attempt in range(6):
            r = self.sp.run(["gh", "release", "upload", self.tag, str(staged), "--repo", self.repo, "--clobber"],
                            capture_output=True, text=True)
            if r.returncode == 0:
                break
            log(f"upload {rel} failed ({r.stderr.strip()[:200]}); retrying")
            time.sleep(30 * (attempt + 1))
        else:
            raise RuntimeError(f"upload of {rel} failed")
        self.remote_sizes[name] = size
        if self.delete:
            staged.unlink()
        else:
            os.replace(staged, path)
        log(f"uploaded {rel} as {name}")


class Uploader:
    def __init__(self, repo: str | None, token: str | None, delete: bool, private: bool):
        self.repo = repo
        self.delete = delete
        self.remote_sizes: dict[str, int] = {}
        self.api = None
        if repo:
            from huggingface_hub import HfApi
            self.api = HfApi(token=token)
            self.api.create_repo(repo, repo_type="model", private=private, exist_ok=True)
            info = self.api.model_info(repo, files_metadata=True)
            for s in info.siblings or []:
                if s.size is not None:
                    self.remote_sizes[s.rfilename] = s.size
            log(f"upload target {repo}: {len(self.remote_sizes)} files already present")

    def done(self, rel: str, expected_size: int | None) -> bool:
        """True if the file is already uploaded with the expected size."""
        if not self.api or expected_size is None:
            return False
        return self.remote_sizes.get(rel) == expected_size

    def push(self, out_dir: Path, rel: str):
        if not self.api:
            return
        path = out_dir / rel
        for attempt in range(6):
            try:
                self.api.upload_file(path_or_fileobj=str(path), path_in_repo=rel, repo_id=self.repo,
                                     commit_message=f"add {rel}")
                break
            except Exception as e:  # noqa: BLE001
                log(f"upload {rel} failed ({e}); retrying")
                time.sleep(30 * (attempt + 1))
        else:
            raise RuntimeError(f"upload of {rel} failed")
        self.remote_sizes[rel] = path.stat().st_size
        if self.delete:
            path.unlink()
        log(f"uploaded {rel}")


# ----------------------------------------------------------------------------
# Weight file writer
# ----------------------------------------------------------------------------

class WeightWriter:
    def __init__(self, path):
        self.f = path if hasattr(path, "write") else open(path, "wb")
        self.off = 0
        self.tensors: dict[str, dict] = {}

    def add(self, name: str, arr: np.ndarray, dtype: str, shape):
        if self.off % ALIGN:
            pad = ALIGN - self.off % ALIGN
            self.f.write(b"\0" * pad)
            self.off += pad
        data = np.ascontiguousarray(arr).tobytes()
        self.f.write(data)
        self.tensors[name] = {"offset": self.off, "size": len(data), "shape": list(shape), "dtype": dtype}
        self.off += len(data)

    def close(self):
        self.f.close()


def rel_err(ref: np.ndarray, deq: np.ndarray) -> float:
    d = float(np.sqrt(np.mean((ref - deq) ** 2)))
    n = float(np.sqrt(np.mean(ref ** 2))) or 1.0
    return d / n


def store(ww: WeightWriter, out_name: str, w: np.ndarray, fmt: str, report: dict):
    if fmt == "MLX4":
        p, s, b = qf.quant_mlx4(w)
        rows, cols = w.shape
        ww.add(out_name + ".weight", p, "U32", [rows, cols // 8])
        ww.add(out_name + ".scales", s, "BF16", [rows, cols // qf.GROUP])
        ww.add(out_name + ".biases", b, "BF16", [rows, cols // qf.GROUP])
        report[out_name] = rel_err(w, qf.dequant_mlx4(p, s, b))
    elif fmt == "Q8_0":
        blocks = qf.quant_q8_0(w)
        ww.add(out_name, blocks, "Q8_0", list(w.shape))
        report[out_name] = rel_err(w, qf.dequant_q8_0(blocks))
    elif fmt == "BF16":
        u = qf.f32_to_bf16(w)
        ww.add(out_name, u, "BF16", list(w.shape))
        report[out_name] = rel_err(w, qf.bf16_to_f32(u))
    elif fmt == "F32":
        ww.add(out_name, w.astype(np.float32), "F32", list(w.shape))
    else:
        raise ValueError(fmt)


# ----------------------------------------------------------------------------
# Main conversion
# ----------------------------------------------------------------------------

def find_prefix(index: dict) -> tuple[str, str]:
    """Return (text model prefix, lm_head name) for the checkpoint naming."""
    if any(k.startswith("model.language_model.") for k in index):
        return "model.language_model.", "lm_head.weight"
    return "model.", "lm_head.weight"


def apply_transform(w: np.ndarray, transform: str | None, hc: int) -> np.ndarray:
    if transform is None:
        return w
    if transform == "plus1":
        return w + 1.0
    if transform == "div_hc":
        return w / float(hc)
    if transform == "conv2d":
        return w.reshape(w.shape[0], -1)
    raise ValueError(transform)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--src", required=True, help="local checkpoint dir or HF repo id (e.g. Qwen/Qwen4-35B-A3B)")
    ap.add_argument("--revision", default="main")
    ap.add_argument("--out", required=True)
    ap.add_argument("--bpe-tokenizer-src", default="Qwen/Qwen3.5-35B-A3B",
                    help="repo with the Qwen3.5 tokenizer.json (same BPE vocabulary; verified against tiktoken.model)")
    ap.add_argument("--parts", default="config,tokenizer,weights,experts,ngram,indexer",
                    help="comma list of: config,tokenizer,weights,experts,ngram,indexer")
    ap.add_argument("--layers", default=None, help="expert layers to convert, e.g. 0-3 (default all)")
    ap.add_argument("--ngram-heads", default=None, help="n-gram heads to convert, e.g. 0-1 (default all)")
    ap.add_argument("--ngram-chunk-rows", type=int, default=1 << 18)
    ap.add_argument("--threads", type=int, default=8)
    ap.add_argument("--upload-repo", default=None, help="HF repo to upload into (needs HF_TOKEN)")
    ap.add_argument("--upload-release", default=None,
                    help="GitHub release tag to upload into instead (uses gh and GITHUB_TOKEN; repo from --gh-repo)")
    ap.add_argument("--gh-repo", default=os.environ.get("GITHUB_REPOSITORY"))
    ap.add_argument("--private", action="store_true")
    ap.add_argument("--delete-uploaded", action="store_true")
    args = ap.parse_args()

    token = os.environ.get("HF_TOKEN") or None
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    parts = set(args.parts.split(","))

    src = Source(args.src, args.revision, token, args.threads)
    if args.upload_release:
        up = ReleaseUploader(args.upload_release, args.gh_repo, args.delete_uploaded)
    else:
        up = Uploader(args.upload_repo, token, args.delete_uploaded, args.private)
    pre, lm_head_name = find_prefix(src.index)

    cfg_root = json.loads(src._read_small("config.json"))
    tc = cfg_root.get("text_config", cfg_root)
    hidden = tc["hidden_size"]
    nl = tc["num_hidden_layers"]
    hc = tc["hc_count"]
    layer_types = tc.get("layer_types") or [
        "full_attention" if (i + 1) % tc["full_attention_interval"] == 0 else "linear_attention" for i in range(nl)]
    ple_layers0 = [l - 1 for l in (tc.get("ple_layer_ids") or [])]  # 1-based in config
    if len(ple_layers0) > 1:
        raise SystemExit("only one PLE layer is supported")
    t0 = time.time()

    # ---- n-gram hash constants (read from the checkpoint buffers) ----------
    ngram = None
    if ple_layers0:
        lp = f"{pre}layers.{ple_layers0[0]}.ple.ple_embedding."
        mult = src.get(lp + "layer_multipliers").astype(np.int64)
        vsz = src.get(lp + "ngram_heads_vocab_sizes").astype(np.int64)
        offs = src.get(lp + "ngram_heads_offsets").astype(np.int64)
        shard_names = sorted([k for k in src.index if k.startswith(lp + "ngram_embedding.")],
                             key=lambda k: int(re.search(r"(\d+)\.weight$", k).group(1)) if "shard_" in k else 0)
        shard_rows = [src.meta(k)[4][0] for k in shard_names]
        dim = src.meta(shard_names[0])[4][1]
        ngram = {
            "ple_layer": ple_layers0[0], "ngram_size": tc["ngram_size"], "heads_per_ngram": tc["heads_per_ngram"],
            "eos_token_id": tc["eos_token_id"] if isinstance(tc["eos_token_id"], int) else tc["eos_token_id"][0],
            "layer_multipliers": [int(x) for x in mult], "head_vocab_sizes": [int(x) for x in vsz],
            "head_offsets": [int(x) for x in offs], "dim": int(dim), "bits": 4, "group_size": qf.GROUP,
            "row_bytes": qf.ngram_row_dtype(dim).itemsize,
            "files": [f"ngram/head_{h:02d}.bin" for h in range(len(vsz))],
            "conv_kernel": tc.get("ple_conv_kernel_size", 4), "conv_dilation": tc["ngram_size"],
        }

    comps, expert_size = qf.expert_layout(hidden, tc["moe_intermediate_size"])

    # ---- config.json -------------------------------------------------------
    if "config" in parts:
        cfg_out = dict(cfg_root)
        cfg_out["flashmoe"] = {
            "format": "qwen4-flashmoe-v1",
            "source": args.src,
            "weights": "model_weights.bin",
            "experts": {"dir": "packed_experts", "bits": 4, "group_size": qf.GROUP, "expert_size": expert_size,
                        "layout": "gate(w,s,b) up(w,s,b) down(w,s,b)"},
            "hc": {"count": hc, "lowrank": tc["hc_lowrank"], "scale_folded": True, "norm_plus1_folded": True,
                   "down_inj_rows": tc["hc_lowrank"] + hc},
            "ngram": ngram,
            # The indexer has its own file (qsa_indexer.bin, read if it's there). This section stays as
            # it was: the app knows the hosted config.json by its size.
            "skipped": ["vision", "mtp", "qsa_indexer"],
            "max_dense_context": tc.get("indexer_budget"),
        }
        (out / "config.json").write_text(json.dumps(cfg_out, indent=2))
        up.push(out, "config.json")

    # ---- tokenizer (tokenizer.json, tokenizer.bin, vocab.bin) --------------
    if "tokenizer" in parts:
        import qwen4_tokenizer as qt
        bpe_src = args.bpe_tokenizer_src
        if os.path.isdir(bpe_src):
            bpe = json.loads(Path(bpe_src, "tokenizer.json").read_text())
        else:
            req = urllib.request.Request(f"https://huggingface.co/{bpe_src}/resolve/main/tokenizer.json",
                                         headers={"User-Agent": "flashmoe-convert/1"})
            with urllib.request.urlopen(req, timeout=300) as r:
                bpe = json.loads(r.read())
        files = qt.write_all(src._read_small("tiktoken.model"), json.loads(src._read_small("tokenizer_config.json")),
                             bpe, out)
        for f in files:
            up.push(out, f)
        log("tokenizer: verified BPE vocabulary against tiktoken.model; wrote " + ", ".join(files))

    report: dict[str, float] = {}

    # ---- non-expert weights ------------------------------------------------
    if "weights" in parts:
        ww = WeightWriter(out / "model_weights.bin")
        jobs = []
        for sfx, oname, fmt, tr in qf.global_plan():
            jobs.append(((pre + sfx,), oname, fmt, tr))
        jobs.append(((lm_head_name,), "lm_head", "MLX4", None))
        for i in range(nl):
            for sfx, oname, fmt, tr in qf.layer_plan(i, layer_types[i], i in ple_layers0):
                srcs = sfx if isinstance(sfx, tuple) else (sfx,)
                jobs.append((tuple(f"{pre}layers.{i}.{s}" for s in srcs), oname, fmt, tr))
        # prefetch the next few tensors while the current one is quantized
        futs = {}
        ahead = 4

        def fetch(names):
            return [src.get(n) for n in names]

        for j in range(min(ahead, len(jobs))):
            futs[j] = src.pool.submit(fetch, jobs[j][0])
        for j, (names, oname, fmt, tr) in enumerate(jobs):
            if j + ahead < len(jobs):
                futs[j + ahead] = src.pool.submit(fetch, jobs[j + ahead][0])
            arrs = futs.pop(j).result()
            w = np.concatenate(arrs, axis=0) if len(arrs) > 1 else arrs[0]
            w = apply_transform(w.astype(np.float32), tr, hc)
            store(ww, oname, w, fmt, report)
            if j % 50 == 0:
                log(f"weights {j}/{len(jobs)} {oname} {fmt} {list(w.shape)} ({src.bytes_read / 1e9:.1f} GB read)")
        ww.close()
        manifest = {"model": args.src, "num_tensors": len(ww.tensors), "tensors": ww.tensors,
                    "config": {"hidden_size": hidden, "num_hidden_layers": nl, "layer_types": layer_types}}
        (out / "model_weights.json").write_text(json.dumps(manifest, indent=1))
        log(f"model_weights.bin {ww.off / 1e9:.2f} GB, {len(ww.tensors)} tensors")
        up.push(out, "model_weights.bin")
        up.push(out, "model_weights.json")

    # ---- sparse-attention indexer ------------------------------------------
    if "indexer" in parts and tc.get("indexer_budget"):
        import io
        ww = WeightWriter(io.BytesIO())
        full = [i for i in range(nl) if layer_types[i] != "linear_attention"]
        for i in full:
            for sfx, oname, fmt, tr in qf.indexer_plan(i):
                w = src.get(f"{pre}layers.{i}.{sfx}").astype(np.float32)
                store(ww, oname, apply_transform(w, tr, hc), fmt, report)
        meta = {"n_heads": tc["indexer_n_heads"], "head_dim": tc["indexer_head_dim"],
                "budget": tc["indexer_budget"], "group": tc["indexer_compress_ratio"], "hidden_size": hidden}
        qf.write_indexer(out / qf.INDEXER_FILE, meta, ww.tensors, ww.f.getvalue())
        log(f"{qf.INDEXER_FILE} {(out / qf.INDEXER_FILE).stat().st_size} bytes, {len(full)} layers")
        up.push(out, qf.INDEXER_FILE)

    # ---- experts -----------------------------------------------------------
    if "experts" in parts:
        (out / "packed_experts").mkdir(exist_ok=True)
        layers = parse_range(args.layers, nl)
        ne = tc["num_experts"]
        inter = tc["moe_intermediate_size"]
        for i in layers:
            rel = f"packed_experts/layer_{i:02d}.bin"
            if up.done(rel, ne * expert_size):
                log(f"{rel} already uploaded, skipping")
                continue
            gu_name = f"{pre}layers.{i}.mlp.experts.gate_up_proj"
            dn_name = f"{pre}layers.{i}.mlp.experts.down_proj"
            errs = []
            with open(out / rel, "wb") as f:
                step = 32
                nxt = src.pool.submit(lambda a, b: (src.get_rows(gu_name, a, b), src.get_rows(dn_name, a, b)), 0, min(step, ne))
                for e0 in range(0, ne, step):
                    e1 = min(ne, e0 + step)
                    gu, dn = nxt.result()
                    if e1 < ne:
                        nxt = src.pool.submit(lambda a, b: (src.get_rows(gu_name, a, b), src.get_rows(dn_name, a, b)),
                                              e1, min(ne, e1 + step))
                    for k in range(e1 - e0):
                        gate, upw, down = gu[k, :inter], gu[k, inter:], dn[k]
                        blob = qf.pack_expert(gate, upw, down)
                        assert len(blob) == expert_size
                        f.write(blob)
                        if (e0 + k) % 64 == 0:
                            deq = qf.unpack_expert(blob, hidden, inter)
                            errs.append(max(rel_err(gate, deq["gate"]), rel_err(upw, deq["up"]), rel_err(down, deq["down"])))
            report[rel] = float(max(errs)) if errs else 0.0
            log(f"{rel} done ({src.bytes_read / 1e9:.1f} GB read, {time.time() - t0:.0f}s, err {report[rel]:.4f})")
            up.push(out, rel)

    # ---- n-gram table ------------------------------------------------------
    if "ngram" in parts and ngram:
        (out / "ngram").mkdir(exist_ok=True)
        starts = np.cumsum([0] + shard_rows)
        rd = qf.ngram_row_dtype(ngram["dim"])
        for h in parse_range(args.ngram_heads, len(ngram["head_vocab_sizes"])):
            rel = ngram["files"][h]
            g0, n = ngram["head_offsets"][h], ngram["head_vocab_sizes"][h]
            if up.done(rel, n * rd.itemsize):
                log(f"{rel} already uploaded, skipping")
                continue
            errs = []
            with open(out / rel, "wb") as f:
                r = 0
                while r < n:
                    c = min(args.ngram_chunk_rows, n - r)
                    rows = read_global_rows(src, shard_names, starts, g0 + r, g0 + r + c)
                    rec = qf.quant_ngram_rows(rows)
                    f.write(rec.tobytes())
                    if r == 0:
                        errs.append(rel_err(rows[:4096], qf.dequant_ngram_rows(rec[:4096], ngram["dim"])))
                    r += c
            report[rel] = float(max(errs))
            log(f"{rel} done: {n} rows ({src.bytes_read / 1e9:.1f} GB read, {time.time() - t0:.0f}s)")
            up.push(out, rel)

    rep_path = out / "quant_report.json"
    old = json.loads(rep_path.read_text()) if rep_path.exists() else {}
    old.update(report)
    rep_path.write_text(json.dumps(old, indent=1, sort_keys=True))
    if report:
        worst = sorted(report.items(), key=lambda kv: -kv[1])[:5]
        log("worst quantization errors:", ", ".join(f"{k}={v:.4f}" for k, v in worst))
    up.push(out, "quant_report.json") if (args.upload_repo or args.upload_release) and rep_path.exists() and not args.delete_uploaded else None
    log(f"done in {time.time() - t0:.0f}s, {src.bytes_read / 1e9:.1f} GB read")


def read_global_rows(src: Source, shard_names, starts, a: int, b: int) -> np.ndarray:
    """Rows [a, b) of the concatenated n-gram table (shards concatenated along dim 0)."""
    out = []
    while a < b:
        s = int(np.searchsorted(starts, a, side="right") - 1)
        e = min(b, int(starts[s + 1]))
        out.append(src.get_rows(shard_names[s], a - int(starts[s]), e - int(starts[s])))
        a = e
    return np.concatenate(out, axis=0) if len(out) > 1 else out[0]


def parse_range(spec: str | None, n: int):
    if not spec:
        return list(range(n))
    res = []
    for part in spec.split(","):
        if "-" in part:
            a, b = part.split("-")
            res += range(int(a), int(b) + 1)
        else:
            res.append(int(part))
    return [x for x in res if 0 <= x < n]


if __name__ == "__main__":
    main()
