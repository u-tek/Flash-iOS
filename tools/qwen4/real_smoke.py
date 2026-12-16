#!/usr/bin/env python3
"""Real-weights smoke test: ask the converted Qwen4 model a question, straight from Hugging Face.

Runs the numpy reference (qwen4_ref.py) over the *converted* files the app downloads,
so it checks the conversion, the quantization and the tokenizer files together before
anyone downloads 31 GB to a phone. Only the small files are downloaded (config,
tokenizer, model_weights.bin, 1.8 GB); expert weights and n-gram rows are fetched
with HTTP range requests as each token needs them (~0.5 GB per token, cached).
Fits a free GitHub ubuntu runner (16 GB RAM).

  python real_smoke.py --repo you/Qwen4-35B-A3B-FlashMoE --work smoke \\
      --question "What is the capital of France? Answer with one word." --expect Paris

--repo may also be a local directory holding a converted model (for testing).
Exit status 0 when the answer contains --expect.
"""

from __future__ import annotations

import argparse
import concurrent.futures as cf
import json
import os
import struct
import subprocess
import sys
import threading
import time
import urllib.request
from collections import OrderedDict
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import q4format as qf  # noqa: E402
from qwen4_ref import Qwen4Ref  # noqa: E402

EOS_IDS = {248044, 248046}  # <|endoftext|>, <|im_end|>
SMALL_FILES = ["config.json", "model_weights.json", "tokenizer.json", "tokenizer.bin", "vocab.bin",
               "model_weights.bin"]


def log(msg):
    print(time.strftime("%H:%M:%S"), msg, flush=True)


class Fetcher:
    """Byte ranges from a Hugging Face repo, a GitHub release download URL
    (https://github.com/<owner>/<repo>/releases/download/<tag>, flat file names with
    "/" written as "__"), or a local directory, for tests."""

    def __init__(self, repo: str, token: str | None):
        self.local = Path(repo) if os.path.isdir(repo) else None
        self.repo = repo
        self.token = token
        self.bytes = 0
        self.lock = threading.Lock()

    def url(self, rel):
        if self.repo.startswith("https://"):
            return f"{self.repo}/{rel.replace('/', '__')}"
        return f"https://huggingface.co/{self.repo}/resolve/main/{rel}"

    def _open(self, rel, start=None, end=None):
        h = {"User-Agent": "flashmoe-smoke/1"}
        if self.token:
            h["Authorization"] = f"Bearer {self.token}"
        if start is not None:
            h["Range"] = f"bytes={start}-{end - 1}"
        return urllib.request.urlopen(urllib.request.Request(self.url(rel), headers=h), timeout=120)

    def get(self, rel, start, end) -> bytes:
        with self.lock:
            self.bytes += end - start
        if self.local:
            with open(self.local / rel, "rb") as f:
                f.seek(start)
                return f.read(end - start)
        last = None
        for attempt in range(8):
            try:
                with self._open(rel, start, end) as r:
                    data = r.read()
                if len(data) != end - start:
                    raise IOError(f"short read {len(data)} != {end - start}")
                return data
            except Exception as e:  # noqa: BLE001 - retry any network error
                last = e
                time.sleep(min(30, 2 ** attempt))
        raise RuntimeError(f"{rel} [{start}:{end}]: {last}")

    def download(self, rel, dest: Path):
        dest.parent.mkdir(parents=True, exist_ok=True)
        if self.local:
            dest.write_bytes((self.local / rel).read_bytes())
            return
        for attempt in range(6):
            try:
                with self._open(rel) as r, open(dest, "wb") as f:
                    while True:
                        chunk = r.read(8 << 20)
                        if not chunk:
                            break
                        f.write(chunk)
                return
            except Exception as e:  # noqa: BLE001
                log(f"download {rel} failed ({e}); retrying")
                time.sleep(10 * (attempt + 1))
        raise RuntimeError(f"download of {rel} failed")


class RemoteRows:
    """n-gram head file rows, fetched on demand ([r:r+1] slicing like the memmap)."""

    def __init__(self, fetch: Fetcher, rel: str, dtype):
        self.fetch, self.rel, self.dtype = fetch, rel, np.dtype(dtype)

    def __getitem__(self, sl):
        n = self.dtype.itemsize
        data = self.fetch.get(self.rel, sl.start * n, sl.stop * n)
        return np.frombuffer(data, dtype=self.dtype)


