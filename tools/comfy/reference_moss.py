"""Reference outputs from ComfyUI's own code for the phone's MOSS-Image engine.

Builds tiny random-weight versions of MOSS-Image's three models with ComfyUI's
classes (same architecture code, smaller sizes):
  - text encoder: ComfyUI's Qwen3.5 (Gated DeltaNet + gated attention) with a
    tiny config, through CLIPLoader type moss_image's tokenizer and template
  - diffusion model: comfy.supported_models.MOSSImage (fused qkv, like the real file)
  - VAE: comfy's AutoencoderKL with the Flux2 batch-norm latent (128 channels)
and runs them on CPU in float32 the way the nodes do. Besides the float files it
writes the layouts the phone downloads: an mlx-community-style 4-bit text encoder
(shifted norms, [C, K, 1] conv, language_model.model.* names) and a 4-bit DiT,
with references computed from exactly their dequantized weights.

usage: python reference_moss.py <ComfyUI dir> <tokenizer dir> <out dir>
(tokenizer dir: Qwen3.5's tokenizer.json + tokenizer_config.json)
"""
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
import comfy.text_encoders.qwen35 as qwen35  # noqa: E402
import comfy.text_encoders.moss_image as moss_te  # noqa: E402
import comfy.ldm.models.autoencoder as autoencoder  # noqa: E402
from safetensors.torch import save_file  # noqa: E402
from safetensors.numpy import save_file as save_np  # noqa: E402
import mlx_quant  # noqa: E402

torch.manual_seed(1234)
refs = {}
meta = {}
ADD_NORMS = ("input_layernorm.weight", "post_attention_layernorm.weight", "q_norm.weight", "k_norm.weight")


def is_add_norm(name):
    """Qwen3.5 RMSNorms that scale by (1 + w); linear_attn.norm is a plain weight."""
    return name.endswith(ADD_NORMS) or name == "model.norm.weight"


def randomize(module, seed=4321, qwen35_norms=False):
    sd = {}
    g = torch.Generator().manual_seed(seed)
    for name, p in module.state_dict().items():
        if p.dtype not in (torch.float32, torch.float16, torch.bfloat16):
            sd[name] = p
            continue
        if qwen35_norms and is_add_norm(name):
            t = 0.1 * torch.randn(p.shape, generator=g)
        elif name.endswith("norm.weight") or name.endswith(("norm1.weight", "norm2.weight")) \
                or name.endswith("_norm_video.weight"):
            t = 1 + 0.1 * torch.randn(p.shape, generator=g)
        elif name.endswith("A_log"):
            t = torch.log(1 + 8 * torch.rand(p.shape, generator=g))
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
# tiny Qwen3.5 with the real linear-attention head layout (16 key / 32 value heads of 128),
# so the phone's fused gated-delta kernel path is the one checked
qwen35.QWEN35_MODELS["qwen35_9b"] = dict(
    hidden_size=64, intermediate_size=128, num_hidden_layers=4, num_attention_heads=2, num_key_value_heads=1,
    head_dim=64, linear_num_key_heads=16, linear_num_value_heads=32, lm_head=False,
    vision=dict(hidden_size=32, num_heads=2, intermediate_size=64, depth=1))


class Probe(qwen35.Qwen35):
    model_type = "qwen35_9b"


probe = Probe({}, dtype=torch.float32, device="cpu", operations=comfy.ops.manual_cast)
te_sd = randomize(probe, qwen35_norms=True)
cfg = qwen35._make_config("qwen35_9b")
text_config = {
    "hidden_size": cfg.hidden_size, "num_hidden_layers": cfg.num_hidden_layers,
    "num_attention_heads": cfg.num_attention_heads, "num_key_value_heads": cfg.num_key_value_heads,
    "head_dim": cfg.head_dim, "linear_key_head_dim": cfg.linear_key_head_dim,
    "linear_value_head_dim": cfg.linear_value_head_dim, "linear_num_key_heads": cfg.linear_num_key_heads,
    "linear_num_value_heads": cfg.linear_num_value_heads, "linear_conv_kernel_dim": cfg.conv_kernel_size,
    "rms_norm_eps": cfg.rms_norm_eps, "layer_types": cfg.layer_types, "model_type": "qwen3_5_text",
    "rope_parameters": {"rope_theta": cfg.rope_theta, "partial_rotary_factor": cfg.partial_rotary_factor,
                        "mrope_section": cfg.mrope_section, "mrope_interleaved": True},
}
meta["te_layer_types"] = cfg.layer_types


def hf_name(k):
    # ComfyUI's internal names → the Hugging Face / Comfy-Org file's
    if k.startswith("visual."):
        return "model." + k
    return "model.language_model." + k[len("model."):]


