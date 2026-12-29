#!/usr/bin/env python3
"""learn.py FEATURES OUT.swift: the shapes of the Mandarin tones, learned from real recordings.

FEATURES is what `measure` (measure.swift, see tones.sh) wrote about each syllable: its six points of pitch and what's
beside it. For each tone this finds the shape it usually takes, what the syllables beside it do to that shape and how
far people stray from it. Each speaker's own middle and range are worked out along the way. A third of the speakers,
and half of the single syllables, are never learned from: what the app gets is tested on them (measure.swift, `test`).
Needs numpy. Nothing of the recordings themselves ends up in the file, only these few hundred numbers.
"""
import collections, hashlib, sys
import numpy as np

SIZE, BESIDE, TAIL, RANGE = 9, 12, 6.0, 0.3
IS_PITCH = np.array([1.0] * 6 + [0] * 3)

def pick(s, n): return int(hashlib.md5(s.encode()).hexdigest(), 16) % n
def speaker(name): return "one" if name.startswith("one/") else name.split("/")[-1][:7]
def is_kept_apart(name):
    """not learned from: a third of the speakers; of the single syllables half, all four tones of one together"""
    return pick(name.split("/")[-1].split(".")[0][:-1], 2) == 0 if name.startswith("one/") else pick(speaker(name), 3) == 0

def read(path):
    words = collections.OrderedDict()
    for line in open(path):
        r = line.split()
        words.setdefault(r[0], []).append((int(r[3]), int(r[4]), np.array([float(x) for x in r[5:]]) if r[5] != "-" else None))
    return {k: v for k, v in words.items() if sum(x[2] is not None for x in v) >= max(1, len(v) - 1)}

def row(x): return np.r_[x[:6], np.clip(x[6], -1.2, 1.2) * 3, np.clip(x[7], -15, 10) / 3, np.clip(x[8], 0, 1) * 4]
def beside(v, i, m):
    n = len(v); a = v[i - 1][2] if i else None; b = v[i + 1][2] if i + 1 < n else None
    near = lambda p, k: [0, 0] if p is None else [float(np.clip(p[j] - m, -9, 9)) for j in k]
    return np.array([1, i == 0, i == n - 1, n == 1, i > 0 and a is None, i + 1 < n and b is None, *near(a, (5, 3)), *near(b, (0, 2)),
                     i > 0 and v[i][1], i + 1 < n and v[i + 1][1]], float)

def fits(M, v, i, t, g, ranges):
    y = row(v[i][2]); u = np.array([beside(v, i, m) for m in g]) @ M["rows"][t]
    d = (y[None] - g[:, None] * IS_PITCH)[:, None, :] - u[:, None, :] * np.where(IS_PITCH > 0, ranges[:, None], 1.0)[None]
    return -(TAIL + SIZE) / 2 * np.log1p(np.einsum("mrj,jk,mrk->mr", d, M["tight"][t], d) / TAIL) + M["weight"][t]

def learn(words, rounds=7, hold=8.0, own=40, single=0.3):
    R = [(k, i, v[i][0], row(v[i][2])) for k, v in words.items() for i in range(len(v)) if v[i][2] is not None]
    Y = np.array([r[3] for r in R]); T = np.array([r[2] for r in R]); names, S = np.unique([speaker(r[0]) for r in R], return_inverse=True)
    first = np.array([single if speaker(r[0]) == "one" else 1.0 for r in R]); w = first.copy()   # one voice shouldn't decide
    m = np.array([np.median(Y[S == i][:, :6]) for i in range(len(names))]); wide = np.ones(len(names))
    L = np.eye(BESIDE) * hold; L[0, 0] = 1e-3
    for n in range(rounds):
        X = np.array([beside(words[r[0]], r[1], m[S[j]]) for j, r in enumerate(R)]); Z = Y - m[S][:, None] * IS_PITCH
        s = np.where(IS_PITCH > 0, wide[S][:, None], 1.0); rows = np.zeros((6, BESIDE, SIZE)); E = np.zeros_like(Y)
        for t in range(1, 6):
            q = T == t
            for j in range(SIZE):
                A = X[q] * s[q][:, j:j + 1]; rows[t][:, j] = np.linalg.solve(A.T @ (A * w[q][:, None]) + L, A.T @ (Z[q][:, j] * w[q])); E[q, j] = Z[q][:, j] - A @ rows[t][:, j]
        pool = (E * w[:, None]).T @ E / w.sum(); tight = np.zeros((6, SIZE, SIZE)); weight = np.zeros(6)
        for t in range(1, 6):
            q = T == t; C = ((E[q] * w[q][:, None]).T @ E[q] + own * pool) / (w[q].sum() + own) + np.eye(SIZE) * 0.15
            tight[t] = np.linalg.inv(C); weight[t] = 0.5 * np.linalg.slogdet(tight[t])[1]
        M = dict(rows=rows, tight=tight, weight=weight)
        w = first * (TAIL + SIZE) / (TAIL + np.einsum("ij,ijk,ik->i", E, tight[T], E))   # what's far off counts less: some are written down wrong
        if n == rounds - 1: return M
        rs = np.exp(np.arange(-0.8, 0.81, 0.1))
        for u in range(len(names)):
            js = np.where(S == u)[0]; js = js if len(js) < 60 else js[::len(js) // 60]
            g = m[u] + np.arange(-2, 2.01, 0.25); f = np.tile(-0.5 * (np.log(rs) / RANGE) ** 2, (len(g), 1))
            for j in js: f = f + fits(M, words[R[j][0]], R[j][1], T[j], g, rs)
            a, b = np.unravel_index(f.argmax(), f.shape); m[u] = g[a]; wide[u] = rs[b]
        wide /= np.exp(np.mean(np.log(wide[names != "one"])))

def main():
    words = {k: v for k, v in read(sys.argv[1]).items() if not is_kept_apart(k)}
    M = learn(words); many = [k for k in words if speaker(k) != "one"]; people = len({speaker(k) for k in many})
    n = lambda x, d: ("%.*f" % (d, x)).rstrip("0").rstrip(".").replace("-0.", "-.").removeprefix("0") or "0"
    n2 = lambda x, d: "0" if n(x, d) in ("-", "-0", "") else ("0" + n(x, d) if n(x, d).startswith(".") else n(x, d).replace("-.", "-0."))
    lines = []
    for t in range(1, 6):
        I = M["tight"][t]
        lines.append(" ".join([str(t), n2(M["weight"][t], 3)] + [n2(x, 3) for x in M["rows"][t].ravel()] + [n2(I[i, j], 4) for i in range(SIZE) for j in range(i, SIZE)]))
    open(sys.argv[2], "w").write('''/*
 * ToneMeasured.swift — made by tools/language/tones/tones.sh, not by hand. The shapes the Mandarin tones take, learned
 * from recordings: %d words said by %d people in AISHELL-3 (Beijing Shell Shell Technology, Apache License 2.0) and %d
 * single syllables by one voice (mp3-chinese-pinyin-sound, public domain). None of the sound is in here.
 */

extension ToneShapes {
    /// A line for each tone: its number, its weight, what each thing beside a syllable does to it, and how far people stray.
    static let mandarin = ToneShapes(measured: """
    %s
    """, light: [5])
}
''' % (len(many), people, len(words) - len(many), "\n    ".join(lines)))
    print("learned from", len(many), "words by", people, "people and", len(words) - len(many), "single syllables")

if __name__ == "__main__": main()
