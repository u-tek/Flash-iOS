"""Reference numbers for the phone's music engine (ACE Music V1 Flash), from mlx-audio's own code.

    pip install "mlx-cpu==0.33.0" "mlx==0.33.0" numpy transformers pyyaml
    pip install --no-deps "mlx-audio==0.6.13"
    python reference_music.py <tokenizer folder> <out folder>

Builds a tiny random model with the real one's layout (a looped Qwen3.5 language model, the
sound model with its two text towers and refiner, the audio decoder) in the files the phone
reads, runs it on the CPU in float32 and writes inputs, intermediates and outputs. mlx-audio's
Metal kernels are swapped for the same sums in plain MLX, as there's no GPU here.
"""
import json
import math
import shutil
import sys
from pathlib import Path

import mlx.core as mx
import mlx.nn as nn
import numpy as np

from mlx_audio.lm.models import gated_delta
from mlx_audio.music.models.ace_music import audio_decoder, dit, language, prompting
from mlx_audio.music.models.ace_music.conditions import Condition, format_condition
from mlx_audio.music.models.ace_music.sampling import make_logits_processor, truncate_probs
from mlx_audio.music.models.ace_music.timeline import Timeline

TOK, OUT = Path(sys.argv[1]), Path(sys.argv[2])
rng = np.random.default_rng(3)


class Float32MX:
    """mlx.core with bfloat16 read as float32: the released code casts weights by name."""

    bfloat16 = mx.float32

    def __getattr__(self, name):
        return getattr(mx, name)


def normal(*shape, scale=1.0):
    return rng.standard_normal(shape).astype(np.float32) * scale


def layer(hidden, mlp, kind, heads=2, kv=1, head=32, hk=2, dk=32, dv=32):
    """One Qwen3.5 layer in the checkpoint's own layout: norms as offsets from 1, conv [C, 1, K]."""
    s = 1 / math.sqrt(hidden)
    out = {
        "input_layernorm.weight": normal(hidden, scale=0.1),
        "post_attention_layernorm.weight": normal(hidden, scale=0.1),
        "mlp.gate_proj.weight": normal(mlp, hidden, scale=s),
        "mlp.up_proj.weight": normal(mlp, hidden, scale=s),
        "mlp.down_proj.weight": normal(hidden, mlp, scale=s),
    }
    if kind == "full":
        out |= {
            "self_attn.q_proj.weight": normal(heads * head * 2, hidden, scale=s),
            "self_attn.k_proj.weight": normal(kv * head, hidden, scale=s),
            "self_attn.v_proj.weight": normal(kv * head, hidden, scale=s),
            "self_attn.o_proj.weight": normal(hidden, heads * head, scale=s),
            "self_attn.q_norm.weight": normal(head, scale=0.1),
            "self_attn.k_norm.weight": normal(head, scale=0.1),
        }
    else:
        dims = 2 * hk * dk + hk * dv
        out |= {
            "linear_attn.in_proj_qkv.weight": normal(dims, hidden, scale=s),
            "linear_attn.in_proj_z.weight": normal(hk * dv, hidden, scale=s),
            "linear_attn.in_proj_a.weight": normal(hk, hidden, scale=s),
            "linear_attn.in_proj_b.weight": normal(hk, hidden, scale=s),
            "linear_attn.out_proj.weight": normal(hidden, hk * dv, scale=s),
            "linear_attn.conv1d.weight": normal(dims, 1, 4, scale=0.5),
            "linear_attn.A_log": np.log(rng.uniform(1, 16, hk)).astype(np.float32),
            "linear_attn.dt_bias": normal(hk, scale=1.0) - 4,
            "linear_attn.norm.weight": 1 + normal(dv, scale=0.1),
        }
    return out


def tower(prefix, count, hidden, mlp):
    out = {}
    for i in range(count):
        for k, v in layer(hidden, mlp, "full" if i % 4 == 3 else "linear").items():
            out[f"{prefix}layers.{i}.{k}"] = v
    return out


def config(count, hidden, mlp, vocab):
    return {
        "model_type": "qwen3_5_text", "hidden_size": hidden, "intermediate_size": mlp,
        "num_hidden_layers": count, "num_attention_heads": 2, "num_key_value_heads": 1, "head_dim": 32,
        "vocab_size": vocab, "rms_norm_eps": 1e-6, "tie_word_embeddings": True,
        "linear_num_value_heads": 2, "linear_num_key_heads": 2, "linear_key_head_dim": 32,
        "linear_value_head_dim": 32, "linear_conv_kernel_dim": 4, "full_attention_interval": 4,
        "partial_rotary_factor": 0.25,
        "rope_parameters": {"rope_type": "default", "rope_theta": 10000000.0, "partial_rotary_factor": 0.25},
    }