os.makedirs(f"{OUT}/te", exist_ok=True)
save_file({hf_name(k): v for k, v in te_sd.items()}, f"{OUT}/te/model.safetensors")
json.dump({"model_type": "qwen3_5", "text_config": text_config}, open(f"{OUT}/te/config.json", "w"))


def make_clip(sd):
    target = comfy.supported_models_base.ClipTarget(moss_te.MOSSImageTokenizer, moss_te.te())
    return comfy.sd.CLIP(target=target, state_dict=[sd], model_options={"dtype": torch.float32})


clip = make_clip(te_sd)
PROMPT = "  a lighthouse on a cliff at dusk, oil painting  "
NEGATIVE = "blurry"
conds = {}
for key, text in (("pos", PROMPT), ("neg", NEGATIVE)):
    tokens = clip.tokenize(text)
    ids = [t[0] for t in tokens["qwen35_9b"][0]]
    meta[f"tokens_{key}"] = [int(i) for i in ids]
    cond = clip.encode_from_tokens_scheduled(tokens)
    conds[key] = cond
    refs[f"cond_{key}"] = cond[0][0].float()
meta["prompt"] = PROMPT
meta["negative"] = NEGATIVE

# mlx-community layout, 4-bit: language_model.model.*, norms with the 1 added, conv [C, K, 1]
lm = {k: v for k, v in te_sd.items() if k.startswith("model.")}
te_np = {k: v.numpy() for k, v in lm.items()}
q_file, q_deq = mlx_quant.quantize_tensors(te_np, lambda n, a: True)
mlx_file = {}
for k, v in q_file.items():
    name = "language_model." + k
    if is_add_norm(k):
        v = (v.astype(np.float32) + np.float32(1.0))
    elif k.endswith("conv1d.weight"):
        v = np.ascontiguousarray(np.moveaxis(v, 1, 2))  # [C, 1, K] → [C, K, 1]
    mlx_file[name] = np.ascontiguousarray(v)
os.makedirs(f"{OUT}/te_mlx", exist_ok=True)
save_np(mlx_file, f"{OUT}/te_mlx/model.safetensors")
json.dump({"model_type": "qwen3_5", "quantization": {"group_size": 64, "bits": 4},
           "text_config": text_config}, open(f"{OUT}/te_mlx/config.json", "w"))
deq_sd = dict(te_sd)
deq_sd.update({k: torch.from_numpy(np.ascontiguousarray(v)) for k, v in q_deq.items()})
clip_q = make_clip(deq_sd)
for key, text in (("pos", PROMPT),):
    refs[f"cond_{key}_q4"] = clip_q.encode_from_tokens_scheduled(clip_q.tokenize(text))[0][0].float()

for d in ("te", "te_mlx"):
    for f in ("tokenizer.json", "tokenizer_config.json"):
        shutil.copy(os.path.join(TOKDIR, f), f"{OUT}/{d}/{f}")

# ------------------------------------------------------------ diffusion model
unet_config = {"image_model": "moss_image", "dim": 256, "ffn_dim": 512, "num_heads": 2, "num_layers": 2,
               "text_dim": cfg.hidden_size, "fused_qkv": True}


def make_model(sd):
    model_config = comfy.supported_models.MOSSImage(unet_config)
    model_config.set_inference_dtype(torch.float32, None)
    m = model_config.get_model({}, "", device="cpu")
    m.diffusion_model.load_state_dict(sd)
    return m


probe_dit = comfy.supported_models.MOSSImage(unet_config)
probe_dit.set_inference_dtype(torch.float32, None)
dit_sd = randomize(probe_dit.get_model({}, "", device="cpu").diffusion_model, seed=999)
model = make_model(dit_sd)
save_file({**dit_sd, "rope.bands": torch.arange(16, dtype=torch.float32)}, f"{OUT}/dit.safetensors")
patcher = comfy.model_patcher.ModelPatcher(model, load_device=torch.device("cpu"), offload_device=torch.device("cpu"))

g = torch.Generator().manual_seed(7)
x = torch.randn(1, 128, 8, 12, generator=g)
cond = refs["cond_pos"]
with torch.no_grad():
    refs["dit_out"] = model.diffusion_model(x, torch.tensor([0.7]), cond).float()
refs["dit_x"] = x
meta["dit_timestep"] = 0.7

# 4-bit DiT (every linear), reference from its dequantized weights
dq_file, dq_deq = mlx_quant.quantize_tensors({k: v.numpy() for k, v in dit_sd.items()}, lambda n, a: True)
save_np({k: np.ascontiguousarray(v) for k, v in dq_file.items()}, f"{OUT}/dit_q4.safetensors",
        metadata=mlx_quant.metadata())
