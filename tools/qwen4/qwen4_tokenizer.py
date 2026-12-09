#!/usr/bin/env python3
"""Build the engine's tokenizer files (tokenizer.json, tokenizer.bin, vocab.bin) for Qwen4.

The official Qwen4 repo ships its vocabulary as `tiktoken.model` (base64 token
bytes + rank) and no Hugging Face `tokenizer.json`. Its README states that Qwen4
uses the same BPE vocabulary as Qwen3.5, so we start from the official Qwen3.5
`tokenizer.json` (merges + pre-tokenizer) and:

  1. verify every Qwen3.5 vocab entry decodes to exactly the bytes tiktoken.model
     gives that rank (and that no rank is missing),
  2. verify the pre-tokenizer regex equals Qwen4's `pretokenize_regex`,
  3. add the special tokens Qwen4 has on top (audio/TTS ids 248070-248076),
     taken from Qwen4's tokenizer_config.json.

Any mismatch aborts: a silently different tokenizer would make the model useless.

  python qwen4_tokenizer.py --tiktoken tiktoken.model --q4-config tokenizer_config.json \
      --bpe-json qwen3.5/tokenizer.json --out DIR
"""

from __future__ import annotations

import argparse
import base64
import json
import struct
from pathlib import Path


def gpt2_byte_decoder() -> dict[str, int]:
    bs = list(range(ord("!"), ord("~") + 1)) + list(range(ord("¡"), ord("¬") + 1)) + list(range(ord("®"), ord("ÿ") + 1))
    cs = bs[:]
    n = 0
    for b in range(256):
        if b not in bs:
            bs.append(b)
            cs.append(256 + n)
            n += 1
    return {chr(c): b for b, c in zip(bs, cs)}


def parse_tiktoken(data: bytes) -> dict[int, bytes]:
    ranks = {}
    for line in data.splitlines():
        if not line.strip():
            continue
        b64, rank = line.split()
        ranks[int(rank)] = base64.b64decode(b64)
    return ranks


def split_regex(tok: dict) -> str | None:
    pre = tok.get("pre_tokenizer") or {}
    items = pre.get("pretokenizers", [pre])
    for it in items:
        if it.get("type") == "Split":
            return it["pattern"].get("Regex")
    return None


def build(tiktoken_bytes: bytes, q4_config: dict, bpe: dict) -> tuple[dict, dict[int, bytes]]:
    """Return (merged tokenizer.json dict, id -> raw bytes for every id)."""
    ranks = parse_tiktoken(tiktoken_bytes)
    vocab = bpe["model"]["vocab"]
    dec = gpt2_byte_decoder()
    raw: dict[int, bytes] = {}
    bad = 0
    for s, i in vocab.items():
        b = bytes(dec[ch] for ch in s)
        raw[i] = b
        if ranks.get(i) != b:
            bad += 1
    missing = set(ranks) - set(vocab.values())
    if bad or missing or len(ranks) != len(vocab):
        raise SystemExit(f"BPE vocabulary differs from tiktoken.model: {bad} mismatched, {len(missing)} missing")

    want = q4_config.get("pretokenize_regex")
    have = split_regex(bpe)
    if want is not None and want != have:
        raise SystemExit(f"pre-tokenizer regex differs:\n  qwen4: {want!r}\n  bpe:   {have!r}")

    merged = json.loads(json.dumps(bpe))
    added = {a["id"]: a for a in merged["added_tokens"]}
    for k, v in q4_config.get("added_tokens_decoder", {}).items():
        tid = int(k)
        if tid in added:
            if added[tid]["content"] != v["content"]:
                raise SystemExit(f"added token {tid}: {added[tid]['content']!r} != {v['content']!r}")
            continue
        added[tid] = {"id": tid, "content": v["content"], "single_word": v.get("single_word", False),
                      "lstrip": v.get("lstrip", False), "rstrip": v.get("rstrip", False),
                      "normalized": v.get("normalized", False), "special": v.get("special", True)}
    merged["added_tokens"] = [added[i] for i in sorted(added)]
    for tid, a in added.items():
        raw[tid] = a["content"].encode("utf-8")
    return merged, raw


def write_tokenizer_bin(tok: dict, path: Path):
    """BPET v1, the format metal_infer/tokenizer.h reads (see export_tokenizer.py)."""
    model = tok["model"]
    vocab = sorted(model["vocab"].items(), key=lambda x: x[1])
    merges = [m.split(" ", 1) if isinstance(m, str) else m for m in model["merges"]]
    added = tok["added_tokens"]
    with open(path, "wb") as f:
        f.write(b"BPET")
        f.write(struct.pack("<IIII", 1, len(vocab), len(merges), len(added)))
        for s, i in vocab:
            b = s.encode("utf-8")
            f.write(struct.pack("<IH", i, len(b)))
            f.write(b)
        for a, b in merges:
            ab, bb = a.encode("utf-8"), b.encode("utf-8")
            f.write(struct.pack("<H", len(ab)))
            f.write(ab)
            f.write(struct.pack("<H", len(bb)))
            f.write(bb)
        for t in added:
            b = t["content"].encode("utf-8")
            f.write(struct.pack("<IH", t["id"], len(b)))
            f.write(b)


def write_vocab_bin(raw: dict[int, bytes], path: Path):
    """vocab.bin: u32 num_entries, u32 max_id, then per id: u16 len + raw token bytes."""
    max_id = max(raw)
    with open(path, "wb") as f:
        f.write(struct.pack("<II", max_id + 1, max_id))
        for i in range(max_id + 1):
            b = raw.get(i, b"")
            f.write(struct.pack("<H", len(b)))
            f.write(b)


def write_all(tiktoken_bytes: bytes, q4_config: dict, bpe: dict, out: Path) -> list[str]:
    merged, raw = build(tiktoken_bytes, q4_config, bpe)
    (out / "tokenizer.json").write_text(json.dumps(merged, ensure_ascii=False))
    write_tokenizer_bin(merged, out / "tokenizer.bin")
    write_vocab_bin(raw, out / "vocab.bin")
    return ["tokenizer.json", "tokenizer.bin", "vocab.bin"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tiktoken", required=True)
    ap.add_argument("--q4-config", required=True, help="Qwen4 tokenizer_config.json")
    ap.add_argument("--bpe-json", required=True, help="Qwen3.5 tokenizer.json")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    files = write_all(Path(a.tiktoken).read_bytes(), json.loads(Path(a.q4_config).read_text()),
                      json.loads(Path(a.bpe_json).read_text()), out)
    print("wrote", ", ".join(files))


if __name__ == "__main__":
    main()
