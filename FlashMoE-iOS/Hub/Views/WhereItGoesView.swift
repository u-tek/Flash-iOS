/*
 * WhereItGoesView.swift — the line above Home's greeting (the model, then where your
 * question goes once there's one) and the sheet it opens.
 */

import SwiftUI
import HubKit

/// A dot, a few words and a chevron. Quiet while the box is empty; solid once it says where
/// something you've typed will go.
struct WhereItGoesLine: View {
    let text: String
    /// it leaves the phone; nil: nothing to send it to yet
    let leaves: Bool?
    let strong: Bool
    /// its own dot (a model on its way)
    var dot: Color?
    var action: (() -> Void)?

    var body: some View {
        Button { action?() } label: {
            HStack(spacing: Theme.Space.m) {
                if let dot { GlowDot(color: dot, size: 7) }
                else if let leaves { GlowDot(color: leaves ? Theme.Palette.cloudDot : Theme.Palette.phoneDot, size: 7) }
                Text(text).lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.85)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                if action != nil { Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)) }
            }
            .font(Theme.Typography.line)
            .foregroundStyle(strong ? Theme.Palette.text : Theme.Palette.textSecondary)
            .frame(minHeight: Theme.Size.iconButton)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .disabled(action == nil)
        .animation(Theme.Motion.quick, value: text)
        .accessibilityHint(action == nil ? "" : "Changes it")
    }
}

/// The choices: a dot, a name, where it goes, what it costs.
struct WhereItGoesSheet: View {
    let title: String
    let choices: [WhereItGoes.Choice]
    let selected: String?
    let onPick: (WhereItGoes.Choice) -> Void
    /// opens the full list of models
    var onMore: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 320

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                HStack {
                    Text(title).font(Theme.Typography.title).foregroundStyle(Theme.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 17)).foregroundStyle(Theme.Palette.text)
                            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Circle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Close")
                }
                .padding(.leading, Theme.Space.l)
                ForEach(choices) { row($0) }
                if let onMore {
                    Button { dismiss(); onMore() } label: {
                        HStack {
                            Text("All models")
                            Spacer()
                            Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary)
                        }
                        .font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                        .padding(.horizontal, Theme.Space.l).frame(minHeight: Theme.Size.paneRow)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                }
            }
            .padding(Theme.Space.l)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .ignoresSafeArea(.container, edges: .horizontal)   // the cover's clock column is above the sheet
        .presentationDetents([.height(height)])
        .presentationSizing(.fitted)
    }

    private func row(_ c: WhereItGoes.Choice) -> some View {
        let on = c.id == selected
        return Button { onPick(c); dismiss() } label: {
            HStack(spacing: Theme.Space.l) {
                Circle().fill(c.leaves ? Theme.Palette.cloudDot : Theme.Palette.phoneDot).frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text(c.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                    if !c.detail.isEmpty { Text(c.detail).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if let p = c.price { Text(p).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
            }
            .monospacedDigit()
            .padding(.horizontal, Theme.Space.l)
            .frame(minHeight: 64)
            .background(on ? Theme.Palette.selected : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}
