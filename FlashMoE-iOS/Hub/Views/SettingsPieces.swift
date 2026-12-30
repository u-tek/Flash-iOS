/*
 * SettingsPieces.swift — what the pages of Settings are made of: the page itself, groups of
 * rows, and the rows: a switch, a choice slid along, one that unfolds in place, one that goes
 * somewhere. Every row knows its setting, so the search can lead to it.
 */

import SwiftUI
import HubKit

/// A page of groups. Its name is large at the top, and in the bar once that has scrolled away; on the
/// open phone it's in the bar from the start, level with the list beside it.
struct SettingsPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @State private var scrolled = false
    @Environment(\.roomForSources) private var isOpen

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                if !isOpen {
                    Text(title).font(Theme.Typography.pageTitle).foregroundStyle(Theme.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.leading, Theme.Space.s).padding(.bottom, -Theme.Space.s)
                }
                content
            }
            .padding(.horizontal, Theme.Space.xl)
            .padding(.top, Theme.Space.s).padding(.bottom, Theme.Space.xxxl * 2)
            .readableWidth()
        }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 40 } action: { _, now in
            withAnimation(Theme.Motion.quick) { scrolled = now }
        }
        .scrollDismissesKeyboard(.interactively)
        .modifier(LeadsToSetting())
        .softTop()
        .beginsBelowTop()
        .screenBackground()
        .pageName(isOpen || scrolled ? title : "")
    }
}

/// Brings the setting that was looked for into view.
struct LeadsToSetting: ViewModifier {
    private let desk = SettingsDesk.shared

    func body(content: Content) -> some View {
        ScrollViewReader { page in
            content.onChange(of: desk.target, initial: true) {
                guard let id = desk.target else { return }
                Task {
                    try? await Task.sleep(for: .milliseconds(420))   // the page is there, and what holds it is unfolded
                    withAnimation(Theme.Motion.page) { page.scrollTo(id, anchor: .center) }
                }
            }
        }
    }
}

extension View {
    /// This is where a setting is: the search scrolls here and lights it up.
    func setting(_ id: String) -> some View { modifier(IsSetting(id: id)) }
}

private struct IsSetting: ViewModifier {
    let id: String
    private let desk = SettingsDesk.shared

    func body(content: Content) -> some View {
        let found = desk.target == id
        content
            .background { Theme.Palette.selected.opacity(found ? 1 : 0).animation(.easeInOut(duration: 0.45), value: found) }
            .id(id)
    }
}

/// Rows that belong together, with a line between them.
struct RowGroup<Content: View>: View {
    var title: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if let title {
                Text(title).font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text)
                    .padding(.leading, Theme.Space.s).accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Hairline().padding(.leading, RowSpace.side) }
                        row
                    }
                }
            }
            .background(Theme.Palette.card)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
        }
    }
}

enum RowSpace {
    static let side: CGFloat = 18
    static let height: CGFloat = 54
}

/// A row's name, what it's set to, and what's at its end.
struct RowLine<End: View>: View {
    let title: String
    var value: String? = nil
    var danger = false
    @ViewBuilder var end: End

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Text(title).foregroundStyle(danger ? Theme.Palette.danger : Theme.Palette.text).lineLimit(2).layoutPriority(1)
            Spacer(minLength: Theme.Space.m)
            if let value {
                Text(value).foregroundStyle(Theme.Palette.textSecondary).monospacedDigit().lineLimit(1).truncationMode(.middle)
                    .contentTransition(.numericText())
            }
            end
        }
        .font(Theme.Typography.body)
        .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.s)
        .frame(minHeight: RowSpace.height)
        .contentShape(Rectangle())
    }
}

extension RowLine where End == EmptyView {
    init(title: String, value: String? = nil, danger: Bool = false) { self.init(title: title, value: value, danger: danger) { EmptyView() } }
}

/// The arrow at the end of a row: it goes somewhere, or it unfolds.
struct RowArrow: View {
    var down = false
    var body: some View {
        Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary)
            .rotationEffect(.degrees(down ? 90 : 0))
    }
}

