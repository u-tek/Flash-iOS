#!/usr/bin/env python3
"""Build a tiny random Qwen4 MoE checkpoint plus transformers reference logits.

Every weight that the converter quantizes is drawn on that format's exact grid
(MLX 4-bit affine groups of 64 with power-of-two scales; Q8_0 blocks of 32 with
power-of-two scales), so conversion is lossless and the engine's logits must
match transformers to float32 rounding. A layout or math bug shows up as a
large error instead of hiding inside quantization noise.

The indexer budget is 32 tokens (2048 in the real model), so most of the reference text runs
through the sparse attention. ref_logits_dense.npy is the same model attending to every token:
what the engine computes for a model converted without the indexer file.

Output dir: config.json, model.safetensors(+index), ref_tokens.json, ref_logits.npy, ref_logits_dense.npy
Needs: torch, transformers with Qwen4 (>= 5.26), safetensors, numpy.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import q4format as qf  # noqa: E402


def tiny_config_dict(eos: int = 4000):
    n_layers = 8
    return dict(
        vocab_size=4096, hidden_size=512, num_hidden_layers=n_layers,
        num_attention_heads=4, num_key_value_heads=2, head_dim=256,
        linear_conv_kernel_dim=4, linear_key_head_dim=128, linear_value_head_dim=128,
        linear_num_key_heads=2, linear_num_value_heads=4,
        moe_intermediate_size=128, shared_expert_intermediate_size=128,
        num_experts_per_tok=4, num_experts=16, norm_topk_prob=True,
        full_attention_interval=4,
        layer_types=["full_attention" if (i + 1) % 4 == 0 else "linear_attention" for i in range(n_layers)],
        rms_norm_eps=1e-6, hidden_act="silu", output_gate_type="sigmoid",
        rope_parameters={"mrope_interleaved": True, "mrope_section": [11, 11, 10], "partial_rotary_factor": 0.25,
                         "rope_theta": 10000000, "rope_type": "default"},
        partial_rotary_factor=0.25,
        max_position_embeddings=4096, bos_token_id=eos, eos_token_id=eos, tie_word_embeddings=False,
        hc_count=4, hc_lowrank=64, ple_layer_ids=[2], ple_embed_dim=2048, ple_conv_kernel_size=4,
        ngram_size=3, heads_per_ngram=8, ngram_vocab_size_base=1000, make_ngram_vocab_size_divisible_by=128,
        split_ngram_parts=4,
        indexer_n_heads=4, indexer_kv_heads=1, indexer_head_dim=128, indexer_budget=32, indexer_compress_ratio=4,
    )


# ----------------------------------------------------------------------------
# grid-exact random tensors
# ----------------------------------------------------------------------------

def pow2_at_most(x: float) -> float:
    return float(2.0 ** np.floor(np.log2(x)))


def grid_mlx4(rng, shape, std):
    """Values (q + m) * 2^-k, q in [0,15] with 0 and 15 in every group of 64 (last axis)."""
    *lead, cols = shape
    assert cols % 64 == 0
    s = pow2_at_most(std / 5.0)
    q = rng.integers(0, 16, size=shape)
    g = q.reshape(*lead, cols // 64, 64)
    idx = np.argsort(rng.random(g.shape), axis=-1)[..., :2]
    np.put_along_axis(g, idx[..., :1], 0, axis=-1)
    np.put_along_axis(g, idx[..., 1:], 15, axis=-1)
    m = rng.integers(-15, 1, size=(*lead, cols // 64, 1))
    return ((g + m) * s).reshape(shape).astype(np.float32)


def grid_q8(rng, shape, std):
    """Values q * 2^-k, q in [-127,127] with |q| = 127 in every block of 32 (last axis)."""
    *lead, cols = shape
    assert cols % 32 == 0
    s = pow2_at_most(std / 73.0)
    q = rng.integers(-127, 128, size=shape)
    b = q.reshape(*lead, cols // 32, 32)
    idx = rng.integers(0, 32, size=(*lead, cols // 32, 1))
    sign = np.where(rng.random((*lead, cols // 32, 1)) < 0.5, -127, 127)
    np.put_along_axis(b, idx, sign, axis=-1)
    return (b * s).reshape(shape).astype(np.float32)


def grid_plus1(rng, shape):
    """Norm weights w with (1 + w) exact in bf16: w = j/64, j in [-16, 16]."""
    return (rng.integers(-16, 17, size=shape) / 64.0).astype(np.float32)


def bf16_exact(x):
    return qf.round_bf16(np.asarray(x, dtype=np.float32))


def fill_weights(model, rng):
    import torch
    sd = model.state_dict()
    new = {}
    for name, t in sd.items():
        shape = tuple(t.shape)
        if t.dtype in (torch.int64, torch.int32):
            continue
        fan_in = shape[-1] if len(shape) >= 2 else 1
        std = 1.0 / np.sqrt(fan_in)
        if name.endswith("experts.gate_up_proj") or name.endswith("experts.down_proj"):
            w = grid_mlx4(rng, shape, std)
        elif "ngram_embedding" in name:
            w = grid_mlx4(rng, shape, 0.5)
        elif name.endswith("embed_tokens.weight"):
            w = grid_mlx4(rng, shape, 0.5)
        elif ("hyper_connection" in name and ("input_mix_weight" in name or "block_inject" in name)) or \
                name.endswith("ple.key_proj.weight") or name.endswith("ple.value_proj.weight") or \
                name.endswith("indexer.index_qk_proj.weight"):
            w = grid_q8(rng, shape, std * (2.0 if "input_mix_weight_up" in name else 1.0))
        elif name.endswith("hc_norm.weight") or any(name.endswith(f"ple.{n}.weight") for n in ("norm_key", "norm_query", "norm_conv")) \
                or name.endswith(("q_norm.weight", "k_norm.weight", "q_layernorm.weight", "k_layernorm.weight")):
            w = grid_plus1(rng, shape)
        elif name.endswith("ple.conv1d.weight") or name.endswith("linear_attn.conv1d.weight"):
            w = bf16_exact(rng.normal(0, 0.5, size=shape))
        elif name.endswith("A_log"):
            w = bf16_exact(np.log(rng.uniform(1.0, 8.0, size=shape)))
        elif name.endswith("dt_bias"):
            w = bf16_exact(rng.normal(0.5, 0.5, size=shape))
        elif name.endswith("linear_attn.norm.weight"):
            w = bf16_exact(rng.uniform(0.5, 1.5, size=shape))
        elif len(shape) == 2:
            w = grid_mlx4(rng, shape, std)
        else:
            raise SystemExit(f"no rule for {name} {shape}")
        new[name] = torch.from_numpy(bf16_exact(w).reshape(shape))
    missing = [n for n in sd if n not in new and sd[n].dtype not in (torch.int64, torch.int32)]
    assert not missing, missing
    model.load_state_dict(new, strict=False)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--tokens", type=int, default=160)
    args = ap.parse_args()

    import torch
    from safetensors.numpy import save_file
    from transformers import Qwen4MoeForCausalLM, Qwen4MoeTextConfig

    torch.manual_seed(args.seed)
    rng = np.random.default_rng(args.seed)
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    cfgd = tiny_config_dict()
    config = Qwen4MoeTextConfig(**cfgd)
    config._attn_implementation = "eager"
    model = Qwen4MoeForCausalLM(config).float().eval()
    fill_weights(model, rng)

    # ---- save checkpoint (bf16 like the real one; int buffers as I64) ----
    tensors = {}
    for name, t in model.state_dict().items():
        a = t.detach().cpu().numpy()
        tensors[name] = qf.f32_to_bf16(a).view(np.uint16) if a.dtype == np.float32 else a
    # numpy safetensors has no bf16 dtype: write raw with a custom header
    write_safetensors(out / "model.safetensors", tensors, bf16_names={n for n, a in tensors.items() if a.dtype == np.uint16})
    (out / "model.safetensors.index.json").write_text(json.dumps(
        {"metadata": {}, "weight_map": {n: "model.safetensors" for n in tensors}}, indent=1))
    cfg_out = config.to_dict()
    cfg_out["model_type"] = "qwen4_moe_text"
    (out / "config.json").write_text(json.dumps(cfg_out, indent=2, default=str))

    # ---- reference tokens: random ids, an EOS mid-sequence, a repeated n-gram ----
    eos = cfgd["eos_token_id"]
    margin = topk_margin_recorder(Qwen4MoeForCausalLM)
    for attempt in range(60):
        toks = rng.integers(0, cfgd["vocab_size"], size=args.tokens).tolist()
        toks[0] = eos
        toks[args.tokens // 3] = eos
        toks[args.tokens // 2: args.tokens // 2 + 3] = toks[5:8]
        margin.clear()
        with torch.no_grad():
            ids = torch.tensor([toks])
            logits = model(input_ids=ids).logits[0].float().numpy()
        # A tie for the last place in the attention's selection may go either way (a group that no
        # query head likes scores exactly 0): use a text where rounding can't change the choice.
        if min(margin) > 1e-3:
            break
    else:
        raise SystemExit("no text without a near-tie in the sparse attention")
    print(f"text {attempt}: smallest selection margin {min(margin):.1e} over {len(margin)} choices")
    with torch.no_grad():
        # incremental decode with cache must agree with the full forward
        from transformers import DynamicCache
        cache = DynamicCache(config=config)
        inc = []
        for i in range(len(toks)):
            o = model(input_ids=ids[:, i:i + 1], past_key_values=cache, use_cache=True)
            cache = o.past_key_values
            inc.append(o.logits[0, -1].float().numpy())
        inc = np.stack(inc)
    diff = float(np.abs(inc - logits).max())
    print(f"transformers full vs incremental max |diff| = {diff:.3e} (logit std {logits.std():.3f})")
    np.save(out / "ref_logits.npy", logits.astype(np.float32))

    model.config.indexer_budget = 4096
    for m in model.modules():
        if hasattr(m, "token_budget"):
            m.token_budget = 4096
    with torch.no_grad():
        dense = model(input_ids=ids).logits[0].float().numpy()
    far = np.abs(dense - logits).max(axis=1)
    first = int(np.flatnonzero(far > 1e-3)[0])
    print(f"sparse and dense attention part at position {first}, differ by up to {far.max():.2f} after it")
    np.save(out / "ref_logits_dense.npy", dense.astype(np.float32))
    (out / "ref_tokens.json").write_text(json.dumps({"tokens": toks, "incremental_vs_full_max_diff": diff}))
    print(f"wrote {out}: {len(tensors)} tensors, {len(toks)} reference tokens")


def topk_margin_recorder(cls):
    """Gap between the last selected and the first left-out group, for every choice the indexer makes."""
    module = sys.modules[cls.__module__]
    inner, margin = module.select_topk_indices, []

    def select(scores, budget, *a, **kw):
        if scores.shape[-1] > budget:
            top = scores.sort(dim=-1, descending=True).values
            gap = (top[..., budget - 1] - top[..., budget])[top[..., budget] != float("-inf")]
            margin.extend(gap.flatten().tolist())
        return inner(scores, budget, *a, **kw)

    module.select_topk_indices = select
    return margin


def write_safetensors(path: Path, tensors: dict, bf16_names: set):
    import struct
    header = {}
    off = 0
    blobs = []
    dt = {np.dtype(np.float32): "F32", np.dtype(np.int64): "I64", np.dtype(np.int32): "I32", np.dtype(np.uint16): "BF16"}
    for name in sorted(tensors):
        a = np.ascontiguousarray(tensors[name])
        b = a.tobytes()
        header[name] = {"dtype": "BF16" if name in bf16_names else dt[a.dtype], "shape": list(a.shape),
                        "data_offsets": [off, off + len(b)]}
        blobs.append(b)
        off += len(b)
    h = json.dumps(header).encode()
    h += b" " * ((8 - len(h) % 8) % 8)
    with open(path, "wb") as f:
        f.write(struct.pack("<Q", len(h)))
        f.write(h)
        for b in blobs:
            f.write(b)


if __name__ == "__main__":
    main()
