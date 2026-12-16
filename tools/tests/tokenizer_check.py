#!/usr/bin/env python3
"""Check the engine's C tokenizer (metal_infer/tokenizer.h) against Hugging Face
tokenizers on a fixed corpus plus random fuzz strings.

  python tools/tests/tokenizer_check.py --tokenizer-json tokenizer.json \
      --bpe-encode ./bpe_encode --tokenizer-bin tokenizer.bin

Texts are NFC-normalized first: the app normalizes prompts before encoding
(FlashMoEBridge), matching the tokenizer's NFC normalizer.
"""
import argparse, os, random, subprocess, sys, tempfile, unicodedata

CORPUS = [
    "Hello, world!", "The capital of France is", "  two leading spaces", "trailing spaces   ",
    "\ttab", "a\tb\t\tc", "line1\nline2\n\nline4\r\nwin\r\n", "\n\n\n", "   \n  \n x",
    "https://www.example.com/path?q=1&x=%20#frag", "user@mail.example.org", "C:\\Users\\me\\file.txt",
    "def f(x):\n    return x**2  # square\n", "for (int i = 0; i < n; i++) { a[i] += b[i]; }",
    "<div class=\"x\">&nbsp;</div>", "{\"key\": [1, 2.5, -3e10, null, true]}", "SELECT * FROM t WHERE a<>b;",
    "I'm you're they've he'll she'd it's I'M YOU'RE THEY'VE HE'LL SHE'D IT'S", "rock'n'roll o'clock '''",
    "12345 3.14159 1,000,000 0x1F 1e-9 ½ ² ³ ٣٤٥ ४५६", "价格是１２３元。你好，世界！", "日本語のテキスト、カタカナ、ひらがな",
    "한국어 문장입니다.", "Привет, как дела?", "Ελληνικά κείμενα", "مرحبا بالعالم، كيف حالك؟", "हिन्दी में लिखा गया वाक्य",
    "தமிழ் எழுத்து", "ภาษาไทยไม่มีช่องว่าง", "emoji 😀👍🏽👨‍👩‍👧‍👦🇫🇷 ok", "café naïve résumé coöperate",
    "e\u0301 a\u0308 combining", "ſtraße ﬁnance Ⅻ ①②", "nbsp\u00a0here\u3000ideo\u2003em\u200bzw",
    "!!!??? ... --- *** ### $$$ %%% ^^^", " !x", " (y)", "a  b   c    d", "x \n y", "end with space ",
    "<|im_start|>user\nHi there<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n",
    "mixed\u00a0\n\u00a0spaces", "\u2028\u2029\u0085", "\x0b\x0c vertical", "A" * 600, "😀" * 300,
    "word" + "-" * 700 + "word", "longwordwithoutspaces" * 40,
]

POOL = (list("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789") * 3
        + list(" " * 20) + list("\t\n\r") * 3 + list("'\".,;:!?()[]{}<>/\\|-_=+*&^%$#@~`")
        + list("éüßñçøåæœ") + list("中文字符日本語한국어") + list("ابتثجحخدذ") + list("अआइईकखगघ्ािी")
        + ["\u0301", "\u0308", "\u200d", "\ufe0f", "\u00a0", "\u3000", "\u2003", "ſ", "K", "Ⅻ", "½", "٣", "😀", "👍", "🏽", "🇫"]
        + ["'s", "'t", "'re", "'ve", "'m", "'ll", "'d", "'S", "'LL"])


def fuzz(rng, n):
    out = []
    for _ in range(n):
        out.append("".join(rng.choice(POOL) for _ in range(rng.randint(1, 60))))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tokenizer-json", required=True)
    ap.add_argument("--tokenizer-bin", required=True)
    ap.add_argument("--bpe-encode", required=True)
    ap.add_argument("--fuzz", type=int, default=3000)
    ap.add_argument("--seed", type=int, default=1)
    a = ap.parse_args()
    from tokenizers import Tokenizer
    tk = Tokenizer.from_file(a.tokenizer_json)
    texts = [unicodedata.normalize("NFC", t) for t in CORPUS + fuzz(random.Random(a.seed), a.fuzz)]
    texts = [t for t in texts if "\0" not in t and t]
    with tempfile.NamedTemporaryFile(delete=False) as f:
        f.write(b"\0".join(t.encode("utf-8") for t in texts))
        path = f.name
    try:
        out = subprocess.run([a.bpe_encode, a.tokenizer_bin, "--batch", path],
                             check=True, capture_output=True, text=True).stdout.split("\n")
    finally:
        os.unlink(path)
    bad = 0
    for i, t in enumerate(texts):
        want = tk.encode(t, add_special_tokens=False).ids
        got = [int(x) for x in out[i].split()] if out[i].strip() else []
        if got != want:
            bad += 1
            if bad <= 15:
                print(f"MISMATCH {t!r}\n  hf:     {want[:40]}\n  engine: {got[:40]}")
                print("  hf pieces:", [tk.decode([x]) for x in want[:20]])
    print(f"{len(texts) - bad}/{len(texts)} texts match")
    if bad:
        print("TOKENIZER CHECK FAILED")
        sys.exit(1)
    print("TOKENIZER CHECK PASS")


if __name__ == "__main__":
    main()
