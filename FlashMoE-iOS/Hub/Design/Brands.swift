/*
 * Brands.swift — how each service looks: its logo and its colours, for the accounts page and
 * wherever an account is shown. The colours are the services' own, so a profile doesn't change
 * them, and they're used nowhere else in the app.
 *
 * The logos are from Lobe Icons (MIT, Resources/LobeIcons-LICENSE.txt). They belong to the
 * services and stand here only for which one an account is with.
 */

import SwiftUI
import HubKit

struct Brand: Identifiable, Equatable {
    let id: String
    let name: String
    /// from the top left to the bottom right
    let from: UInt32
    let to: UInt32
    /// what's written over that
    var ink: UInt32 = 0xFFFFFF
    /// a logo of one colour is drawn in `ink`; the others keep theirs, on white
    var isColourful = false
    /// the logo of another one
    var logo: String? = nil

    var wash: LinearGradient { LinearGradient(colors: [Color(light: from, dark: from), Color(light: to, dark: to)], startPoint: .topLeading, endPoint: .bottomTrailing) }
    var onWash: Color { Color(light: ink, dark: ink) }

    static let all: [Brand] = [
        Brand(id: "chatgpt", name: "ChatGPT", from: 0x2B2C30, to: 0x0D0D0D, logo: "openai"),
        Brand(id: "openai", name: "OpenAI", from: 0x2B2C30, to: 0x0D0D0D),
        Brand(id: "anthropic", name: "Claude", from: 0xDE8060, to: 0xC4623F),
        Brand(id: "gemini", name: "Gemini", from: 0x3E7BE8, to: 0x7B5FC9, isColourful: true),
        Brand(id: "openrouter", name: "OpenRouter", from: 0x6D6FF4, to: 0x4A4CD6),
        Brand(id: "xai", name: "Grok", from: 0x2A2A2C, to: 0x060606),
        Brand(id: "deepseek", name: "DeepSeek", from: 0x5B78FF, to: 0x3351E0),
        Brand(id: "mistral", name: "Mistral", from: 0xF98B1C, to: 0xD9330B, isColourful: true),
        Brand(id: "kimi", name: "Kimi", from: 0x2391FF, to: 0x0F62D0),
        Brand(id: "zai", name: "Z.ai", from: 0x34363A, to: 0x141517),
        Brand(id: "groq", name: "Groq", from: 0xF2573E, to: 0xCF3719),
        Brand(id: "cerebras", name: "Cerebras", from: 0xEE6330, to: 0xC94314),
        Brand(id: "together", name: "Together", from: 0xE8480F, to: 0xC81FA2, isColourful: true),
        Brand(id: "fireworks", name: "Fireworks", from: 0x6C34E2, to: 0x4A17B8),
        Brand(id: "nvidia", name: "NVIDIA", from: 0x5F9500, to: 0x3F6B00),
        Brand(id: "huggingface", name: "Hugging Face", from: 0xFFD84A, to: 0xFFB82E, ink: 0x2A2410, isColourful: true),
        Brand(id: "lmstudio", name: "LM Studio", from: 0x6257EA, to: 0x3E33C4),
        Brand(id: "ollama", name: "Ollama", from: 0x3A3B3E, to: 0x161618),
        Brand(id: "comfyui", name: "ComfyUI", from: 0x2442E8, to: 0x111F9E, ink: 0xF0FF41),
        Brand(id: "claudecode", name: "Claude Code", from: 0xDE8060, to: 0xC4623F),
        Brand(id: "github", name: "GitHub", from: 0x33383F, to: 0x14171B),
        Brand(id: "brave", name: "Brave Search", from: 0xFB542B, to: 0xD93A14, isColourful: true),
        Brand(id: "tavily", name: "Tavily", from: 0x468BFF, to: 0x2B62CC, isColourful: true),
    ]

    private static let known = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static func of(_ id: String?) -> Brand? { id.flatMap { known[$0] } }
}

/// A service's logo in its colours, like an app's icon.
struct BrandIcon: View {
    let brand: Brand
    var size: CGFloat = 60

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
        BrandLogo(brand: brand, size: size * 0.54)
            .frame(width: size, height: size)
            .background { if brand.isColourful { shape.fill(.white) } else { shape.fill(brand.wash) } }
            .overlay { shape.strokeBorder(brand.isColourful ? Theme.Palette.hairline : .white.opacity(0.12), lineWidth: 1) }
            .accessibilityHidden(true)
    }
}

/// Only the logo.
struct BrandLogo: View {
    let brand: Brand
    let size: CGFloat

    var body: some View {
        Image("service-\(brand.logo ?? brand.id)").resizable().scaledToFit()
            .foregroundStyle(brand.onWash)
            .frame(width: size, height: size)
    }
}
