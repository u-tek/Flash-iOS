"""Convert a ComfyUI diffusion-model checkpoint (bf16 safetensors) to MLX 4-bit
for the phone, streaming it from Hugging Face tensor by tensor (HTTP range
reads), so the runner never holds the source file. Keeps ComfyUI's tensor names.

Output: <name>-00001-of-0000N.safetensors … (each under --shard-bytes, which
GitHub release assets need), with `quantization_bits` / `quantization_group_size`
in the metadata, plus <name>.json listing the shards and their sizes. Linear
weights are packed as mlx.core.quantize does (see mlx_quant.py); 1-D tensors,
embedders, modulation and final layers stay in their source dtype.

usage: python convert_dit_4bit.py --url <safetensors URL> --name <base name> --out <dir>
         [--keep <regex>] [--upload-release TAG --gh-repo owner/repo]
"""
import argparse
import concurrent.futures as cf
import json
import os
import re
import struct
import subprocess
import sys
import time
import urllib.request

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mlx_quant  # noqa: E402

DTYPE_BYTES = {"BF16": 2, "F16": 2, "F32": 4, "U32": 4, "I64": 8, "F64": 8, "U8": 1, "I32": 4}


def get(url, start=None, end=None, tries=6):
    for i in range(tries):
        try:
            headers = {"User-Agent": "flashmoe-converter"}
            if start is not None:
                headers["Range"] = f"bytes={start}-{end}"
            with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=120) as r:
                data = r.read()
            if start is not None and len(data) != end - start + 1:
                raise IOError(f"short read {len(data)} of {end - start + 1}")
            return data
        except Exception as e:  # noqa: BLE001
            if i == tries - 1:
                raise
            print(f"  retry {i + 1} {url[-60:]} {start}: {e}", flush=True)
            time.sleep(2 * (i + 1))


def header(url):
    n = struct.unpack("<Q", get(url, 0, 7))[0]
    h = json.loads(get(url, 8, 8 + n - 1))
    return h, 8 + n


def to_f32(raw, dtype):
    if dtype == "BF16":
        return (np.frombuffer(raw, dtype=np.uint16).astype(np.uint32) << 16).view(np.float32)
    if dtype == "F16":
        return np.frombuffer(raw, dtype=np.float16).astype(np.float32)
    if dtype == "F32":
        return np.frombuffer(raw, dtype=np.float32)
    raise ValueError(dtype)


def f32_to_bf16(raw):
    """float32 bytes -> bfloat16 bytes, to nearest even as PyTorch rounds."""
    u = np.frombuffer(raw, dtype=np.uint32)
    return ((u + 0x7FFF + ((u >> 16) & 1)) >> 16).astype(np.uint16).tobytes()


