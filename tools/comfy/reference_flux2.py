"""Reference outputs from ComfyUI's own code for the phone's FLUX.2 klein engine.

Builds tiny random-weight versions of FLUX.2 klein's models with ComfyUI's classes
(same architecture code, smaller sizes):
  - text encoder: ComfyUI's Qwen3_4B with a tiny config (28 layers, so the 9/18/27
    taps are the real ones), through CLIPLoader type flux2's KleinTokenizer: chat
    template, padding to 512 tokens, the three hidden states concatenated
  - diffusion model: comfy.supported_models.Flux2 (double + single stream blocks,
    global modulation, SiLU-gated MLPs, 4-axis RoPE, reference latents by index)
The VAE is MOSS-Image's (flux2-vae), already checked by reference_moss.py.
Runs them on CPU in float32 the way the nodes do (CLIPTextEncode, ReferenceLatent,
Flux2Scheduler, SamplerCustomAdvanced, KSampler) and writes the tiny weights in
the real files' layouts (".scale" QK norms, MLX 4-bit) plus every intermediate.

usage: python reference_flux2.py <ComfyUI dir> <tokenizer dir> <out dir>
(tokenizer dir: Qwen3's tokenizer.json + tokenizer_config.json)
"""
import dataclasses
import json
import os
import shutil
import sys

COMFY, TOKDIR, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, COMFY)
sys.path.insert(1, HERE)
os.makedirs(OUT, exist_ok=True)

import numpy as np  # noqa: E402
import torch  # noqa: E402

import comfy.cli_args  # noqa: E402

comfy.cli_args.args.cpu = True
comfy.cli_args.args.force_fp32 = True

import comfy.model_management  # noqa: E402
import comfy.ops  # noqa: E402
import comfy.model_patcher  # noqa: E402
import comfy.sample  # noqa: E402
import comfy.samplers  # noqa: E402
import comfy.sd  # noqa: E402
import comfy.supported_models  # noqa: E402
import comfy.supported_models_base  # noqa: E402
import comfy.text_encoders.llama as llama  # noqa: E402
import comfy.text_encoders.flux as flux_te  # noqa: E402
import node_helpers  # noqa: E402
from comfy_extras.nodes_flux import get_schedule  # noqa: E402
from safetensors.torch import save_file  # noqa: E402
from safetensors.numpy import save_file as save_np  # noqa: E402
import mlx_quant  # noqa: E402

torch.manual_seed(1234)
refs = {}
meta = {}


def randomize(module, seed=4321):
    sd = {}
    g = torch.Generator().manual_seed(seed)
    for name, p in module.state_dict().items():
        if p.dtype not in (torch.float32, torch.float16, torch.bfloat16):
            sd[name] = p
            continue
        if name.endswith("norm.weight") or name.endswith("layernorm.weight") or name.endswith("_norm.scale"):
            t = 1 + 0.1 * torch.randn(p.shape, generator=g)
        elif name.endswith("bias") or p.ndim == 1:
            t = 0.02 * torch.randn(p.shape, generator=g)
        elif "embed_tokens" in name:
            t = 0.5 * torch.randn(p.shape, generator=g)
        else:
            fan_in = p[0].numel()
            t = torch.randn(p.shape, generator=g) / fan_in ** 0.5
        sd[name] = t.to(torch.float32).contiguous()
    return sd


# ---------------------------------------------------------------- text encoder
@dataclasses.dataclass
class TinyQwen3(llama.Qwen3_4BConfig):
    hidden_size: int = 64
    intermediate_size: int = 128
    num_hidden_layers: int = 28
    num_attention_heads: int = 2
    num_key_value_heads: int = 1


llama.Qwen3_4BConfig = TinyQwen3
probe = llama.Qwen3_4B({}, dtype=torch.float32, device="cpu", operations=comfy.ops.manual_cast)
te_sd = randomize(probe)
os.makedirs(f"{OUT}/te", exist_ok=True)
save_file(te_sd, f"{OUT}/te/model.safetensors")
cfg = dataclasses.asdict(TinyQwen3())
json.dump({"hidden_size": cfg["hidden_size"], "num_hidden_layers": cfg["num_hidden_layers"],
           "num_attention_heads": cfg["num_attention_heads"], "num_key_value_heads": cfg["num_key_value_heads"],
           "head_dim": 128, "rms_norm_eps": cfg["rms_norm_eps"], "rope_theta": cfg["rope_theta"],
           "model_type": "qwen3"}, open(f"{OUT}/te/config.json", "w"))
