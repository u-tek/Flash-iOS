"""LoRA references for the phone's engine, from ComfyUI's own LoRA code.

Called at the end of reference_zimage.py / reference_moss.py / reference_flux2.py with the
tiny model they built. Writes:
  lora_keymap.json   ComfyUI's LoRA key map (comfy.lora.model_lora_keys_unet) for the model's
                     linear layers: LoRA key -> [layer, offset, rows or null]
  lora.safetensors   a random LoRA that uses every key form and tensor naming the engine reads
  refs["dit_out_lora"]  the model's forward pass with that LoRA loaded by ComfyUI
                     (comfy.sd.load_lora_for_models, strength 0.8)
"""
import json

import torch

import comfy.lora
import comfy.sd
import comfy.utils

STRENGTH = 0.8
FORMS = [(".lora_up.weight", ".lora_down.weight"), ("_lora.up.weight", "_lora.down.weight"),
         (".lora_B.weight", ".lora_A.weight"), (".lora.up.weight", ".lora.down.weight"),
         (".lora_B", ".lora_A"), (".lora_linear_layer.up.weight", ".lora_linear_layer.down.weight"),
         (".lora_B.default.weight", ".lora_A.default.weight")]


def keymap(model):
    sd = model.state_dict()
    table = {}
    for k, v in comfy.lora.model_lora_keys_unet(model, {}).items():
        if isinstance(v, str):
            target, off, size = v, 0, None
        elif isinstance(v, tuple) and len(v) == 2 and v[1] is not None and v[1][0] == 0:
            target, off, size = v[0], v[1][1], v[1][2]
        else:
            continue  # weight functions (swap_scale_shift), other dims
        if not target.endswith(".weight") or target not in sd or sd[target].dim() != 2:
            continue  # not a linear layer
        table[k] = [target[len("diffusion_model."):-len(".weight")], off, size]
    return table, sd


def write(model, patcher, forward, out, refs):
    table, sd = keymap(model)
    json.dump(table, open(f"{out}/lora_keymap.json", "w"), indent=0, sort_keys=True)

    # one LoRA per (layer, rows) slot, cycling through the key spellings and tensor names
    slots = {}
    for key, (layer, off, size) in sorted(table.items()):
        slots.setdefault((layer, off, size), []).append(key)
    g = torch.Generator().manual_seed(99)
    lora = {}
    for i, ((layer, off, size), keys) in enumerate(sorted(slots.items(), key=lambda s: (s[0][0], s[0][1], s[0][2] or 0))):
        key = keys[(i * 7) % len(keys)]
        up_name, down_name = FORMS[i % len(FORMS)]
        w = sd[f"diffusion_model.{layer}.weight"]
        rows = size if size is not None else w.shape[0]
        rank = 4
        lora[key + up_name] = torch.randn(rows, rank, generator=g) * 0.05
        lora[key + down_name] = torch.randn(rank, w.shape[1], generator=g) * 0.05
        if i % 2 == 0:
            lora[key + ".alpha"] = torch.tensor(2.0)
    # a text-encoder part: the engine leaves it alone, like ComfyUI with no CLIP given
    lora["lora_te_text_model_encoder_layers_0_mlp_fc1.lora_up.weight"] = torch.randn(8, 4, generator=g)
    lora["lora_te_text_model_encoder_layers_0_mlp_fc1.lora_down.weight"] = torch.randn(4, 8, generator=g)
    from safetensors.torch import save_file
    save_file({k: v.contiguous() for k, v in lora.items()}, f"{out}/lora.safetensors")

    # ComfyUI's loader builds the patches; they are merged into the weights with its own
    # calculate_weight (what ModelPatcher does when it loads a model onto the GPU). Calling
    # patch_model() on a CPU-only patcher leaves the weights as they were.
    patched, _ = comfy.sd.load_lora_for_models(patcher, None, lora, STRENGTH, 0.0)
    assert patched.patches, "ComfyUI found nothing to patch"
    backup = {}
    with torch.no_grad():
        plain = forward().float()
        for key, plist in patched.patches.items():
            w = comfy.utils.get_attr(patched.model, key)
            backup[key] = w.detach().clone()
            w.copy_(comfy.lora.calculate_weight(plist, w.detach().float().clone(), key).to(w.dtype))
        refs["dit_out_lora"] = forward().float()
        for key, w0 in backup.items():
            comfy.utils.get_attr(patched.model, key).copy_(w0)
        again = forward().float()
    change = (refs["dit_out_lora"] - plain).abs().max().item()
    print(f"LoRA: {len(slots)} slots, {len(table)} keys, {len(patched.patches)} weights patched; "
          f"output change {change:.4g}, restored {(again - plain).abs().max().item():.3g}")
    assert change > 1e-3, "the LoRA did not change the output"
