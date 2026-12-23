"""Qwen4 -> Flash-MoE file format: quantizers, dequantizers and the tensor plan.

Shared by the converter (convert_qwen4.py), the numpy reference forward pass
(qwen4_ref.py) and the tiny-model test generator (make_tiny_qwen4.py), so the
three can never disagree about a byte layout.

Formats
-------
MLX4   MLX affine 4-bit, group 64 along the input dim (what the engine's
       existing kernels read): weight U32 [rows, cols/8] (8 nibbles per word,
       element 0 in the low bits), scales BF16 [rows, cols/64],
       biases BF16 [rows, cols/64].  w = q * scale + bias.
Q8_0   GGML Q8_0: per row, blocks of 32: {f16 d; int8 qs[32]} = 34 bytes.
       w = d * q.  Used for the hyper-connection and PLE projections.
BF16 / F32  raw little-endian.

Experts:  packed_experts/layer_XX.bin, expert e at e * EXPERT_SIZE, each
          expert = gate(w,s,b) up(w,s,b) down(w,s,b) in MLX4 — byte-identical to
          the layout the engine already streams for Qwen3.5.
N-gram:   ngram/head_XX.bin, one file per hash head, row r at r * 72 bytes:
          {u32 w[16]; bf16 scales[2]; bf16 biases[2]} (MLX4, 128 dims).
"""

from __future__ import annotations

import json

import numpy as np

GROUP = 64          # MLX group size
QK8_0 = 32          # Q8_0 block size

Q8_0_DTYPE = np.dtype([("d", "<f2"), ("qs", "i1", (QK8_0,))])
assert Q8_0_DTYPE.itemsize == 34


# ----------------------------------------------------------------------------
# bf16 helpers (bf16 is stored as uint16)
# ----------------------------------------------------------------------------

def bf16_to_f32(u16: np.ndarray) -> np.ndarray:
    return (np.asarray(u16, dtype=np.uint16).astype(np.uint32) << 16).view(np.float32)


def f32_to_bf16(x: np.ndarray) -> np.ndarray:
    """Round-to-nearest-even float32 -> bf16 bits (uint16)."""
    u = np.ascontiguousarray(x, dtype=np.float32).view(np.uint32).astype(np.uint64)
    u = (u + 0x7FFF + ((u >> 16) & 1)) >> 16
    return u.astype(np.uint16)


def round_bf16(x: np.ndarray) -> np.ndarray:
    return bf16_to_f32(f32_to_bf16(x))


# ----------------------------------------------------------------------------
# MLX 4-bit affine
# ----------------------------------------------------------------------------