for f in ("tokenizer.json", "tokenizer_config.json"):
    shutil.copy(os.path.join(TOKDIR, f), f"{OUT}/te/{f}")

target = comfy.supported_models_base.ClipTarget(flux_te.KleinTokenizer, flux_te.klein_te(model_type="qwen3_4b"))
clip = comfy.sd.CLIP(target=target, state_dict=[te_sd], model_options={"dtype": torch.float32})
PROMPT = "a red fox sitting in fresh snow, golden hour photo"
NEGATIVE = "blurry"
conds = {}
for key, text in (("pos", PROMPT), ("neg", NEGATIVE)):
    tokens = clip.tokenize(text)
    ids = [t[0] for t in tokens["qwen3_4b"][0]]
    meta[f"tokens_{key}"] = [int(i) for i in ids]
    cond = clip.encode_from_tokens_scheduled(tokens)
    conds[key] = cond
    refs[f"cond_{key}"] = cond[0][0].float()
meta["prompt"] = PROMPT
meta["negative"] = NEGATIVE
context_dim = refs["cond_pos"].shape[-1]

# ------------------------------------------------------------ diffusion model
unet_config = {
    "image_model": "flux2", "in_channels": 128, "out_channels": 128, "vec_in_dim": None,
    "context_in_dim": context_dim, "hidden_size": 256, "mlp_ratio": 3.0, "num_heads": 2,
    "depth": 2, "depth_single_blocks": 2, "axes_dim": [32, 32, 32, 32], "theta": 2000,
    "patch_size": 1, "qkv_bias": False, "guidance_embed": False, "txt_ids_dims": [3],
    "global_modulation": True, "mlp_silu_act": True, "ops_bias": False,
    "default_ref_method": "index", "ref_index_scale": 10.0,
}


def make_model(sd):
    model_config = comfy.supported_models.Flux2(unet_config)
    model_config.set_inference_dtype(torch.float32, None)
    m = model_config.get_model({}, "", device="cpu")
    m.diffusion_model.load_state_dict(sd)
    return m


probe_cfg = comfy.supported_models.Flux2(unet_config)
probe_cfg.set_inference_dtype(torch.float32, None)
dit_sd = randomize(probe_cfg.get_model({}, "", device="cpu").diffusion_model, seed=999)
model = make_model(dit_sd)


def file_name(k):
    # the real checkpoint (BFL / Comfy-Org layout) names the QK RMSNorm weights ".scale"
    return k[:-len(".weight")] + ".scale" if k.endswith(("query_norm.weight", "key_norm.weight")) else k


save_file({file_name(k): v for k, v in dit_sd.items()}, f"{OUT}/dit.safetensors")
patcher = comfy.model_patcher.ModelPatcher(model, load_device=torch.device("cpu"), offload_device=torch.device("cpu"))

g = torch.Generator().manual_seed(7)
x = torch.randn(1, 128, 8, 12, generator=g)
ref_latent = torch.randn(1, 128, 6, 10, generator=g)
cond = refs["cond_pos"]
with torch.no_grad():
    refs["dit_out"] = model.diffusion_model(x, torch.tensor([0.7]), cond).float()
    refs["dit_out_ref"] = model.diffusion_model(x, torch.tensor([0.7]), cond, ref_latents=[ref_latent]).float()
refs["dit_x"] = x
refs["ref_latent"] = ref_latent
meta["dit_timestep"] = 0.7

# 4-bit DiT, as tools/comfy/convert_dit_4bit.py writes the real one (embedders,
# modulation and the final layer stay float), reference from its dequantized weights
KEEP = ("img_in.", "txt_in.", "time_in.", "guidance_in.", "double_stream_modulation_img.",
        "double_stream_modulation_txt.", "single_stream_modulation.", "final_layer.")
dq_file, dq_deq = mlx_quant.quantize_tensors({k: v.numpy() for k, v in dit_sd.items()},
                                             lambda n, a: not n.startswith(KEEP))
save_np({file_name(k): np.ascontiguousarray(v) for k, v in dq_file.items()}, f"{OUT}/dit_q4.safetensors",
        metadata=mlx_quant.metadata())
deq = dict(dit_sd)
deq.update({k: torch.from_numpy(np.ascontiguousarray(v)) for k, v in dq_deq.items()})
model_q = make_model(deq)
with torch.no_grad():
    refs["dit_out_q4"] = model_q.diffusion_model(x, torch.tensor([0.7]), cond).float()