class RemoteRef(Qwen4Ref):
    def __init__(self, local_dir: str, fetch: Fetcher, raw_cache_gb: float, threads: int):
        self.fetch = fetch
        self.lru: OrderedDict = OrderedDict()
        self.lru_cap = int(raw_cache_gb * (1 << 30))
        self.lru_bytes = 0
        self.hits = self.misses = 0
        self.pool = cf.ThreadPoolExecutor(max_workers=threads)
        super().__init__(local_dir)
        self.cache_dtype = np.float16   # 1.8B dense params: 3.6 GB instead of 7.2 GB
        self.nocache = {"lm_head"}      # 2 GB as float32; only needed for generated tokens

    def ngram_source(self, rel):
        return RemoteRows(self.fetch, rel, qf.ngram_row_dtype(self.ng["dim"]))

    def _expert_range(self, layer, e):
        size = self.fm["experts"]["expert_size"]
        return f"{self.fm['experts']['dir']}/layer_{layer:02d}.bin", e * size, (e + 1) * size

    def prefetch_experts(self, layer, experts):
        want = [e for e in experts if (layer, e) not in self.lru]
        self.hits += len(experts) - len(want)
        self.misses += len(want)
        blobs = list(self.pool.map(lambda e: self.fetch.get(*self._expert_range(layer, e)), want))
        for e, b in zip(want, blobs):
            self.lru[(layer, e)] = b
            self.lru_bytes += len(b)
        while self.lru_bytes > self.lru_cap and self.lru:
            _, b = self.lru.popitem(last=False)
            self.lru_bytes -= len(b)

    def read_expert_blob(self, layer, e):
        key = (layer, e)
        if key not in self.lru:
            self.prefetch_experts(layer, [e])
        self.lru.move_to_end(key)
        return self.lru[key]


def read_vocab_bin(path: Path) -> list[bytes]:
    raw = path.read_bytes()
    n, _ = struct.unpack_from("<II", raw, 0)
    off, out = 8, []
    for _ in range(n):
        (ln,) = struct.unpack_from("<H", raw, off)
        out.append(raw[off + 2: off + 2 + ln])
        off += 2 + ln
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", required=True,
                    help="Hugging Face repo id, GitHub release download URL, or a local converted model dir")
    ap.add_argument("--work", default="smoke")
    ap.add_argument("--question", default="What is the capital of France? Answer with one word.")
    ap.add_argument("--expect", default="Paris")
    ap.add_argument("--max-new", type=int, default=12)
    ap.add_argument("--raw-cache-gb", type=float, default=3.0)
    ap.add_argument("--threads", type=int, default=16)
    ap.add_argument("--bpe-encode", default=None,
                    help="path to tools/tests/bpe_encode (built from metal_infer/tokenizer.h): "
                         "check the engine's tokenizer.bin gives the same ids")
    a = ap.parse_args()

    fetch = Fetcher(a.repo, os.environ.get("HF_TOKEN") or None)
    work = Path(a.work)
    for rel in SMALL_FILES:
        if not (work / rel).exists():
            log(f"download {rel}")
            fetch.download(rel, work / rel)
    fetch.bytes = 0

    # ---- prompt, exactly as the app builds it (Qwen4, reasoning off) ----
    prompt = ("<|im_start|>system\nReasoning effort is set to off.<|im_end|>\n"
              f"<|im_start|>user\n{a.question}<|im_end|>\n<|im_start|>assistant\n<think></think>")
    from tokenizers import Tokenizer
    tok = Tokenizer.from_file(str(work / "tokenizer.json"))
    ids = tok.encode(prompt, add_special_tokens=False).ids
    log(f"prompt: {len(ids)} tokens: {ids}")
    failures = []
    if a.bpe_encode:
        out = subprocess.run([a.bpe_encode, str(work / "tokenizer.bin"), prompt], capture_output=True, text=True)
        engine_ids = [int(x) for x in out.stdout.split()]
        if engine_ids != ids:
            failures.append(f"engine tokenizer.bin gives {engine_ids}")
        log("engine tokenizer.bin: " + ("same ids" if engine_ids == ids else f"DIFFERENT ids {engine_ids}"))

    # ---- run ----
    m = RemoteRef(str(work), fetch, a.raw_cache_gb, a.threads)
    t0 = time.time()
    for i, t in enumerate(ids):
        logits, _ = m.step(t, want_logits=(i == len(ids) - 1))
        log(f"prefill {i + 1}/{len(ids)}  ({fetch.bytes / 1e9:.1f} GB fetched, "
            f"expert cache {m.hits} hits / {m.misses} misses)")
    gen = []
    vocab = read_vocab_bin(work / "vocab.bin")
    for k in range(a.max_new):
        top = np.argsort(-logits)[:5]
        nxt = int(top[0])
        log(f"token {k + 1}: {nxt} {tok.decode([nxt])!r}   top5 "
            + ", ".join(f"{tok.decode([int(j)])!r}:{logits[j]:.2f}" for j in top))
        if not np.isfinite(logits).all():
            failures.append("non-finite logits")
            break
        if nxt in EOS_IDS:
            break
        gen.append(nxt)
        if a.expect.lower() in tok.decode(gen).lower() and k >= 1:
            break
        logits, _ = m.step(nxt)
    text = tok.decode(gen)
    vtext = b"".join(vocab[i] for i in gen).decode("utf-8", errors="replace")
    if vtext != text:
        failures.append(f"vocab.bin decodes to {vtext!r}")
    dt = time.time() - t0
    log(f"answer: {text!r}  ({len(ids) + len(gen)} tokens in {dt:.0f}s, {fetch.bytes / 1e9:.1f} GB fetched)")
    if a.expect.lower() not in text.lower():
        failures.append(f"answer does not contain {a.expect!r}")
    if failures:
        print("FAIL: " + "; ".join(failures))
        sys.exit(1)
    print("PASS")


if __name__ == "__main__":
    main()
