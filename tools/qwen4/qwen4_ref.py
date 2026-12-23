#!/usr/bin/env python3
"""Numpy reference forward pass over a converted Qwen4 Flash-MoE directory.

Reads only the converter's output (config.json, model_weights.bin/.json,
packed_experts/, ngram/) and decodes token by token exactly like the engine
(recurrent DeltaNet state, KV cache, PLE conv history), so it checks the file
format and our reading of the architecture independently of transformers.

  python qwen4_ref.py --model DIR --tokens-json ref_tokens.json --compare ref_logits.npy
  python qwen4_ref.py --model DIR --tokens 248045,846,198 --top 5
"""

from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import q4format as qf  # noqa: E402


def silu(x):
    return x / (1.0 + np.exp(-x))


def sigmoid(x):
    return 1.0 / (1.0 + np.exp(-x))


def softplus(x):
    return np.where(x > 20, x, np.log1p(np.exp(np.minimum(x, 20))))


def group_rms(x, group, eps):
    g = x.reshape(-1, group)
    return (g / np.sqrt((g * g).mean(axis=-1, keepdims=True) + eps)).reshape(x.shape)


class Qwen4Ref:
    def __init__(self, model_dir: str, dense: bool = False):
        d = Path(model_dir)
        self.dir = d
        root = json.loads((d / "config.json").read_text())
        self.fm = root["flashmoe"]
        tc = root.get("text_config", root)
        self.tc = tc
        self.H = tc["hidden_size"]
        self.L = tc["num_hidden_layers"]
        self.hc = tc["hc_count"]
        self.eps = tc["rms_norm_eps"]
        self.layer_types = tc.get("layer_types") or [
            "full_attention" if (i + 1) % tc["full_attention_interval"] == 0 else "linear_attention" for i in range(self.L)]
        man = json.loads((d / "model_weights.json").read_text())["tensors"]
        self.man = man
        self.blob = np.memmap(d / "model_weights.bin", dtype=np.uint8, mode="r")
        # sparse attention (QSA) if its file is there, else every token is attended to
        self.qsa = None
        if not dense and (d / qf.INDEXER_FILE).exists():
            self.qsa, self.qsa_blob = qf.read_indexer(d / qf.INDEXER_FILE)
        self.cache = {}
        self.cache_dtype = np.float32   # a subclass may keep dequantized weights as float16
        self.nocache = set()            # names never cached (e.g. the 2 GB lm_head)
        self.ng = self.fm.get("ngram")
        if self.ng:
            self.ng_files = [self.ngram_source(f) for f in self.ng["files"]]
        # rope
        rp = tc.get("rope_parameters") or {}
        self.theta = float(rp.get("rope_theta", tc.get("rope_theta", 1e7)))
        prf = rp.get("partial_rotary_factor", tc.get("partial_rotary_factor", 0.25))
        self.hd = tc["head_dim"]
        self.rd = int(self.hd * prf)
        self.flip = set()  # see top_k
        self.reset()

    # ---------------------------------------------------------------- file access
    # (overridable: real_smoke.py reads experts and n-gram rows over HTTP)
    def ngram_source(self, rel):
        """Row-indexable [rows] array of n-gram rows for one head file."""
        return np.memmap(self.dir / rel, dtype=qf.ngram_row_dtype(self.ng["dim"]), mode="r")

    def read_expert_blob(self, layer, e):
        size = self.fm["experts"]["expert_size"]
        path = self.dir / self.fm["experts"]["dir"] / f"layer_{layer:02d}.bin"
        with open(path, "rb") as f:
            f.seek(e * size)
            return f.read(size)

    def prefetch_experts(self, layer, experts):
        """Called with a layer's routed experts before they are used."""

    # ---------------------------------------------------------------- weights
    def raw(self, name):
        m, blob = self.man.get(name), self.blob
        if m is None and self.qsa:
            m, blob = self.qsa["tensors"][name], self.qsa_blob
        buf = blob[m["offset"]: m["offset"] + m["size"]]
        dt = m["dtype"]
        if dt == "Q8_0":
            rows, cols = m["shape"]
            return np.frombuffer(buf, dtype=qf.Q8_0_DTYPE).reshape(rows, cols // qf.QK8_0)
        np_dt = {"U32": np.uint32, "BF16": np.uint16, "F32": np.float32}[dt]
        return np.frombuffer(buf, dtype=np_dt).reshape(m["shape"])

    def mat(self, name):
        """Dequantized float32 matrix/vector for a stored tensor (MLX4 prefix or full name)."""
        if name in self.cache:
            return self.cache[name]
        if name + ".weight" in self.man and name + ".scales" in self.man:
            w = qf.dequant_mlx4(self.raw(name + ".weight"), self.raw(name + ".scales"), self.raw(name + ".biases"))
        else:
            m = self.man.get(name) or self.qsa["tensors"][name]
            r = self.raw(name)
            if m["dtype"] == "Q8_0":
                w = qf.dequant_q8_0(r)
            elif m["dtype"] == "BF16":
                w = qf.bf16_to_f32(r)
            else:
                w = np.array(r, dtype=np.float32)
        if name not in self.nocache:
            # only big matrices go to cache_dtype; norms and other vectors stay float32
            self.cache[name] = w if self.cache_dtype == np.float32 or w.ndim < 2 else w.astype(self.cache_dtype)
        return w

    def embed(self, tok):
        p = "model.embed_tokens"
        row = slice(tok, tok + 1)
        return qf.dequant_mlx4(self.raw(p + ".weight")[row], self.raw(p + ".scales")[row], self.raw(p + ".biases")[row])[0]

    def expert(self, layer, e):
        key = (layer, e)
        if key in self.cache:
            return self.cache[key]
        w = qf.unpack_expert(self.read_expert_blob(layer, e), self.H, self.tc["moe_intermediate_size"])
        if self.cache_dtype == np.float32:  # the tiny test model: cache everything
            self.cache[key] = w
        return w

    # ---------------------------------------------------------------- state
    def reset(self):
        tc = self.tc
        self.pos = 0
        # K and V of every position so far, [T, heads, dim] each, grown by doubling
        self.kv = {i: [np.zeros((64, tc["num_key_value_heads"], self.hd), np.float32) for _ in range(2)]
                   for i in range(self.L) if self.layer_types[i] != "linear_attention"}
        if self.qsa:  # per layer: one key per complete group of tokens, and the sum over the unfinished group
            dim = self.qsa["head_dim"]
            self.idx = {i: [np.zeros((16, dim), np.float32), np.zeros(dim, np.float32)] for i in self.kv}
        conv_dim = 2 * tc["linear_num_key_heads"] * tc["linear_key_head_dim"] + tc["linear_num_value_heads"] * tc["linear_value_head_dim"]
        K = tc["linear_conv_kernel_dim"]
        self.conv = {i: np.zeros((K - 1, conv_dim), np.float32) for i in range(self.L) if self.layer_types[i] == "linear_attention"}
        self.S = {i: np.zeros((tc["linear_num_value_heads"], tc["linear_key_head_dim"], tc["linear_value_head_dim"]), np.float32)
                  for i in range(self.L) if self.layer_types[i] == "linear_attention"}
        self.prev_tokens = []  # most recent last
        if self.ng:
            hist = (self.ng["conv_kernel"] - 1) * self.ng["conv_dilation"]
            self.ple_hist = np.zeros((hist, self.hc * self.H), np.float32)

    def snapshot(self):
        """What a step changes, apart from K, V and group keys: those are kept by position."""
        return (self.pos, list(self.prev_tokens), {i: a.copy() for i, a in self.conv.items()},
                {i: a.copy() for i, a in self.S.items()}, self.ple_hist.copy() if self.ng else None,
                {i: a[1].copy() for i, a in self.idx.items()} if self.qsa else None)

    def restore(self, s):
        self.pos, self.prev_tokens = s[0], list(s[1])
        self.conv, self.S = ({i: a.copy() for i, a in d.items()} for d in s[2:4])
        if self.ng:
            self.ple_hist = s[4].copy()
        if self.qsa:
            for i, a in s[5].items():
                self.idx[i][1] = a.copy()

    # ---------------------------------------------------------------- blocks
    def top_k(self, kind, layer, v, k):
        """The k best, the earlier one first where equal. Notes in self.ties if the k-th and the next
        are equal to within float32 rounding: another implementation may take either. A choice in
        self.flip is made the other way."""
        order = np.argsort(-v, kind="stable")
        if len(order) > k and v[order[k - 1]] > 0 and v[order[k - 1]] - v[order[k]] < 5e-5 * v[order[k - 1]]:
            self.ties.append((kind, layer))
            if (kind, layer) in self.flip:
                order[[k - 1, k]] = order[[k, k - 1]]
        return order[:k]

    def hc_mix(self, prefix, Hs, inject=True):
        H, hc = self.H, self.hc
        Hn = group_rms(Hs, H, self.eps) * self.mat(prefix + ".norm")
        if inject:
            di = self.mat(prefix + ".down_inj") @ Hn
            lr = di.shape[0] - hc
            low, inj = di[:lr], 2.0 * sigmoid(di[lr:])
        else:
            low, inj = self.mat(prefix + ".down") @ Hn, None
        w = sigmoid(self.mat(prefix + ".up") @ silu(low))
        x = (w * Hn).reshape(hc, H).mean(axis=0)
        return x, inj

    def ngram_rows(self, tok):
        ng = self.ng
        n = ng["ngram_size"]
        eos = ng["eos_token_id"]
        ctx = [tok]
        cut = False
        for s in range(1, n):
            t = self.prev_tokens[-s] if len(self.prev_tokens) >= s else None
            cut = cut or t is None or t == eos
            ctx.append(eos if cut else t)
        mult = ng["layer_multipliers"]
        rows = []
        for g in range(2, n + 1):
            mixed = 0
            for j in range(g):
                mixed ^= ctx[j] * mult[j]
            for k in range(ng["heads_per_ngram"]):
                h = (g - 2) * ng["heads_per_ngram"] + k
                rows.append((h, mixed % ng["head_vocab_sizes"][h]))
        return rows

    def ple(self, layer, Hs, tok):
        H, hc, ng = self.H, self.hc, self.ng
        p = f"model.layers.{layer}.ple."
        emb = np.concatenate([qf.dequant_ngram_rows(np.array(self.ng_files[h][r:r + 1]), ng["dim"])[0]
                              for h, r in self.ngram_rows(tok)])
        key = group_rms(self.mat(p + "key_proj") @ emb, H, self.eps) * self.mat(p + "norm_key")
        value = self.mat(p + "value_proj") @ emb
        query = group_rms(Hs, H, self.eps) * self.mat(p + "norm_query")
        gate = (key * query).reshape(hc, H).sum(axis=1) / math.sqrt(H)
        gate = np.sign(gate) * np.sqrt(np.maximum(np.abs(gate), 1e-6))
        gv = (sigmoid(gate)[:, None] * value[None, :]).reshape(-1)
        normed = group_rms(gv, H, self.eps) * self.mat(p + "norm_conv")
        w = self.mat(p + "conv1d")  # [C, K]
        K, dil = ng["conv_kernel"], ng["conv_dilation"]
        seq = np.concatenate([self.ple_hist, normed[None, :]], axis=0)  # oldest first, current last
        acc = np.zeros_like(normed)
        for k in range(K):
            acc += w[:, k] * seq[len(seq) - 1 - (K - 1 - k) * dil]
        self.ple_hist = seq[1:]
        return gv + silu(acc)

    def linear_attn(self, i, x):
        tc = self.tc
        p = f"model.layers.{i}.linear_attn."
        nk, nv = tc["linear_num_key_heads"], tc["linear_num_value_heads"]
        dk, dv = tc["linear_key_head_dim"], tc["linear_value_head_dim"]
        qkv = self.mat(p + "in_proj_qkv") @ x
        z = self.mat(p + "in_proj_z") @ x
        b = self.mat(p + "in_proj_b") @ x
        a = self.mat(p + "in_proj_a") @ x
        w = self.mat(p + "conv1d.weight")  # [C, K]
        seq = np.concatenate([self.conv[i], qkv[None, :]], axis=0)
        conv = silu((seq.T * w).sum(axis=1))
        self.conv[i] = seq[1:]
        q = conv[: nk * dk].reshape(nk, dk)
        k = conv[nk * dk: 2 * nk * dk].reshape(nk, dk)
        v = conv[2 * nk * dk:].reshape(nv, dv)
        q = q / np.sqrt((q * q).sum(-1, keepdims=True) + 1e-6) / math.sqrt(dk)
        k = k / np.sqrt((k * k).sum(-1, keepdims=True) + 1e-6)
        beta = sigmoid(b)
        g = -np.exp(self.mat(p + "A_log")) * softplus(a + self.mat(p + "dt_bias"))
        rep = nv // nk
        out = np.zeros((nv, dv), np.float32)
        S = self.S[i]
        for h in range(nv):
            kh = h // rep
            S[h] *= np.exp(g[h])
            kv_mem = S[h].T @ k[kh]
            delta = (v[h] - kv_mem) * beta[h]
            S[h] += np.outer(k[kh], delta)
            out[h] = S[h].T @ q[kh]
        nw = self.mat(p + "norm.weight")
        zz = z.reshape(nv, dv)
        normed = out / np.sqrt((out * out).mean(-1, keepdims=True) + self.eps) * nw
        gate = sigmoid(zz) if (tc.get("output_gate_type") or tc.get("hidden_act")) == "sigmoid" else silu(zz)
        return self.mat(p + "out_proj") @ (normed * gate).reshape(-1)

    def rope(self, x, pos):
        rd = self.rd
        half = rd // 2
        inv = 1.0 / (self.theta ** (np.arange(0, rd, 2, dtype=np.float64) / rd))
        ang = pos * inv
        cos, sin = np.cos(ang).astype(np.float32), np.sin(ang).astype(np.float32)
        x = x.copy()
        x1, x2 = x[..., :half].copy(), x[..., half:rd].copy()
        x[..., :half] = x1 * cos - x2 * sin
        x[..., half:rd] = x2 * cos + x1 * sin
        return x

    def qsa_select(self, i, x):
        """Positions this token attends to, or None for all of them."""
        qs = self.qsa
        p = f"model.layers.{i}.self_attn.indexer."
        nh, dim, g, budget = qs["n_heads"], qs["head_dim"], qs["group"], qs["budget"]
        qk = self.mat(p + "qk_proj") @ x
        st, pos = self.idx[i], self.pos
        st[1] = qk[nh * dim:] + (st[1] if pos % g else 0)
        if pos % g == g - 1:  # the group is complete: mean, norm, rope at its first token
            if pos // g == len(st[0]):
                st[0] = np.concatenate([st[0], np.zeros_like(st[0])])
            st[0][pos // g] = self.rope(group_rms(st[1] / g, dim, self.eps) * self.mat(p + "k_norm"), pos - g + 1)
        n, groups = pos + 1, (pos + 1) // g
        if groups <= budget // g:
            return None
        q = self.rope(group_rms(qk[: nh * dim], dim, self.eps).reshape(nh, dim) * self.mat(p + "q_norm"), pos)
        score = np.maximum(st[0][:groups] @ q.T, 0).sum(axis=1)
        top = np.sort(self.top_k("group", i, score, budget // g))
        return np.concatenate([(top[:, None] * g + np.arange(g)).reshape(-1), np.arange(groups * g, n)])

    def full_attn(self, i, x):
        tc = self.tc
        p = f"model.layers.{i}.self_attn."
        nh, nkv, hd = tc["num_attention_heads"], tc["num_key_value_heads"], self.hd
        qg = (self.mat(p + "q_proj") @ x).reshape(nh, 2 * hd)
        q, gate = qg[:, :hd], qg[:, hd:].reshape(-1)
        k = (self.mat(p + "k_proj") @ x).reshape(nkv, hd)
        v = (self.mat(p + "v_proj") @ x).reshape(nkv, hd)
        q = group_rms(q.reshape(-1), hd, self.eps).reshape(nh, hd) * self.mat(p + "q_norm.weight")
        k = group_rms(k.reshape(-1), hd, self.eps).reshape(nkv, hd) * self.mat(p + "k_norm.weight")
        q, k = self.rope(q, self.pos), self.rope(k, self.pos)
        if self.pos == len(self.kv[i][0]):
            self.kv[i] = [np.concatenate([a, np.zeros_like(a)]) for a in self.kv[i]]
        self.kv[i][0][self.pos], self.kv[i][1][self.pos] = k, v
        K, V = (a[: self.pos + 1] for a in self.kv[i])  # [T, nkv, hd]
        if self.qsa:
            sel = self.qsa_select(i, x)
            if sel is not None:
                K, V = K[sel], V[sel]
        rep = nh // nkv
        out = np.zeros((nh, hd), np.float32)
        for h in range(nh):
            s = K[:, h // rep] @ q[h] / math.sqrt(hd)
            s = np.exp(s - s.max())
            s /= s.sum()
            out[h] = s @ V[:, h // rep]
        return self.mat(p + "o_proj") @ (out.reshape(-1) * sigmoid(gate))

    def moe(self, i, x):
        tc = self.tc
        p = f"model.layers.{i}.mlp."
        logits = self.mat(p + "gate") @ x
        pr = np.exp(logits - logits.max())
        pr /= pr.sum()
        K = tc["num_experts_per_tok"]
        top = self.top_k("expert", i, pr, K)
        wts = pr[top]
        if tc.get("norm_topk_prob", True):
            wts = wts / wts.sum()
        y = np.zeros(self.H, np.float32)
        self.prefetch_experts(i, [int(e) for e in top])
        for e, w in zip(top, wts):
            ex = self.expert(i, int(e))
            y += w * (ex["down"] @ (silu(ex["gate"] @ x) * (ex["up"] @ x)))
        sp = p + "shared_expert."
        sh = self.mat(sp + "down_proj") @ (silu(self.mat(sp + "gate_proj") @ x) * (self.mat(sp + "up_proj") @ x))
        sg = sigmoid((self.mat(p + "shared_expert_gate") @ x)[0])
        return y + sg * sh, top

    # ---------------------------------------------------------------- step
    def step(self, tok, want_logits=True):
        H, hc = self.H, self.hc
        self.ties = []
        Hs = np.tile(self.embed(tok), hc).astype(np.float32)
        routes = []
        for i in range(self.L):
            if self.ng and i == self.ng["ple_layer"]:
                Hs = Hs + self.ple(i, Hs, tok)
            x, inj = self.hc_mix(f"model.layers.{i}.attn_hc", Hs)
            y = self.linear_attn(i, x) if self.layer_types[i] == "linear_attention" else self.full_attn(i, x)
            Hs = Hs + (inj[:, None] * y[None, :]).reshape(-1)
            x2, inj2 = self.hc_mix(f"model.layers.{i}.mlp_hc", Hs)
            y2, top = self.moe(i, x2)
            routes.append(top)
            Hs = Hs + (inj2[:, None] * y2[None, :]).reshape(-1)
        out, _ = self.hc_mix("model.hc_head", Hs, inject=False)
        logits = self.mat("lm_head") @ out if want_logits else None
        self.prev_tokens.append(tok)
        self.pos += 1
        return logits, routes


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", required=True)
    ap.add_argument("--tokens", default=None, help="comma-separated token ids")
    ap.add_argument("--tokens-json", default=None)
    ap.add_argument("--tokens-bin", default=None, help="u32 count + u32 ids, as the engine reads them")
    ap.add_argument("--compare", default=None, help="reference logits .npy [T, V]")
    ap.add_argument("--save", default=None)
    ap.add_argument("--dense", action="store_true", help="attend to every token, as without the indexer file")
    ap.add_argument("--top", type=int, default=0)
    args = ap.parse_args()
    if args.tokens_bin:
        toks = np.fromfile(args.tokens_bin, dtype=np.uint32)[1:].tolist()
    elif args.tokens:
        toks = [int(t) for t in args.tokens.split(",")]
    else:
        toks = json.loads(Path(args.tokens_json).read_text())["tokens"]
    m = Qwen4Ref(args.model, dense=args.dense)
    outs = []
    for t in toks:
        lg, _ = m.step(t)
        outs.append(lg)
        if args.top:
            top = np.argsort(-lg)[: args.top]
            print(t, "->", [(int(j), round(float(lg[j]), 3)) for j in top])
    outs = np.stack(outs)
    if args.save:
        np.save(args.save, outs)
    if args.compare:
        ref = np.load(args.compare)
        d = np.abs(outs - ref)
        agree = float((outs.argmax(-1) == ref.argmax(-1)).mean())
        print(f"max|diff| {d.max():.3e}  mean|diff| {d.mean():.3e}  ref std {ref.std():.3f}  argmax agree {agree:.3f}")
        per = d.max(axis=1)
        print("per-position max|diff|:", " ".join(f"{x:.1e}" for x in per))
        ok = d.max() < 1e-3 * max(1.0, float(np.abs(ref).max()))
        print("PASS" if ok else "FAIL")
        sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
