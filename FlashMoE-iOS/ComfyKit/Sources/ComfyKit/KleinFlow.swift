// KleinFlow — the ComfyUI workflow the app runs with FLUX.2 klein: a picture from words, a
// change to a whole picture, or part of one redrawn under a mask. Shared by the app and the
// real-model test, so what's tested is what runs on the phone.

import Foundation

public enum KleinFlow {
    /// The node that saves the picture.
    public static let output = "10"

    // What klein is asked for the part that's hidden from it, which it sees blurred out.
    public static let remove = "Fill in the blurred area so that the photo looks complete: only the background that belongs there, continuing the surroundings, and nothing else."
    /// With its LoRA, and the new parts pure green: what it was trained on.
    public static let extend = "Fill the green spaces according to the image"
    public static let extender = (file: "klein-extend.safetensors", strength: 1.1)
    public static func put(_ words: String) -> String { "In the blurred area, show this: \(words). Match the light and style of the picture." }
    public static func behind(_ words: String) -> String { "Keep the subject exactly as it is. The background behind it is: \(words)." }

    /// `reference`: the picture the model looks at. `start` and `mask`: only the masked part of
    /// `start` is drawn, the rest stays. All are names in ComfyUI's input folder; the mask is a
    /// PNG that's see-through where the model may draw (`PictureEdit.maskFile`).
    public static func prompt(_ text: String, unet: String, width: Int, height: Int, seed: Int, steps: Int = 4,
                              reference: String? = nil, start: String? = nil, mask: String? = nil, lora: (file: String, strength: Double)? = nil, saveAs prefix: String = "klein") -> ComfyPrompt {
        var flow: ComfyPrompt = [
            "1": ["class_type": "UNETLoader", "inputs": ["unet_name": unet, "weight_dtype": "default"]],
            "3": ["class_type": "CLIPLoader", "inputs": ["clip_name": "qwen_3_4b_mlx_4bit.safetensors", "type": "flux2", "device": "default"]],
            "4": ["class_type": "CLIPTextEncode", "inputs": ["clip": ["3", 0], "text": text]],
            "6": ["class_type": "EmptyFlux2LatentImage", "inputs": ["width": width, "height": height, "batch_size": 1]],
            "12": ["class_type": "Flux2Scheduler", "inputs": ["steps": steps, "width": width, "height": height]],
            "13": ["class_type": "KSamplerSelect", "inputs": ["sampler_name": "euler"]],
            "14": ["class_type": "RandomNoise", "inputs": ["noise_seed": seed]],
            "15": ["class_type": "BasicGuider", "inputs": ["model": ["1", 0], "conditioning": ["4", 0]]],
            "7": ["class_type": "SamplerCustomAdvanced",
                  "inputs": ["noise": ["14", 0], "guider": ["15", 0], "sampler": ["13", 0], "sigmas": ["12", 0], "latent_image": ["6", 0]]],
            "8": ["class_type": "VAELoader", "inputs": ["vae_name": "flux2_vae.safetensors"]],
            "9": ["class_type": "VAEDecode", "inputs": ["samples": ["7", 0], "vae": ["8", 0]]],
            "10": ["class_type": "SaveImage", "inputs": ["images": ["9", 0], "filename_prefix": prefix]],
        ]
        if let reference {
            flow["11"] = ["class_type": "LoadImage", "inputs": ["image": reference]]
            flow["16"] = ["class_type": "VAEEncode", "inputs": ["pixels": ["11", 0], "vae": ["8", 0]]]
            flow["17"] = ["class_type": "ReferenceLatent", "inputs": ["conditioning": ["4", 0], "latent": ["16", 0]]]
            flow["15"] = ["class_type": "BasicGuider", "inputs": ["model": ["1", 0], "conditioning": ["17", 0]]]
        }
        if let lora, var guider = (flow["15"] as? [String: Any])?["inputs"] as? [String: Any] {
            flow["2"] = ["class_type": "LoraLoaderModelOnly", "inputs": ["model": ["1", 0], "lora_name": lora.file, "strength_model": lora.strength]]
            guider["model"] = ["2", 0]
            flow["15"] = ["class_type": "BasicGuider", "inputs": guider]
        }
        if let start, let mask {
            var kept = "16"
            if start != reference {
                flow["18"] = ["class_type": "LoadImage", "inputs": ["image": start]]
                flow["19"] = ["class_type": "VAEEncode", "inputs": ["pixels": ["18", 0], "vae": ["8", 0]]]
                kept = "19"
            }
            flow["20"] = ["class_type": "LoadImage", "inputs": ["image": mask]]
            flow["21"] = ["class_type": "SetLatentNoiseMask", "inputs": ["samples": [kept, 0], "mask": ["20", 1]]]
            flow["7"] = ["class_type": "SamplerCustomAdvanced",
                         "inputs": ["noise": ["14", 0], "guider": ["15", 0], "sampler": ["13", 0], "sigmas": ["12", 0], "latent_image": ["21", 0]]]
            flow["6"] = nil
        }
        return flow
    }
}