def plan(h, keep, group, bits, drop):
    """Output entries per source tensor: [(name, dtype, shape, nbytes)], and whether it is quantized."""
    out = []
    for name in sorted(k for k in h if k != "__metadata__"):
        if drop and re.search(drop, name):
            continue
        t = h[name]
        shape, dtype = t["shape"], t["dtype"]
        if bits == 16:  # a LoRA: only cast
            cast = dtype == "F32" and len(shape) > 0
            n = int(np.prod(shape)) if shape else 1
            out.append((name, False, [(name, "BF16" if cast else dtype, shape, n * (2 if cast else DTYPE_BYTES[dtype]))]))
            continue
        quant = (name.endswith(".weight") and len(shape) == 2 and shape[1] % group == 0
                 and dtype in ("BF16", "F16", "F32") and not (keep and re.search(keep, name)))
        if quant:
            o, i = shape
            p = name[: -len(".weight")]
            parts = [(p + ".weight", "U32", [o, i * bits // 32], o * i * bits // 8),
                     (p + ".scales", "F16", [o, i // group], o * (i // group) * 2),
                     (p + ".biases", "F16", [o, i // group], o * (i // group) * 2)]
        else:
            n = int(np.prod(shape)) * DTYPE_BYTES[dtype] if shape else DTYPE_BYTES[dtype]
            parts = [(name, dtype, shape, n)]
        out.append((name, quant, parts))
    return out


def shards(entries, limit):
    groups, cur, size = [], [], 0
    for e in entries:
        n = sum(p[3] for p in e[2])
        if cur and size + n > limit:
            groups.append(cur)
            cur, size = [], 0
        cur.append(e)
        size += n
    if cur:
        groups.append(cur)
    return groups


def release_assets(tag, repo):
    try:
        j = subprocess.run(["gh", "release", "view", tag, "--repo", repo, "--json", "assets"],
                           check=True, capture_output=True, text=True).stdout
        return {a["name"]: a["size"] for a in json.loads(j)["assets"]}
    except subprocess.CalledProcessError:
        return {}


def upload(path, tag, repo):
    for i in range(5):
        r = subprocess.run(["gh", "release", "upload", tag, path, "--repo", repo, "--clobber"])
        if r.returncode == 0:
            return
        time.sleep(10 * (i + 1))
    raise RuntimeError(f"upload failed: {path}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", required=True)
    ap.add_argument("--name", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--keep", default="", help="regex of tensor names left unquantized")
    ap.add_argument("--drop", default="", help="regex of tensor names left out")
    ap.add_argument("--group", type=int, default=64)
    ap.add_argument("--bits", type=int, default=4, help="16: cast float32 to bf16 and nothing else")
    ap.add_argument("--shard-bytes", type=int, default=1_900_000_000)
    ap.add_argument("--threads", type=int, default=8)
    ap.add_argument("--upload-release", default="")
    ap.add_argument("--gh-repo", default="")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)

    h, base = header(a.url)
    entries = plan(h, a.keep, a.group, a.bits, a.drop)
    groups = shards(entries, a.shard_bytes)
    n = len(groups)
    names = [f"{a.name}-{i + 1:05d}-of-{n:05d}.safetensors" for i in range(n)]
    have = release_assets(a.upload_release, a.gh_repo) if a.upload_release else {}
    meta = {**({} if a.bits == 16 else mlx_quant.metadata(a.group, a.bits)), "source": a.url.split("/resolve/")[0].split("huggingface.co/")[-1]}
    report = {"source": a.url, "shards": [], "kept": [], "quantized": 0, "worst_rel_err": 0.0}

    for fname, group in zip(names, groups):
        # header with every offset, padded so the data starts 8-byte aligned
        hdr, off = {"__metadata__": meta}, 0
        for _, _, parts in group:
            for pname, dt, shape, nbytes in parts:
                hdr[pname] = {"dtype": dt, "shape": shape, "data_offsets": [off, off + nbytes]}
                off += nbytes
        hj = json.dumps(hdr, separators=(",", ":")).encode()
        hj += b" " * ((8 - (8 + len(hj)) % 8) % 8)
        total = 8 + len(hj) + off
        report["shards"].append({"name": fname, "size": total})
        if have.get(fname) == total:
            print(f"{fname}: already uploaded ({total} bytes)", flush=True)
            continue

        path = os.path.join(a.out, fname)
        print(f"{fname}: {len(group)} tensors, {total / 1e9:.2f} GB", flush=True)

        def fetch(e):
            name = e[0]
            t = h[name]
            s, en = t["data_offsets"]
            return get(a.url, base + s, base + en - 1) if en > s else b""

        with open(path, "wb") as f, cf.ThreadPoolExecutor(a.threads) as pool:
            f.write(struct.pack("<Q", len(hj)))
            f.write(hj)
            # a few tensors in flight at a time (bf16 sources are ~3.5x the 4-bit output)
            pending = [pool.submit(fetch, e) for e in group[: a.threads]]
            for i, e in enumerate(group):
                raw = pending[i].result()
                pending[i] = None
                if i + a.threads < len(group):
                    pending.append(pool.submit(fetch, group[i + a.threads]))
                name, quant, parts = e
                if not quant:
                    f.write(f32_to_bf16(raw) if parts[0][1] == "BF16" and h[name]["dtype"] == "F32" else raw)
                    if len(h[name]["shape"]) == 2:
                        report["kept"].append(name)
                    continue
                w = to_f32(raw, h[name]["dtype"]).reshape(h[name]["shape"])
                packed, scales, biases, deq = mlx_quant.quantize(w, a.group, a.bits)
                err = float(np.abs(deq - w).max() / max(np.abs(w).max(), 1e-12))
                report["worst_rel_err"] = max(report["worst_rel_err"], err)
                report["quantized"] += 1
                for arr in (packed, scales, biases):
                    f.write(np.ascontiguousarray(arr).tobytes())
        assert os.path.getsize(path) == total, (path, os.path.getsize(path), total)
        if a.upload_release:
            upload(path, a.upload_release, a.gh_repo)
            os.remove(path)

    manifest = os.path.join(a.out, a.name + ".json")
    json.dump({"name": a.name, "bits": a.bits, "group_size": a.group, "source": a.url,
               "files": report["shards"]}, open(manifest, "w"), indent=1)
    if a.upload_release:
        upload(manifest, a.upload_release, a.gh_repo)
    print(json.dumps({k: v for k, v in report.items() if k != "kept"}, indent=1))
    print("kept in source dtype:", report["kept"])


if __name__ == "__main__":
    main()