def quant_mlx4(w: np.ndarray, group: int = GROUP):
    """w: float32 [rows, cols] -> (packed u32 [rows, cols/8], scales u16, biases u16)."""
    w = np.ascontiguousarray(w, dtype=np.float32)
    rows, cols = w.shape
    if cols % group:
        raise ValueError(f"cols {cols} not a multiple of group {group}")
    g = w.reshape(rows, cols // group, group)
    wmin = g.min(axis=-1)
    wmax = g.max(axis=-1)
    scale = (wmax - wmin) / 15.0
    s16 = f32_to_bf16(np.where(scale > 0, scale, 1.0).astype(np.float32))
    b16 = f32_to_bf16(wmin)
    s = bf16_to_f32(s16)[..., None]
    b = bf16_to_f32(b16)[..., None]
    q = np.clip(np.rint((g - b) / s), 0, 15).astype(np.uint32)
    q = q.reshape(rows, cols // 8, 8)
    packed = np.zeros((rows, cols // 8), dtype=np.uint32)
    for n in range(8):
        packed |= q[:, :, n] << np.uint32(4 * n)
    return packed, s16, b16


def dequant_mlx4(packed: np.ndarray, scales: np.ndarray, biases: np.ndarray, group: int = GROUP) -> np.ndarray:
    rows, pc = packed.shape
    cols = pc * 8
    q = np.empty((rows, pc, 8), dtype=np.float32)
    for n in range(8):
        q[:, :, n] = (packed >> np.uint32(4 * n)) & np.uint32(0xF)
    q = q.reshape(rows, cols // group, group)
    s = bf16_to_f32(scales).reshape(rows, cols // group, 1)
    b = bf16_to_f32(biases).reshape(rows, cols // group, 1)
    return (q * s + b).reshape(rows, cols)


# ----------------------------------------------------------------------------
# GGML Q8_0
# ----------------------------------------------------------------------------

def quant_q8_0(w: np.ndarray) -> np.ndarray:
    """w: float32 [rows, cols] -> structured array [rows, cols/32] of Q8_0 blocks."""
    w = np.ascontiguousarray(w, dtype=np.float32)
    rows, cols = w.shape
    if cols % QK8_0:
        raise ValueError(f"cols {cols} not a multiple of {QK8_0}")
    blk = w.reshape(rows, cols // QK8_0, QK8_0)
    amax = np.abs(blk).max(axis=-1)
    d16 = (amax / 127.0).astype(np.float16)
    d = d16.astype(np.float32)[..., None]
    with np.errstate(divide="ignore", invalid="ignore"):
        q = np.where(d > 0, np.rint(blk / np.where(d > 0, d, 1.0)), 0.0)
    out = np.empty((rows, cols // QK8_0), dtype=Q8_0_DTYPE)
    out["d"] = d16
    out["qs"] = np.clip(q, -127, 127).astype(np.int8)
    return out


def dequant_q8_0(blocks: np.ndarray) -> np.ndarray:
    rows, nb = blocks.shape
    return (blocks["d"].astype(np.float32)[..., None] * blocks["qs"].astype(np.float32)).reshape(rows, nb * QK8_0)


def q8_0_nbytes(rows: int, cols: int) -> int:
    return rows * (cols // QK8_0) * Q8_0_DTYPE.itemsize


# ----------------------------------------------------------------------------
# Experts (MLX4, gate/up/down) — identical to the engine's 4-bit layout
# ----------------------------------------------------------------------------

def expert_layout(hidden: int, inter: int, group: int = GROUP):
    """Byte offsets of the 9 components inside one packed expert (4-bit)."""
    comps = []
    off = 0
    for name, rows, cols in (("gate", inter, hidden), ("up", inter, hidden), ("down", hidden, inter)):
        for part, nbytes in (("w", rows * cols // 8 * 4), ("s", rows * cols // group * 2), ("b", rows * cols // group * 2)):
            comps.append((name, part, off, nbytes, rows, cols))
            off += nbytes
    return comps, off


def pack_expert(gate: np.ndarray, up: np.ndarray, down: np.ndarray) -> bytes:
    parts = []
    for w in (gate, up, down):
        p, s, b = quant_mlx4(w)
        parts += [p.tobytes(), s.tobytes(), b.tobytes()]
    return b"".join(parts)


def unpack_expert(blob: bytes, hidden: int, inter: int):
    comps, total = expert_layout(hidden, inter)
    assert len(blob) == total, (len(blob), total)
    out = {}
    for name in ("gate", "up", "down"):
        c = [x for x in comps if x[0] == name]
        rows, cols = c[0][4], c[0][5]
        w = np.frombuffer(blob, np.uint32, rows * cols // 8, c[0][2]).reshape(rows, cols // 8)
        s = np.frombuffer(blob, np.uint16, rows * cols // GROUP, c[1][2]).reshape(rows, cols // GROUP)
        b = np.frombuffer(blob, np.uint16, rows * cols // GROUP, c[2][2]).reshape(rows, cols // GROUP)
        out[name] = dequant_mlx4(w, s, b)
    return out


# ----------------------------------------------------------------------------
# N-gram rows: MLX4 per row, record = {u32 w[dim/8]; bf16 s[dim/64]; bf16 b[dim/64]}
# ----------------------------------------------------------------------------

def ngram_row_dtype(dim: int) -> np.dtype:
    return np.dtype([("w", "<u4", (dim // 8,)), ("s", "<u2", (dim // GROUP,)), ("b", "<u2", (dim // GROUP,))])


def quant_ngram_rows(rows: np.ndarray) -> np.ndarray:
    n, dim = rows.shape
    p, s, b = quant_mlx4(rows)
    rec = np.empty(n, dtype=ngram_row_dtype(dim))
    rec["w"] = p
    rec["s"] = s
    rec["b"] = b
    return rec


def dequant_ngram_rows(rec: np.ndarray, dim: int) -> np.ndarray:
    return dequant_mlx4(rec["w"].reshape(len(rec), dim // 8), rec["s"].reshape(len(rec), -1), rec["b"].reshape(len(rec), -1))


# ----------------------------------------------------------------------------
# Tensor plan: source checkpoint name -> how it is stored for the engine
# ----------------------------------------------------------------------------
#
# Each entry: (out_name, fmt, transform) where transform is one of
#   None            store as is
#   "plus1"         RMSNorm weight stored as (1 + w)  (Qwen (1+w) norms)
#   "div_hc"        divide by hc_count (folds the 1/hc inside silu()/sigmoid())
#   "conv2d"        [C,1,K] -> [C,K]
# Hyper-connection down + inject are concatenated into one matrix (down rows
# first, then the hc_count inject rows) so the engine runs one matvec.

def layer_plan(i: int, layer_type: str, has_ple: bool):
    p = f"model.layers.{i}."
    plan = []  # (src_suffix, out_name, fmt, transform)
    if layer_type == "linear_attention":
        for proj in ("in_proj_qkv", "in_proj_z", "in_proj_b", "in_proj_a", "out_proj"):
            plan.append((f"linear_attn.{proj}.weight", p + f"linear_attn.{proj}", "MLX4", None))
        plan.append(("linear_attn.conv1d.weight", p + "linear_attn.conv1d.weight", "BF16", "conv2d"))
        plan.append(("linear_attn.A_log", p + "linear_attn.A_log", "F32", None))
        plan.append(("linear_attn.dt_bias", p + "linear_attn.dt_bias", "BF16", None))
        plan.append(("linear_attn.norm.weight", p + "linear_attn.norm.weight", "BF16", None))
    else:
        for proj in ("q_proj", "k_proj", "v_proj", "o_proj"):
            plan.append((f"self_attn.{proj}.weight", p + f"self_attn.{proj}", "MLX4", None))
        plan.append(("self_attn.q_norm.weight", p + "self_attn.q_norm.weight", "BF16", "plus1"))
        plan.append(("self_attn.k_norm.weight", p + "self_attn.k_norm.weight", "BF16", "plus1"))
    plan.append(("mlp.gate.weight", p + "mlp.gate", "MLX4", None))
    for proj in ("gate_proj", "up_proj", "down_proj"):
        plan.append((f"mlp.shared_expert.{proj}.weight", p + f"mlp.shared_expert.{proj}", "MLX4", None))
    plan.append(("mlp.shared_expert_gate.weight", p + "mlp.shared_expert_gate", "MLX4", None))
    for hc_src, hc_out in (("attn_hyper_connection", "attn_hc"), ("mlp_hyper_connection", "mlp_hc")):
        plan.append((f"{hc_src}.hc_norm.weight", p + f"{hc_out}.norm", "F32", "plus1"))
        plan.append(((f"{hc_src}.input_mix_weight_down.weight", f"{hc_src}.block_inject_weight.weight"),
                     p + f"{hc_out}.down_inj", "Q8_0", "div_hc"))
        plan.append((f"{hc_src}.input_mix_weight_up.weight", p + f"{hc_out}.up", "Q8_0", None))
    if has_ple:
        plan.append(("ple.key_proj.weight", p + "ple.key_proj", "Q8_0", None))
        plan.append(("ple.value_proj.weight", p + "ple.value_proj", "Q8_0", None))
        for n in ("norm_key", "norm_query", "norm_conv"):
            plan.append((f"ple.{n}.weight", p + f"ple.{n}", "F32", "plus1"))
        plan.append(("ple.conv1d.weight", p + "ple.conv1d", "F32", "conv2d"))
    return plan


# The QSA token indexer (which earlier tokens a full-attention layer looks at once a text is
# longer than its budget) sits in a file of its own, so a model converted without it only
# needs this one file added.
INDEXER_FILE = "qsa_indexer.bin"


def indexer_plan(i: int):
    p, s = f"model.layers.{i}.self_attn.indexer.", "self_attn.indexer."
    return [
        (s + "index_qk_proj.weight", p + "qk_proj", "Q8_0", None),
        (s + "q_layernorm.weight", p + "q_norm", "F32", "plus1"),
        (s + "k_layernorm.weight", p + "k_norm", "F32", "plus1"),
    ]


def write_indexer(path, meta: dict, tensors: dict, data: bytes):
    """u64 header length, JSON header (sizes + tensor offsets from the data start), spaces up to a
    multiple of 64, data."""
    h = json.dumps({"format": "qwen4-qsa-v1", **meta, "tensors": tensors}).encode()
    h += b" " * (-(8 + len(h)) % 64)
    with open(path, "wb") as f:
        f.write(len(h).to_bytes(8, "little") + h + data)


def read_indexer(path):
    """(header, data as uint8 memmap)"""
    with open(path, "rb") as f:
        n = int.from_bytes(f.read(8), "little")
        h = json.loads(f.read(n))
    return h, np.memmap(path, dtype=np.uint8, mode="r", offset=8 + n)


def global_plan():
    return [
        ("embed_tokens.weight", "model.embed_tokens", "MLX4", None),
        ("hyper_connection_mixer.hc_norm.weight", "model.hc_head.norm", "F32", "plus1"),
        ("hyper_connection_mixer.input_mix_weight_down.weight", "model.hc_head.down", "Q8_0", "div_hc"),
        ("hyper_connection_mixer.input_mix_weight_up.weight", "model.hc_head.up", "Q8_0", None),
    ]
