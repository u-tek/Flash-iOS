"""Reference outputs from ComfyUI's own code for the phone's Z-Image engine.

Builds tiny random-weight versions of Z-Image's three models with ComfyUI's
classes (same architecture code, smaller sizes):
  - text encoder: ComfyUI's Qwen3_4B with a tiny config, Qwen's real tokenizer
  - diffusion model: comfy.supported_models.ZImage (NextDiT, z_image_modulation)
  - VAE: comfy's AutoencodingEngine with the LDM Encoder/Decoder (Flux layout)
and runs them on CPU in float32 the way the nodes do (CLIPTextEncode,
EmptySD3LatentImage, KSampler, VAEDecode). Writes the tiny weights in the
same file layouts as the real models, plus every intermediate the Swift test
compares against.

usage: python reference_zimage.py <ComfyUI dir> <tokenizer dir> <out dir>
(tokenizer dir: Qwen3's tokenizer.json + tokenizer_config.json, copied next
to the tiny text encoder for the Swift side)
"""
import dataclasses
import json
import os
import shutil
import sys

COMFY, TOKDIR, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
sys.path.insert(0, COMFY)
os.makedirs(OUT, exist_ok=True)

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
import comfy.text_encoders.z_image as zimage  # noqa: E402
import comfy.ldm.models.autoencoder as autoencoder  # noqa: E402
from safetensors.torch import save_file  # noqa: E402

torch.manual_seed(1234)
refs = {}
meta = {}


def randomize(module, scale_norm=0.1):
    """Random weights with sensible magnitudes (ComfyUI leaves parameters uninitialised)."""
    sd = {}
    g = torch.Generator().manual_seed(4321)
    for name, p in module.state_dict().items():
        if p.dtype not in (torch.float32, torch.float16, torch.bfloat16):
            sd[name] = p
            continue
        if name.endswith("norm.weight") or "norm1.weight" in name or "norm2.weight" in name \
                or name.endswith("layernorm.weight") or ".norm_out.weight" in name or name.endswith("cap_embedder.0.weight"):
            t = 1 + scale_norm * torch.randn(p.shape, generator=g)
        elif name.endswith("bias") or p.ndim == 1:
            t = 0.02 * torch.randn(p.shape, generator=g)
        elif "pad_token" in name:
            t = 0.5 * torch.randn(p.shape, generator=g)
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
    num_hidden_layers: int = 4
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

target = comfy.supported_models_base.ClipTarget(zimage.ZImageTokenizer, zimage.te())
clip = comfy.sd.CLIP(target=target, state_dict=[te_sd], model_options={"dtype": torch.float32})

PROMPT = "a red fox sitting in fresh snow, golden hour photo"
NEGATIVE = "blurry, low quality"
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

# ------------------------------------------------------------ diffusion model
unet_config = {
    "image_model": "lumina2", "patch_size": 2, "in_channels": 16, "dim": 256, "cap_feat_dim": 64,
    "n_layers": 2, "n_refiner_layers": 1, "qk_norm": True, "n_heads": 2, "n_kv_heads": 2,
    "axes_dims": [32, 48, 48], "axes_lens": [1536, 512, 512], "rope_theta": 256.0,
    "ffn_dim_multiplier": 8.0 / 3.0, "z_image_modulation": True, "time_scale": 1000.0,
    "pad_tokens_multiple": 32,
}
model_config = comfy.supported_models.ZImage(unet_config)
model_config.set_inference_dtype(torch.float32, None)
model = model_config.get_model({}, "", device="cpu")
dit_sd = randomize(model.diffusion_model)
model.diffusion_model.load_state_dict(dit_sd)
save_file(dit_sd, f"{OUT}/dit.safetensors")
patcher = comfy.model_patcher.ModelPatcher(model, load_device=torch.device("cpu"), offload_device=torch.device("cpu"))

# one forward pass of the raw model, non-square latent
g = torch.Generator().manual_seed(7)
x = torch.randn(1, 16, 8, 12, generator=g)
cond = refs["cond_pos"]
with torch.no_grad():
    out = model.diffusion_model(x, torch.tensor([0.7]), cond, cond.shape[1])
refs["dit_x"] = x
refs["dit_out"] = out.float()
meta["dit_timestep"] = 0.7