# MARK: plain versions of the Metal kernels

def refiner_constants(weights, cfg, *, bidirectional):
    """dit._refiner_constants without its check for the released sizes."""
    result = {}
    for key in [k for k in weights if k.endswith("refiner_key")]:
        i = int(key.split(".")[1])
        k, v, s = (weights.pop(f"layers.{i}.refiner_{n}") for n in ("key", "value", "scale"))
        heads = cfg["num_attention_heads"] if i % 4 == 3 else cfg["linear_num_key_heads"]
        result[i] = tuple(x.reshape(16, heads, -1).transpose(1, 0, 2) for x in (k, v)) + (s,)
    return result


class PlainKernels(audio_decoder.AceMusicFlashAudioDecoder):
    def _snake(self, x, name):
        a, b = self.weights[f"{name}.alpha"], self.weights[f"{name}.inverse_beta"]
        if x.ndim == 4:
            a, b = a[:, None], b[:, None]
        return x + b * mx.square(mx.sin(x * a))


def plain_interleave(inputs, template, output_shapes, **_):
    low, high, shortcut = inputs
    b, t, f, _ = low.shape
    c = shortcut.shape[-1]
    y = mx.concatenate([low.reshape(b, t, f, -1, c), high.reshape(b, t, f, -1, c)], axis=3) + shortcut[..., None, :]
    return (y.reshape(output_shapes[0]),)


