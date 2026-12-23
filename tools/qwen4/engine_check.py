#!/usr/bin/env python3
"""Run-side helpers for the Qwen4 engine test (metal_infer CLI vs transformers).

  prep:    write the token file the CLI reads (u32 count + u32 ids), a
           placeholder vocab.bin and a small byte-level tokenizer.bin (ids < the
           tiny vocab, chat special tokens included) into the converted tiny model
           directory, so the app engine can run text prompts on it.
  compare: check the CLI's logit dump (FLASH_MOE_DUMP_LOGITS) against the
           transformers reference logits.

  python engine_check.py prep    --model tiny_fm --tokens-json ref_tokens.json --out tokens.bin
  same:    check two of the CLI's dumps against each other (a prompt read many tokens at a
           time against the same one read token by token).

  python engine_check.py compare --dump logits.f32 --ref ref_logits.npy
  python engine_check.py same    --dump a.f32 --with b.f32 --vocab 4096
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


def same(a):
    x, y = (np.memmap(f, dtype=np.float32, mode="r").reshape(-1, a.vocab) for f in (a.dump, a.other))
    if x.shape != y.shape:
        print(f"FAIL: {x.shape[0]} positions and {y.shape[0]}")
        sys.exit(1)
    d = np.array([float(np.abs(p - q).max()) for p, q in zip(x, y)])
    top = np.array([p.argmax() == q.argmax() for p, q in zip(x, y)])
    # how far apart the two likeliest tokens are, where the two runs disagree on which that is
    gap = [float(np.partition(x[i], -2)[-1] - x[i][y[i].argmax()]) for i in np.flatnonzero(~top)]
    scale = max(1.0, float(np.abs(y).max()))
    print(f"{len(d)} positions, largest logit {scale:.2f}: max|diff| median {np.median(d):.1e}  max {np.nanmax(d):.1e}  "
          f"same likeliest token {int(top.sum())}/{len(top)}" + (f", gaps where not {np.round(gap, 3).tolist()}" if gap else ""))
    ok = np.isfinite(d).all() and np.median(d) <= a.tol * scale and top.mean() >= a.agree
    print("PASS" if ok else f"FAIL (median tolerance {a.tol} x {scale:.2f}, likeliest token the same in {a.agree:.0%})")
    sys.exit(0 if ok else 1)


def long_tokens(a):
    """Random tokens that run well past 8K, for the long-context check."""
    cfg = json.loads((Path(a.model) / "config.json").read_text())
    ids = np.random.default_rng(7).integers(0, cfg.get("text_config", cfg)["vocab_size"], size=a.count).tolist()
    Path(a.out).write_bytes(struct.pack(f"<I{len(ids)}I", len(ids), *ids))


def text(a):
    """A prompt of about 1,000 tokens with a question about something in the middle of it, and
    its first tokens alone."""
    import subprocess
    source = (Path(__file__).resolve().parents[2] / "metal_infer" / "qwen4_batch.inc").read_text()
    lines = [ln.strip("/ ").strip() for ln in source.splitlines()]
    prose = " ".join(ln for ln in lines if ln)[:3600]
    prompt = ("<|im_start|>system\nReasoning effort is set to off.<|im_end|>\n<|im_start|>user\n"
              f"{prose[:1800]}\n\nThe courier who brings the parcels is called Ottoline.\n\n{prose[1800:]}\n\n"
              "What is the courier called? Answer with the name only.<|im_end|>\n<|im_start|>assistant\n<think></think>")
    ids = [int(x) for x in subprocess.run([a.bpe_encode, a.tokenizer, prompt], check=True, capture_output=True, text=True).stdout.split()]
    for path, some in ((a.out, ids), (a.out + ".head", ids[:a.head])):
        Path(path).write_bytes(struct.pack(f"<I{len(some)}I", len(some), *some))
    print(f"{len(ids)} tokens")


def follow(a):
    """A long dump against the numpy reference, run here over the same tokens.

    Experts and token groups are chosen by top-k. Where two candidates are equal to within float32
    rounding, either is right, but the choice shows in that position's logits and, through the
    state it leaves behind, in a few later ones. At such a tie the reference takes whichever
    choice matches the engine and goes on from there, so every position has to match."""
    from itertools import combinations
    from qwen4_ref import Qwen4Ref
    m = Qwen4Ref(a.model)
    ids = np.fromfile(a.tokens, dtype=np.uint32)[1:].tolist()
    out = np.memmap(a.dump, dtype=np.float32, mode="r").reshape(len(ids), -1)

    def diff(t):
        d = float(np.abs(m.step(ids[t])[0] - out[t]).max())
        return d if np.isfinite(d) else np.inf

    d, other = np.empty(len(ids)), 0
    for t in range(len(ids)):
        before = m.snapshot()
        d[t] = diff(t)
        ties = m.ties
        if not ties or d[t] < 1e-4:
            continue
        best = ()
        for n in range(1, min(len(ties), 3) + 1):
            for flip in combinations(ties, n):
                m.restore(before)
                m.flip = set(flip)
                e = diff(t)
                if e < d[t]:
                    d[t], best = e, flip
        m.restore(before)
        m.flip = set(best)
        m.step(ids[t])
        m.flip = set()
        if best:
            other += 1
            print(f"  position {t}: a tie the engine decided the other way ({', '.join(f'{k}, layer {i}' for k, i in best)})")
    for lo in range(0, len(d), a.step):
        s = d[lo:lo + a.step]
        print(f"positions {lo:5d}..{lo + len(s):5d}: median {np.median(s):.1e}  max {s.max():.1e}")
    wrong = np.flatnonzero(d > a.tol)
    print(f"all {len(d)}: median {np.median(d):.1e}  max {d.max():.1e}  ties decided the other way: {other}  "
          f"over {a.tol}: {len(wrong)} {wrong[:12].tolist()}")
    ok = len(wrong) == 0 and other <= len(d) // 200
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
    s = sub.add_parser("same")
    s.add_argument("--dump", required=True)
    s.add_argument("--with", dest="other", required=True)
    s.add_argument("--vocab", type=int, required=True)
    s.add_argument("--tol", type=float, default=2e-3)
    s.add_argument("--agree", type=float, default=1.0)
    l = sub.add_parser("long")
    l.add_argument("--model", required=True)
    l.add_argument("--out", required=True)
    l.add_argument("--count", type=int, default=8800)
    t = sub.add_parser("text")
    t.add_argument("--tokenizer", required=True)
    t.add_argument("--bpe-encode", required=True)
    t.add_argument("--out", required=True)
    t.add_argument("--head", type=int, default=64)
    f = sub.add_parser("follow")
    f.add_argument("--model", required=True)
    f.add_argument("--tokens", required=True, help="as written by long")
    f.add_argument("--dump", required=True)
    f.add_argument("--step", type=int, default=512)
    f.add_argument("--tol", type=float, default=2e-3)
    a = ap.parse_args()
    {"prep": prep, "compare": compare, "same": same, "long": long_tokens, "text": text, "follow": follow}[a.cmd](a)


if __name__ == "__main__":
    main()