# sigma tables for each scheduler (shift 3, multiplier 1 — ModelSamplingAuraFlow(3))
ms = model.model_sampling
meta["sigmas"] = {}
for sched in ("simple", "normal", "sgm_uniform", "karras", "exponential", "linear_quadratic", "kl_optimal"):
    meta["sigmas"][sched] = [float(v) for v in comfy.samplers.calculate_sigmas(ms, sched, 8)]

# full KSampler runs: EmptySD3LatentImage 96x64 → latent [1, 16, 8, 12]
latent = torch.zeros([1, 16, 8, 12])
runs = [
    ("res_multistep", "simple", 1.0, 8, 42),
    ("euler", "normal", 2.5, 6, 7),
    ("euler_ancestral", "simple", 1.0, 5, 123456789012),
    ("dpmpp_2m", "sgm_uniform", 1.0, 6, 3),
    ("heun", "simple", 1.0, 3, 5),
    ("lcm", "simple", 1.0, 4, 11),
]
meta["runs"] = []
for i, (sampler, scheduler, cfgv, steps, seed) in enumerate(runs):
    noise = comfy.sample.prepare_noise(latent, seed)
    with torch.no_grad():
        samples = comfy.sample.sample(patcher, noise, steps, cfgv, sampler, scheduler,
                                      conds["pos"], conds["neg"], latent, denoise=1.0, seed=seed,
                                      disable_pbar=True)
    refs[f"run{i}_noise"] = noise
    refs[f"run{i}_samples"] = samples.float()
    meta["runs"].append({"sampler": sampler, "scheduler": scheduler, "cfg": cfgv, "steps": steps, "seed": seed})

# partial denoise (img2img-style) on a non-empty latent
start = torch.randn(1, 16, 8, 12, generator=g) * 0.5
noise = comfy.sample.prepare_noise(start, 99)
with torch.no_grad():
    samples = comfy.sample.sample(patcher, noise, 4, 1.0, "euler", "simple", conds["pos"], conds["neg"],
                                  start, denoise=0.6, seed=99, disable_pbar=True)
refs["img2img_start"] = start
refs["img2img_samples"] = samples.float()

# ------------------------------------------------------------------------ VAE
ddconfig = {"double_z": True, "z_channels": 16, "resolution": 256, "in_channels": 3, "out_ch": 3,
            "ch": 32, "ch_mult": [1, 2, 2], "num_res_blocks": 1, "attn_resolutions": [], "dropout": 0.0}
vae = autoencoder.AutoencodingEngine(
    regularizer_config={"target": "comfy.ldm.models.autoencoder.DiagonalGaussianRegularizer"},
    encoder_config={"target": "comfy.ldm.modules.diffusionmodules.model.Encoder", "params": ddconfig},
    decoder_config={"target": "comfy.ldm.modules.diffusionmodules.model.Decoder", "params": ddconfig},
).float().eval()
vae_sd = randomize(vae)
vae.load_state_dict(vae_sd, strict=False)
save_file({k: v for k, v in vae_sd.items()}, f"{OUT}/vae.safetensors")
with torch.no_grad():
    z = refs["run0_samples"]
    img = torch.clamp((vae.decode(z) + 1) / 2, 0, 1).movedim(1, -1)
    refs["vae_image"] = img.float()
    pix = torch.rand(1, 32, 48, 3, generator=g)
    enc = vae.encode(pix.movedim(-1, 1) * 2 - 1)
    refs["vae_pixels"] = pix
    refs["vae_latent"] = enc.float()

# ------------------------------------------------------------------------ LoRA
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lora_reference  # noqa: E402
lora_reference.write(model, patcher, lambda: model.diffusion_model(refs["dit_x"], torch.tensor([0.7]), refs["cond_pos"], refs["cond_pos"].shape[1]), OUT, refs)

save_file({k: v.contiguous() for k, v in refs.items()}, f"{OUT}/ref.safetensors")
json.dump(meta, open(f"{OUT}/ref.json", "w"), indent=1)
print("wrote", OUT, sorted(refs))
for k, v in refs.items():
    print(f"  {k}: {tuple(v.shape)} |x|max {v.abs().max().item():.4g}")
print(json.dumps({k: meta[k] for k in ("tokens_pos", "sigmas")})[:2000])