# ------------------------------------------------------------------ sampling
ms = model.model_sampling
meta["sigmas_simple"] = [float(v) for v in comfy.samplers.calculate_sigmas(ms, "simple", 6)]
# Flux2Scheduler for EmptyFlux2LatentImage 192x128 (8x12 latent) and for 1024x1024
meta["sigmas_flux2_4"] = [float(v) for v in get_schedule(4, round(192 * 128 / 256))]
meta["sigmas_flux2_1024_4"] = [float(v) for v in get_schedule(4, round(1024 * 1024 / 256))]
meta["sigmas_flux2_768_20"] = [float(v) for v in get_schedule(20, round(768 * 768 / 256))]

latent = torch.zeros([1, 128, 8, 12])
edit_pos = node_helpers.conditioning_set_values(conds["pos"], {"reference_latents": [ref_latent]}, append=True)
edit_neg = node_helpers.conditioning_set_values(conds["neg"], {"reference_latents": [ref_latent]}, append=True)
runs = [
    # SamplerCustomAdvanced: RandomNoise, BasicGuider (cfg 1), KSamplerSelect euler, Flux2Scheduler
    dict(kind="custom", sampler="euler", cfg=1.0, steps=4, seed=42, edit=False),
    # the same with a reference picture (ReferenceLatent): image editing
    dict(kind="custom", sampler="euler", cfg=1.0, steps=4, seed=42, edit=True),
    # CFGGuider with a negative prompt
    dict(kind="custom", sampler="euler", cfg=3.0, steps=4, seed=7, edit=False),
    # plain KSampler (ModelSamplingFlux, shift 2.02, simple scheduler)
    dict(kind="ksampler", sampler="euler", cfg=1.0, steps=4, seed=5, edit=False, scheduler="simple"),
]
meta["runs"] = runs
for i, r in enumerate(runs):
    pos, neg = (edit_pos, edit_neg) if r["edit"] else (conds["pos"], conds["neg"])
    noise = comfy.sample.prepare_noise(latent, r["seed"])
    with torch.no_grad():
        if r["kind"] == "custom":
            sigmas = get_schedule(r["steps"], round(192 * 128 / 256))
            samples = comfy.sample.sample_custom(patcher, noise, r["cfg"], comfy.samplers.sampler_object(r["sampler"]),
                                                 sigmas, pos, neg, latent, seed=r["seed"], disable_pbar=True)
        else:
            samples = comfy.sample.sample(patcher, noise, r["steps"], r["cfg"], r["sampler"], r["scheduler"],
                                          pos, neg, latent, denoise=1.0, seed=r["seed"], disable_pbar=True)
    refs[f"run{i}_samples"] = samples.float()

# redrawing part of a picture: SetLatentNoiseMask's mask (pixels, 1 = redraw) over a real latent
mask = torch.zeros(1, 1, 128, 192)
mask[:, :, 40:100, 60:150] = 1.0
mask[:, :, 100:110, 60:150] = 0.5
refs["mask"] = mask[0]
latent = refs["dit_x"] * 0.8
noise = comfy.sample.prepare_noise(latent, 21)
with torch.no_grad():
    refs["masked_samples"] = comfy.sample.sample_custom(
        patcher, noise, 1.0, comfy.samplers.sampler_object("euler"), get_schedule(4, round(192 * 128 / 256)),
        conds["pos"], conds["neg"], latent, noise_mask=mask, seed=21, disable_pbar=True).float()

# ------------------------------------------------------------------------ LoRA
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lora_reference  # noqa: E402
lora_reference.write(model, patcher, lambda: model.diffusion_model(refs["dit_x"], torch.tensor([0.7]), refs["cond_pos"]), OUT, refs)

save_file({k: v.contiguous() for k, v in refs.items()}, f"{OUT}/ref.safetensors")
json.dump(meta, open(f"{OUT}/ref.json", "w"), indent=1)
print("wrote", OUT, sorted(refs))
for k, v in refs.items():
    print(f"  {k}: {tuple(v.shape)} |x|max {v.abs().max().item():.4g}")
print(json.dumps({k: meta[k] for k in ("tokens_neg", "sigmas_simple", "sigmas_flux2_4")}))
print("tokens_pos:", len(meta["tokens_pos"]), meta["tokens_pos"][:24])
