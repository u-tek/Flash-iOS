/*
 * Components.swift — small shared pieces of UI, styled from Theme.
 * Screens use these instead of styling things themselves, so a restyle
 * happens here.
 */

import SwiftUI
import HubKit

extension View {
    /// A rounded panel behind content (cards, notices, source tiles).
    func card(_ fill: Color = Theme.Palette.surface, radius: CGFloat = Theme.Radius.card,
              padding: CGFloat = Theme.Space.m) -> some View {
        self.padding(padding).background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// The bubble around a message you sent (style from Settings → Appearance).
    func userBubble() -> some View {
        modifier(UserBubbleStyle())
    }

    /// A text field in the composer style.
    func fieldStyle() -> some View {
        self.padding(.horizontal, Theme.Space.l).padding(.vertical, 9)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
    }
}

/// A round icon button (send, stop, mic, voice, the + menu label).
struct RoundIcon: View {
    let symbol: String
    var fill: Color = Theme.Palette.surfaceStrong
    var foreground: Color = .primary
    var bold = true

    var body: some View {
        Image(systemName: symbol)
            .font(bold ? .body.bold() : .title3.weight(.medium))
            .foregroundStyle(foreground)
            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
            .background(fill, in: Circle())
    }

    /// Filled with the prominent colour (send, stop, voice mode).
    static func prominent(_ symbol: String) -> RoundIcon {
        RoundIcon(symbol: symbol, fill: Theme.Palette.prominent, foreground: Theme.Palette.onProminent)
    }
}

/// A capsule label (model tabs, focus modes, follow-up suggestions).
struct Chip: View {
    let text: String
    var symbol: String? = nil
    var selected = false

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            if let symbol { Image(systemName: symbol) }
            Text(text).lineLimit(1)
        }
        .font(Theme.Typography.chip)
        .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.s)
        .background(selected ? Theme.Palette.selected : Theme.Palette.surface, in: Capsule())
    }
}

/// Whether a model runs on this phone, and about how fast (ModelFit).
struct FitBadge: View {
    let fit: FitEstimate

    var body: some View {
        Label(fit.label, systemImage: symbol)
            .font(Theme.Typography.tiny.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, Theme.Space.s).padding(.vertical, Theme.Space.xxs)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    private var color: Color {
        switch fit.verdict {
        case .great, .good: return Theme.Palette.fitGood
        case .slow, .tight: return Theme.Palette.fitWarn
        case .tooBig, .noDisk: return Theme.Palette.fitBad
        case .unknown: return .secondary
        }
    }

    private var symbol: String {
        switch fit.verdict {
        case .great: return "bolt.fill"
        case .good: return "checkmark.circle.fill"
        case .slow: return "tortoise.fill"
        case .tight: return "exclamationmark.circle.fill"
        case .tooBig: return "xmark.circle.fill"
        case .noDisk: return "externaldrive.badge.xmark"
        case .unknown: return "questionmark.circle"
        }
    }
}

/// A small label such as "GGUF" or "Vision".
struct TagPill: View {
    let text: String
    var symbol: String? = nil
    var body: some View {
        HStack(spacing: Theme.Space.xxs) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(Theme.Typography.tiny)
        .padding(.horizontal, Theme.Space.s).padding(.vertical, Theme.Space.xxs)
        .background(Theme.Palette.surface, in: Capsule())
        .foregroundStyle(.secondary)
    }
}

/// An error under a message.
struct ErrorNotice: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(Theme.Typography.secondary)
            .foregroundStyle(Theme.Palette.danger)
            .textSelection(.enabled)
            .card(Theme.Palette.dangerSurface, radius: Theme.Radius.control)
    }
}

/// A spinner with a line of text, for "getting ready…" states.
struct ProgressRow: View {
    let text: String
    var body: some View {
        HStack(spacing: Theme.Space.s) {
            ProgressView()
            Text(text).font(Theme.Typography.secondary).foregroundStyle(.secondary)
        }
    }
}

private struct UserBubbleStyle: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous)
        switch Appearance.shared.messageStyle {
        case .bubble:
            content.padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.m)
                .background(Theme.Palette.userBubble, in: shape)
        case .outline:
            content.padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.m)
                .overlay(shape.strokeBorder(Theme.Palette.accent.opacity(0.5), lineWidth: 1))
        case .plain:
            content.fontWeight(.semibold).padding(.vertical, Theme.Space.xs)
        }
    }
}