/// Goes somewhere: another page, or a sheet.
struct GoRow: View {
    let title: String
    var value: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) { RowLine(title: title, value: value) { RowArrow() } }
            .buttonStyle(RowStyle())
    }
}

/// Does something.
struct ActRow: View {
    let title: String
    var symbol: String? = nil
    var danger = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            RowLine(title: title, danger: danger) {
                if let symbol { Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(danger ? Theme.Palette.danger : Theme.Palette.textSecondary) }
            }
        }
        .buttonStyle(RowStyle())
    }
}

/// A row darkens under the finger; it doesn't shrink out of its group.
struct RowStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Theme.Palette.selected.opacity(configuration.isPressed ? 1 : 0))
            .opacity(enabled ? 1 : 0.4)
            .animation(.easeOut(duration: configuration.isPressed ? 0.06 : 0.3), value: configuration.isPressed)
    }
}

/// A setting's switch.
struct SwitchRow: View {
    let id: String
    var title: String? = nil
    private var desk: SettingsDesk { .shared }

    var body: some View {
        ToggleRow(title: title ?? SettingsDesk.name(id), isOn: Binding(get: { desk.isOn(id) }, set: { desk.set(id, $0) }))
            .setting(id)
    }
}

/// Any other switch.
struct ToggleRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(title, isOn: $isOn)
            .toggleStyle(InkSwitch())
            .font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
            .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.s)
            .frame(minHeight: RowSpace.height)
    }
}

/// Unfolds where it is.
struct UnfoldRow<Inside: View>: View {
    let id: String
    var title: String? = nil
    var value: String? = nil
    @ViewBuilder let inside: Inside
    private var desk: SettingsDesk { .shared }

    var body: some View {
        let isOpen = desk.open.contains(id)
        VStack(spacing: 0) {
            Button {
                withAnimation(Theme.Motion.grow) { if isOpen { desk.open.remove(id) } else { desk.open.insert(id) } }
            } label: {
                RowLine(title: title ?? SettingsDesk.name(id), value: value) { RowArrow(down: isOpen) }
            }
            .buttonStyle(RowStyle())
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen {
                VStack(spacing: 0) { inside }
                    .padding(.bottom, Theme.Space.s)
                    .transition(.opacity.combined(with: .offset(y: -Theme.Space.m)))
            }
        }
        .clipped()
        .setting(id)
    }
}

/// A few choices next to each other: tap one, or slide along them.
struct Seg<Value: Hashable>: View {
    let all: [(value: Value, name: String)]
    let picked: Value
    let pick: (Value) -> Void
    @State private var width: CGFloat = 1
    @GestureState private var held = false

    private var at: Int { all.firstIndex { $0.value == picked } ?? 0 }

    var body: some View {
        let pad: CGFloat = 3
        let one = max(0, (width - pad * 2) / CGFloat(max(1, all.count)))
        HStack(spacing: 0) {
            ForEach(Array(all.enumerated()), id: \.offset) { i, o in
                Button { choose(i) } label: {
                    Text(o.name).font(Theme.Typography.line.weight(i == at ? .semibold : .medium))
                        .foregroundStyle(i == at ? Theme.Palette.text : Theme.Palette.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: Theme.Size.iconButton)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(i == at ? .isSelected : [])
            }
        }
        .padding(.horizontal, pad)
        .background(alignment: .leading) {
            Pill().fill(Theme.Palette.slider)
                .shadow(color: .black.opacity(0.14), radius: 3, y: 1)
                .frame(width: one).padding(.vertical, pad)
                .scaleEffect(held ? 0.94 : 1)
                .offset(x: pad + one * CGFloat(at))
        }
        .background(Theme.Palette.surfaceStrong, in: Pill())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(1, $0) }
        .simultaneousGesture(DragGesture(minimumDistance: 8).updating($held) { _, h, _ in h = true }.onChanged { g in
            choose(min(all.count - 1, max(0, Int((g.location.x - pad) / max(1, one)))))
        })
        .slidesItself()
        .animation(Theme.Motion.quick, value: at)
        .animation(Theme.Motion.quick, value: held)
    }