def plain_overlap_add(frames, samples):
    x, n, hop = np.asarray(frames), 4096, 480
    w = 0.5 - 0.5 * np.cos(np.arange(n) * (2 * math.pi / n))
    total = np.zeros((x.shape[0], n + hop * (x.shape[1] - 1)))
    norm = np.zeros(total.shape[1])
    for i in range(x.shape[1]):
        total[:, i * hop:i * hop + n] += x[:, i] * w
        norm[i * hop:i * hop + n] += w * w
    return mx.array((total[:, n // 2:n // 2 + samples] / norm[n // 2:n // 2 + samples]).astype(np.float32))


gated_delta.gated_delta_kernel = gated_delta.gated_delta_ops
dit._refiner_constants = refiner_constants
dit.mx = language.mx = Float32MX()
audio_decoder._snake_kernel = lambda: None
audio_decoder._interleave_kernel = lambda: plain_interleave
audio_decoder.overlap_add = plain_overlap_add


class OnCPU(Float32MX):
    """The decoder asks for its inverse transform on the GPU."""

    class fft:
        irfft = staticmethod(lambda x, n, stream=None: mx.fft.irfft(x, n=n))


audio_decoder.mx = OnCPU()

refs, meta = {}, {}


def language_model():
    """The phone downloads the MLX layout: norms with the 1 added, conv [C, K, 1], 4 bits."""
    folder = OUT / "lm"
    (folder / "loop").mkdir(parents=True, exist_ok=True)
    hidden, vocab = 64, 160
    cfg = {"model_type": "qwen3_5", "text_config": config(12, hidden, 128, vocab), "tie_word_embeddings": True}
    (folder / "loop/config.json").write_text(json.dumps({"layout": [4, 4, 4], "depth": 2, "injection": "orthoinj", "ortho_eps": 1e-6}))
    mx.save_safetensors(str(folder / "loop/weights.safetensors"), {
        "projection.weight": mx.array(normal(hidden, hidden, scale=0.1)), "dt_bias": mx.array(normal(hidden) - 1), "log_a": mx.array(normal(hidden))})
    mx.save_safetensors(str(folder / "loop/initial_state.safetensors"), {"initial_state": mx.array(normal(64, hidden, scale=1 / 8))})
    args = language.ModelArgs.from_dict({**cfg, "checkpoint": str(folder), "loop_depth": None})
    model = language.Model(args)
    raw = {"model." + k: v for k, v in tower("", 12, hidden, 128).items()}
    raw["model.embed_tokens.weight"] = normal(vocab, hidden, scale=0.3)
    raw["model.norm.weight"] = normal(hidden, scale=0.1)
    weights = model.sanitize({k: mx.array(v) for k, v in raw.items()})
    model.load_weights(list(weights.items()), strict=True)
    nn.quantize(model, group_size=64, bits=4)
    from mlx.utils import tree_flatten
    mx.save_safetensors(str(folder / "model.safetensors"), dict(tree_flatten(model.parameters())))
    (folder / "config.json").write_text(json.dumps({**cfg, "quantization": {"group_size": 64, "bits": 4}}))
    model._expand()
    model.eval()
    ids = rng.integers(0, vocab, 23).tolist()
    meta["lm_ids"] = ids
    refs["lm_logits"] = model(mx.array([ids]))[0]
    allow = list(range(40, 100)) + [7, 3]
    meta["lm_allow"] = allow
    cache = model.make_cache()
    parts = [model(mx.array([ids[:9]]), cache=cache)]
    for t in ids[9:]:
        parts.append(model(mx.array([[t]]), cache=cache))
    refs["lm_logits_cached"] = mx.concatenate(parts, axis=1)[0]
    mx.eval(refs)


class Watch:
    """What the original has inside one evaluation of the sound model: before the layers, after each,
    and at the last steps. Its own code runs, not compiled so the values can be kept."""

    def __init__(self, model):
        tower, rms, linear, backbone, places = model.backbone, dit._rms, model._linear, model.backbone.forward, {}
        # each layer starts by norming what the one before it left
        starts = [x.input_layernorm.weight for x in tower.layers] + [tower.norm]
        self.name = None

        def seen_rms(x, weight, eps):
            for i, w in enumerate(starts):
                if w is weight:
                    places["in" if i == 0 else f"layer {i - 1}"] = x[0]
            return rms(x, weight, eps)

        def seen_backbone(*a):
            y = backbone(*a)
            places["hidden"] = y[0]
            return y

        def seen_linear(x, name):
            if name == "flow_head":
                places["out"] = x
            return linear(x, name)

        def forward(latent, static, music, text, *rest):
            places.clear()
            v = model._forward(latent, static, music, text, *rest)
            places["velocity"] = v
            # all of the first evaluation, then only what goes in and comes out; no rows past the song
            for place, x in places.items():
                if self.evaluation == 0 or place in ("in", "velocity"):
                    rows = self.frames + (0 if place in ("out", "velocity") else text.shape[0] + 1)
                    refs[f"{self.name}, {self.evaluation}, {place}"] = x[:rows]
            self.evaluation += 1
            return v

        dit._rms, tower.forward, model._linear, model.forward = seen_rms, seen_backbone, seen_linear, forward

    def window(self, name, frames):
        self.name, self.frames, self.evaluation = name, frames, 0


def sound_model():
    folder = OUT / "dit"
    (folder / "tokenizer").mkdir(parents=True, exist_ok=True)
    for f in ("tokenizer.json", "tokenizer_config.json"):
        shutil.copy(TOK / f, folder / "tokenizer" / f)
    text, hidden, layers = 64, 64, 12
    vocab = 248320
    w = {f"model.transformer.{k}": v for k, v in tower("", layers, hidden, 128).items()}
    for i in range(6, layers):
        w[f"model.transformer.layers.{i}.refiner_key"] = normal(16, 64)
        w[f"model.transformer.layers.{i}.refiner_value"] = normal(16, 64)
        w[f"model.transformer.layers.{i}.refiner_scale"] = np.float32(0.3 + 0.1 * i)
    for name in ("prompt_encoder", "lyrics_encoder"):
        w |= {f"{name}.transformer.{k}": v for k, v in tower("", 4, text, 128).items()}
        w[f"{name}.embed_tokens.weight"] = normal(vocab, text, scale=0.3)
        w[f"{name}.norm.weight"] = normal(text, scale=0.1)
    s = 1 / math.sqrt(hidden)
    for name, a, b in (("target_proj", hidden, 128), ("src_proj", hidden, 128), ("prompt_proj", hidden, text), ("lyric_proj", hidden, text),
                       ("t_embed.mlp.0", hidden, 256), ("t_embed.mlp.2", hidden, hidden), ("flow_head", 128, hidden)):
        w[f"model.{name}.weight"], w[f"model.{name}.bias"] = normal(a, b, scale=s), normal(a, scale=0.1)
    w["model.proj_in.weight"], w["model.proj_in.bias"] = normal(hidden, 4 * hidden, 1, scale=s / 2), normal(hidden, scale=0.1)
    w["model.proj_out.weight"], w["model.proj_out.bias"] = normal(hidden, hidden, 1, scale=s), normal(hidden, scale=0.1)
    w["model.final_norm.weight"] = normal(hidden, scale=0.1)
    w["model.embeddings.mask_embed.weight"] = normal(2, hidden)
    w["model.embeddings.time_embed.weight"] = normal(4096, hidden)
    w["model.embeddings.ace_music_token_embed.weight"] = normal(32768, 16)
    w["model.embeddings.ace_music_token_proj.weight"] = normal(hidden, 16, scale=0.25)
    w["model.vocal_ref_encoder.null_token"] = normal(1, 1, hidden)
    w["prompt_null_emb"], w["lyrics_null_emb"] = normal(1, text), normal(1, text)
    w["silence_latents"] = normal(1, 1000, 128)
    mx.save_safetensors(str(folder / "weights.safetensors"), {k: mx.array(v) for k, v in w.items()})
    cfg = {"patch_size": 1, "tower": config(layers, hidden, 128, 0), "text_tower": config(4, text, 128, vocab),
           "sampler": {"num_steps": 50, "cfg_scale": 1.0, "guidance_mode": "apg", "shift": 1.0, "apg_momentum": -0.75, "apg_eta": 0.0,
                       "apg_norm_threshold": 2.5, "cfg_interval_start": 0.0, "cfg_interval_end": 1.0}}
    (folder / "config.json").write_text(json.dumps(cfg))
    model = dit.AceMusicFlashDiT(folder, text_bits=16)

    request = {"caption": "Warm acoustic guitar, brushed drums and a gentle piano", "lyrics": "[verse]\nRegen auf dem Dach\nund du bist wach",
               "duration_seconds": 32.5, "bpm": 92, "timesignature": "4", "keyscale": "G major", "vocal_language": "de"}
    meta["condition"] = request
    meta["caption_text"], meta["lyric_text"] = format_condition(Condition(**request))
    meta["caption_ids"] = model.tokenizer(meta["caption_text"])["input_ids"]
    meta["lyric_ids"] = model.tokenizer(meta["lyric_text"])["input_ids"]
    (prompt, lyric), _ = model.conditions(request)
    refs["prompt_states"], refs["lyric_states"] = prompt, lyric

    steps, total, seed = 3, 812, 11
    codes = rng.integers(0, 32768, total).tolist()
    meta.update(steps=steps, codes=codes, seed=seed)
    timeline, sound = Timeline(), []
    decoder, watch = audio(), Watch(model)
    number = 0
    while (window := timeline.next_window(total, True)) is not None:
        noise = mx.random.normal((768, 128), key=mx.random.key(seed + window.start))
        refs[f"noise_{number}"] = noise
        watch.window(f"window {number}", window.end - window.start)
        latent, _ = model.generate(codes[window.start:window.end], request, mx.array(timeline.reference(window)), seed=seed + window.start,
                                   redo=window.redo, steps=steps, scale=1.0, noise=noise)
        pcm = decoder.decode(latent)
        refs[f"latent_{number}"] = latent
        _, out = timeline.accept(window, np.asarray(latent), np.asarray(pcm))
        sound.append(out)
        number += 1
    sound.append(timeline.finish()[1])
    meta["windows"] = number
    refs["song"] = mx.array(np.concatenate(sound))
    mx.eval(refs)

    # the phone packs all three parts to 8 bits. The original does so with the readers and can with the rest
    whole = dit.Tower
    dit.Tower = lambda *a, bits=8, **k: whole(*a, bits=bits, **k)
    packed = dit.AceMusicFlashDiT(folder, text_bits=8)
    (refs["prompt_states_8bit"], refs["lyric_states_8bit"]), _ = packed.conditions(request)
    refs["latent_8bit"], _ = packed.generate(codes[:768], request, mx.zeros((0, 128)), seed=seed, redo=0, steps=1, scale=1.0, noise=refs["noise_0"])
    mx.eval(refs)
    for a, b in (("prompt_states", "prompt_states_8bit"), ("lyric_states", "lyric_states_8bit")):
        print(f"8 bits move {a} by", float(mx.abs(refs[a] - refs[b]).max() / mx.abs(refs[a]).max()))


def audio():
    folder = OUT / "decoder"
    folder.mkdir(parents=True, exist_ok=True)
    width = 2
    w = {}

    def linear(name, a, b, scale=None):
        w[f"{name}.weight"], w[f"{name}.bias"] = normal(a, b, scale=scale or 1 / math.sqrt(b)), normal(a, scale=0.05)

    def snake(name, n):
        w[f"{name}.alpha"] = 1 + normal(n, scale=0.2)
        w[f"{name}.inverse_beta"] = 1 / w[f"{name}.alpha"]

    inner = 64 * width
    snake("bottleneck_block.act", 128)
    snake("bottleneck_block.act2", inner)
    linear("bottleneck_block.conv1", inner, 128)
    linear("bottleneck_block.conv2", inner, inner)
    linear("bottleneck_block.shortcut", inner, 128)
    bins = 8

    def block(name, a, b, kt, kf):
        nonlocal bins
        snake(f"{name}.act", bins)
        w[f"{name}.conv1.weight"], w[f"{name}.conv1.bias"] = normal(b, 3, 3, a, scale=1 / math.sqrt(9 * a)), normal(b, scale=0.05)
        w[f"{name}.transposed_conv.weight"], w[f"{name}.transposed_conv.bias"] = normal(b, kt, kf, b, scale=1 / math.sqrt(4 * b)), normal(b, scale=0.05)
        linear(f"{name}.projection", b, a)

    c = 8 * width
    block("pre_split_block", c, 2 * c, 3, 3)
    sizes = [c, c, c // 2, c // 2, c // 2, c // 4, c // 4, c // 8]
    for i, (kt, kf) in enumerate(((4, 4), (4, 4), (3, 4), (3, 4), (3, 8), (3, 4), (3, 4))):
        block(f"decoder_stream.{i}", sizes[i], sizes[i + 1], kt, kf)
        bins *= audio_decoder.STRIDES[i][1]
    w["output_conv.weight"], w["output_conv.bias"] = normal(2, 7, 7, sizes[-1], scale=0.1), normal(2, scale=0.05)
    mx.save_safetensors(str(folder / "weights.safetensors"), {k: mx.array(v) for k, v in w.items()})
    (folder / "config.json").write_text(json.dumps({"width": width, "latent_channels": 128, "fft_size": 4096, "hop_size": 480,
                                                    "samples_per_latent": 1920, "chunk_frames": 128, "chunk_overlap": 32}))
    return PlainKernels(folder, dtype=mx.float32)


def dice():
    """The probabilities left after the penalty, top-k and top-p."""
    scores, played = normal(200, scale=2), [5, 9, 5, 5, 60, 7]
    x = make_logits_processor(0, 1.2, 50)(mx.array(played), mx.array(scores)[None])
    refs["dice_scores"], refs["dice_probs"] = mx.array(scores), truncate_probs(mx.softmax(x, axis=-1), 0.95, 100)[0]
    meta["dice_played"] = played


def prompts():
    lyrics = "[Verse]\r\n  Rain on the roof  \r\n\r\n[Chorus]\nOh"
    chat = prompting.build_chat_prompt(prompting.prepare_user_prompt("  Slow indie folk ", lyrics) + "\n\n# Reference\nnone\nuse_abc: false")
    plan = "<think>\nbpm: 92\ncaption: 'A slow, warm song: it''s about\n  rain'\nduration: 180\nkeyscale: G major\nlanguage: en\ntimesignature: '4'\n</think>"
    done = prompting.replace_cot_duration(plan, 45, units_per_second=1)
    meta["chat"] = {"style": "  Slow indie folk ", "lyrics": lyrics, "text": chat}
    meta["plan"] = {"text": plan, "after": done, "fields": {k: str(v) for k, v in prompting.parse_cot_metadata(done).items()}}


# the loop's start is drawn, not stored: these numbers have to come out of the phone's MLX too
table = mx.random.normal((24576, 2048), dtype=mx.bfloat16, key=mx.random.key(42)) / math.sqrt(2048)
refs["loop_start"] = mx.concatenate([table[:3, :8], table[20000:20003, 100:108]]).astype(mx.float32)

OUT.mkdir(parents=True, exist_ok=True)
prompts()
dice()
language_model()
sound_model()
mx.save_safetensors(str(OUT / "ref.safetensors"), {k: v.astype(mx.float32) for k, v in refs.items()})
(OUT / "ref.json").write_text(json.dumps(meta))
for k, v in refs.items():
    print(k, v.shape, float(mx.abs(v).max()))