model_q = make_model({k: torch.from_numpy(np.ascontiguousarray(v)) for k, v in dq_deq.items()})
with torch.no_grad():
    refs["dit_out_q4"] = model_q.diffusion_model(x, torch.tensor([0.7]), cond).float()

# reference pictures: their keys and values computed once at t = 0, in both layouts editing LoRAs use
ref_latents = [torch.randn(1, 128, 6, 4, generator=g), torch.randn(1, 128, 4, 6, generator=g)]
refs["dit_ref0"], refs["dit_ref1"] = ref_latents
with torch.no_grad():
    for key, method in (("picture", "index_timestep_zero_isolated"), ("text", "index_timestep_zero_text_start")):
        refs[f"dit_out_refs_{key}"] = model.diffusion_model(x, torch.tensor([0.7]), cond, ref_latents=ref_latents,
                                                            ref_latents_method=method).float()

ms = model.model_sampling
meta["sigmas_simple"] = [float(v) for v in comfy.samplers.calculate_sigmas(ms, "simple", 6)]

# EmptyFlux2LatentImage 192x128 → [1, 128, 8, 12]
latent = torch.zeros([1, 128, 8, 12])
runs = [("euler", "simple", 1.0, 4, 42), ("res_multistep", "simple", 3.0, 4, 7)]
meta["runs"] = []
for i, (sampler, scheduler, cfgv, steps, seed) in enumerate(runs):
    noise = comfy.sample.prepare_noise(latent, seed)
    with torch.no_grad():
        samples = comfy.sample.sample(patcher, noise, steps, cfgv, sampler, scheduler,
                                      conds["pos"], conds["neg"], latent, denoise=1.0, seed=seed,
                                      disable_pbar=True)
    refs[f"run{i}_samples"] = samples.float()
    meta["runs"].append({"sampler": sampler, "scheduler": scheduler, "cfg": cfgv, "steps": steps, "seed": seed})

# the makers' guidance: a layer left out of the negative pass for the first half
from comfy_extras.nodes_slg import SkipLayerGuidanceDiTSimple  # noqa: E402
skipping = SkipLayerGuidanceDiTSimple.execute(patcher, 0.0, 0.5, "", "1")[0]
with torch.no_grad():
    refs["skip_samples"] = comfy.sample.sample(skipping, comfy.sample.prepare_noise(latent, 42), 4, 3.0, "euler", "simple",
                                               conds["pos"], conds["neg"], latent, denoise=1.0, seed=42,
                                               disable_pbar=True).float()

# ------------------------------------------------------------------------ VAE
ddconfig = {"double_z": True, "z_channels": 32, "resolution": 256, "in_channels": 3, "out_ch": 3,
            "ch": 32, "ch_mult": [1, 2, 2], "num_res_blocks": 1, "attn_resolutions": [], "dropout": 0.0,
            "batch_norm_latent": True}
vae = autoencoder.AutoencoderKL(ddconfig=ddconfig, embed_dim=32).float().eval()
vae_sd = randomize(vae, seed=77)
vae_sd["bn.running_var"] = 0.5 + torch.rand(128, generator=g)
vae_sd["bn.running_mean"] = 0.1 * torch.randn(128, generator=g)
vae.load_state_dict(vae_sd, strict=False)
# the real flux2-vae.safetensors keeps the quant convs inside encoder/decoder
renamed = {}
for k, v in vae_sd.items():
    if k.startswith("quant_conv."):
        k = "encoder." + k
    elif k.startswith("post_quant_conv."):
        k = "decoder." + k
    renamed[k] = v
save_file(renamed, f"{OUT}/vae.safetensors")
with torch.no_grad():
    z = refs["run0_samples"]
    refs["vae_image"] = torch.clamp((vae.decode(z) + 1) / 2, 0, 1).movedim(1, -1).float()
    pix = torch.rand(1, 64, 96, 3, generator=g)
    refs["vae_pixels"] = pix
    refs["vae_latent"] = vae.encode(pix.movedim(-1, 1) * 2 - 1).float()

# ------------------------------------------------------------------------ LoRA
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lora_reference  # noqa: E402
lora_reference.write(model, patcher, lambda: model.diffusion_model(refs["dit_x"], torch.tensor([0.7]), refs["cond_pos"]), OUT, refs)

save_file({k: v.contiguous() for k, v in refs.items()}, f"{OUT}/ref.safetensors")
json.dump(meta, open(f"{OUT}/ref.json", "w"), indent=1)
print("wrote", OUT, sorted(refs))
for k, v in refs.items():
    print(f"  {k}: {tuple(v.shape)} |x|max {v.abs().max().item():.4g}")
print(json.dumps({k: meta[k] for k in ("tokens_pos", "tokens_neg", "sigmas_simple")}))