    private func choose(_ i: Int) {
        guard all.indices.contains(i), all[i].value != picked else { return }
        Feel.tick()
        pick(all[i].value)
    }
}

/// A choice under its name, or beside it when it's a short one.
struct SegRow<Value: Hashable>: View {
    let id: String
    var beside: CGFloat? = nil
    let all: [(value: Value, name: String)]
    let picked: Value
    let pick: (Value) -> Void

    var body: some View {
        Group {
            if let beside {
                HStack(spacing: Theme.Space.m) {
                    name
                    Spacer(minLength: Theme.Space.m)
                    Seg(all: all, picked: picked, pick: pick).frame(maxWidth: beside)
                }
                .frame(minHeight: RowSpace.height)
            } else {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    name
                    Seg(all: all, picked: picked, pick: pick)
                }
                .padding(.top, Theme.Space.l).padding(.bottom, Theme.Space.s)
            }
        }
        .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.s)
        .setting(id)
    }

    private var name: some View { Text(SettingsDesk.name(id)).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text) }
}

/// A choice from a menu.
struct PickerRow<Value: Hashable, Choices: View>: View {
    let title: String
    @Binding var selection: Value
    @ViewBuilder let choices: Choices

    var body: some View {
        HStack {
            Text(title).foregroundStyle(Theme.Palette.text)
            Spacer(minLength: Theme.Space.m)
            Picker(title, selection: $selection) { choices }
                .labelsHidden().pickerStyle(.menu).tint(Theme.Palette.textSecondary)
        }
        .font(Theme.Typography.body)
        .padding(.leading, RowSpace.side).padding(.trailing, Theme.Space.s)
        .frame(minHeight: RowSpace.height)
    }
}

/// One of a list that can be picked, with where it is.
struct PickRow: View {
    let title: String
    var detail: String? = nil
    var place: ModelPlace? = nil
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button { Feel.tick(); withAnimation(Theme.Motion.quick) { action() } } label: {
            HStack(spacing: Theme.Space.m) {
                if let place { place.mark }
                Text(title).foregroundStyle(Theme.Palette.text).fontWeight(isOn ? .semibold : .regular).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Theme.Space.m)
                if let detail { Text(detail).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).monospacedDigit().lineLimit(1) }
                Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.Palette.text)
                    .scaleEffect(isOn ? 1 : 0.4).opacity(isOn ? 1 : 0)
            }
            .font(Theme.Typography.body)
            .padding(.horizontal, Theme.Space.m)
            .frame(minHeight: 46)
            .background(isOn ? Theme.Palette.selected : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .padding(.horizontal, Theme.Space.s + 2)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A secret kept in the Keychain: typed once, never shown again.
struct SecretField: View {
    let prompt: String
    let account: String
    @State private var typed = ""
    @State private var has = false

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            SecureField(has ? "\(prompt), saved" : prompt, text: $typed)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit(save)
            if !typed.isEmpty {
                Button("Save", action: save).font(Theme.Typography.heading).buttonStyle(.press).transition(.opacity)
            } else if has {
                Button { Keychain.set(nil, for: account); has = false } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.Palette.textTertiary).frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
                }
                .buttonStyle(.press).padding(.trailing, -Theme.Space.m)
                .accessibilityLabel("Remove")
            }
        }
        .frame(minHeight: 30)
        .fieldStyle()
        .padding(.horizontal, RowSpace.side).padding(.bottom, Theme.Space.m)
        .animation(Theme.Motion.quick, value: typed.isEmpty)
        .onAppear { has = Keychain.get(account) != nil }
    }

    private func save() {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        Keychain.set(t, for: account)
        typed = ""; has = true
        Feel.done()
    }
}

/// A sheet over Settings, with its own way out.
struct SettingsSheet<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
