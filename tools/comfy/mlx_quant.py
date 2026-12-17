"""MLX affine quantization for safetensors, in numpy (no MLX needed, runs on Linux CI).

Packs each 2-D linear weight [out, in] into the layout mlx.core.quantize uses:
  weight  uint32 [out, in·bits/32]   value k of a row at bits (k % (32/bits))·bits of word k // (32/bits)
  scales  float16 [out, in/group]
  biases  float16 [out, in/group]   w ≈ q·scale + bias, q in 0 … 2^bits − 1
and records `quantization_bits` / `quantization_group_size` in the file's metadata,
which the phone's WeightStore reads. `quantize_tensors` also returns the exact
dequantized weights, so a reference run can use what the phone will compute with.
"""
import numpy as np


def quantize(w, group=64, bits=4):
    """w: float32 [out, in] → (packed uint32, scales f16, biases f16, dequantized f32)."""
    w = np.asarray(w, dtype=np.float32)
    out, inn = w.shape
    assert inn % group == 0, f"in_features {inn} is not a multiple of {group}"
    assert 32 % bits == 0, "bits must divide 32"
    n = (1 << bits) - 1
    g = w.reshape(out, inn // group, group)
    wmin, wmax = g.min(-1), g.max(-1)
    scale = np.maximum((wmax - wmin) / n, 1e-8).astype(np.float16)
    bias = wmin.astype(np.float16)
    s32 = scale.astype(np.float32)[..., None]
    b32 = bias.astype(np.float32)[..., None]
    q = np.clip(np.round((g - b32) / s32), 0, n).astype(np.uint32)
    deq = (q.astype(np.float32) * s32 + b32).reshape(out, inn)
    per = 32 // bits
    q = q.reshape(out, inn // per, per)
    packed = np.zeros((out, inn // per), dtype=np.uint32)
    for j in range(per):
        packed |= q[..., j] << np.uint32(bits * j)
    return packed, scale, bias, deq


def quantize_tensors(tensors, should_quantize, group=64, bits=4):
    """tensors: name → float32 numpy array. Quantizes `<p>.weight` where should_quantize(name, array).
    Returns (file tensors with .weight/.scales/.biases, name → dequantized float32 weights)."""
    out, deq = {}, {}
    for name, a in tensors.items():
        if name.endswith(".weight") and a.ndim == 2 and a.shape[1] % group == 0 and should_quantize(name, a):
            packed, s, b, d = quantize(a, group, bits)
            p = name[: -len(".weight")]
            out[p + ".weight"], out[p + ".scales"], out[p + ".biases"] = packed, s, b
            deq[name] = d
        else:
            out[name] = a
            deq[name] = a
    return out, deq


def metadata(group=64, bits=4):
    return {"quantization_bits": str(bits), "quantization_group_size": str(group), "format": "mlx"}
