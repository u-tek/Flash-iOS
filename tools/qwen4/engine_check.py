#!/usr/bin/env python3
"""Run-side helpers for the Qwen4 engine test (metal_infer CLI vs transformers).

  prep:    write the token file the CLI reads (u32 count + u32 ids), a
           placeholder vocab.bin and a small byte-level tokenizer.bin (ids < the
           tiny vocab, chat special tokens included) into the converted tiny model
           directory, so the app engine can run text prompts on it.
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
    tb = model / "tokenizer.bin"
    if not tb.exists():
        write_tiny_tokenizer(tb, eos=int(cfg.get("text_config", cfg).get("eos_token_id", 0)))
    print(f"wrote {a.out} ({len(toks)} tokens), {vb} and {tb}")


# Chat special tokens for the tiny model (the real ones are 248044-248069, past its vocab).
TINY_SPECIALS = ["<|im_start|>", "<|im_end|>", "<think>", "</think>"]


def write_tiny_tokenizer(path: Path, eos: int):
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    from qwen4_tokenizer import gpt2_byte_decoder, write_tokenizer_bin
    byte_chars = {b: c for c, b in gpt2_byte_decoder().items()}
    vocab = {byte_chars[b]: b for b in range(256)}
    # a few merges so the BPE merge path runs too
    merges = []
    for a, b in [("h", "e"), ("l", "l"), ("\u0120", "t"), ("e", "r")]:
        vocab[a + b] = len(vocab)
        merges.append([a, b])
    added = [{"content": "<|endoftext|>", "id": eos}]
    for i, t in enumerate(TINY_SPECIALS):
        added.append({"content": t, "id": eos + 1 + i})
    write_tokenizer_bin({"model": {"vocab": vocab, "merges": merges}, "added_tokens": added}, path)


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


def long_tokens(a):
    """Random tokens that run well past 8K, for the long-context check."""
    cfg = json.loads((Path(a.model) / "config.json").read_text())
    ids = np.random.default_rng(7).integers(0, cfg.get("text_config", cfg)["vocab_size"], size=a.count).tolist()
    Path(a.out).write_bytes(struct.pack(f"<I{len(ids)}I", len(ids), *ids))


def same(a):
    """Two dumps of the same tokens, attention on the GPU and on the CPU. float32 rounding flips a few
    near-ties (expert choice, attention's top-k), so past position a.after they have to agree as well
    as they do just before it; a fault that starts there shows as a step between the rows."""
    cfg = json.loads((Path(a.model) / "config.json").read_text())
    V = cfg.get("text_config", cfg)["vocab_size"]
    x, y = (np.memmap(p, dtype=np.float32, mode="r").reshape(-1, V) for p in (a.dump, a.other))
    if x.shape != y.shape or len(x) <= a.after:
        print(f"FAIL: shapes {x.shape} and {y.shape}, need more than {a.after} positions")
        sys.exit(1)

    def row(lo, hi):
        p, q = np.asarray(x[lo:hi]), np.asarray(y[lo:hi])
        d = np.abs(p - q).max(axis=1)
        r = dict(finite=bool(np.isfinite(p).all() and np.isfinite(q).all()), median=float(np.median(d)),
                 p90=float(np.quantile(d, 0.9)), big=float((d > 0.05).mean()),
                 agree=float((p.argmax(-1) == q.argmax(-1)).mean()))
        print(f"positions {lo:5d}..{hi:5d}: median {r['median']:.3e}  p90 {r['p90']:.3e}  max {d.max():.3e}  "
              f"over 0.05: {r['big']:.4f}  argmax agree {r['agree']:.4f}")
        return r

    n = len(x) - a.after
    for lo in range(0, a.after - n, 1024):
        row(lo, min(lo + 1024, a.after - n))
    before, after = row(a.after - n, a.after), row(a.after, len(x))
    ok = (before["finite"] and after["finite"] and after["agree"] >= before["agree"] - 0.02
          and after["median"] <= 2 * before["median"] + 1e-4 and after["big"] <= before["big"] + 0.02)
    print("PASS" if ok else "FAIL")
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
    l = sub.add_parser("long")
    l.add_argument("--model", required=True)
    l.add_argument("--out", required=True)
    l.add_argument("--count", type=int, default=8800)
    s = sub.add_parser("same")
    s.add_argument("--model", required=True)
    s.add_argument("--dump", required=True)
    s.add_argument("--other", required=True)
    s.add_argument("--after", type=int, default=8192)
    a = ap.parse_args()
    {"prep": prep, "compare": compare, "long": long_tokens, "same": same}[a.cmd](a)


if __name__ == "__main__":
    main()
