#!/usr/bin/env python3
"""Run-side helpers for the Qwen4 engine test (metal_infer CLI vs transformers).

  prep:    write the token file the CLI reads (u32 count + u32 ids) and a
           placeholder vocab.bin into the converted tiny model directory.
  compare: check the CLI's logit dump (FLASH_MOE_DUMP_LOGITS) against the
           transformers reference logits.

  python engine_check.py prep    --model tiny_fm --tokens-json ref_tokens.json --out tokens.bin
  python engine_check.py compare --dump logits.f32 --ref ref_logits.npy
"""

from __future__ import annotations

import argparse
import json
import struct
import sys
from pathlib import Path

import numpy as np


def prep(a):
    toks = json.loads(Path(a.tokens_json).read_text())["tokens"]
    Path(a.out).write_bytes(struct.pack(f"<I{len(toks)}I", len(toks), *toks))
    model = Path(a.model)
    cfg = json.loads((model / "config.json").read_text())
    vocab_size = cfg.get("text_config", cfg)["vocab_size"]
    vb = model / "vocab.bin"
    if not vb.exists():
        with open(vb, "wb") as f:
            f.write(struct.pack("<II", vocab_size, vocab_size - 1))
            for i in range(vocab_size):
                s = f"<{i}>".encode()
                f.write(struct.pack("<H", len(s)) + s)
    print(f"wrote {a.out} ({len(toks)} tokens) and {vb}")


def compare(a):
    ref = np.load(a.ref).astype(np.float32)
    T, V = ref.shape
    raw = np.fromfile(a.dump, dtype=np.float32)
    if raw.size != T * V:
        print(f"FAIL: dump has {raw.size} floats, expected {T}x{V}")
        sys.exit(1)
    out = raw.reshape(T, V)
    d = np.abs(out - ref)
    scale = max(1.0, float(np.abs(ref).max()))
    agree = float((out.argmax(-1) == ref.argmax(-1)).mean())
    print(f"positions {T}, vocab {V}, ref max|logit| {np.abs(ref).max():.3f}, std {ref.std():.3f}")
    print(f"max|diff| {d.max():.3e} (rel {d.max() / scale:.2e})  mean|diff| {d.mean():.3e}  argmax agree {agree:.3f}")
    print("per-position max|diff|:", " ".join(f"{x:.1e}" for x in d.max(axis=1)))
    if not np.isfinite(out).all():
        print("FAIL: non-finite logits")
        sys.exit(1)
    ok = d.max() <= a.tol * scale
    print("PASS" if ok else f"FAIL (tolerance {a.tol} x {scale:.3f})")
    sys.exit(0 if ok else 1)


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("prep")
    p.add_argument("--model", required=True)
    p.add_argument("--tokens-json", required=True)
    p.add_argument("--out", required=True)
    c = sub.add_parser("compare")
    c.add_argument("--dump", required=True)
    c.add_argument("--ref", required=True)
    # Weights sit exactly on the quantization grids, so only float32 GPU
    # arithmetic (fast-math exp, summation order) separates engine and reference.
    c.add_argument("--tol", type=float, default=2e-3)
    a = ap.parse_args()
    {"prep": prep, "compare": compare}[a.cmd](a)


if __name__ == "__main__":
    main()
