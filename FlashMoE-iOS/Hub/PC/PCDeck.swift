/*
 * PCDeck.swift — the lower half of the Duo standing like a small laptop, with the PC's screen on
 * the upper one (PCScreenPage): a trackpad, the two buttons, and the keys a phone's keyboard
 * doesn't have. One finger moves the arrow, a tap clicks, two fingers scroll.
 */

import HubKit
import SwiftUI
import UIKit

struct PCDeck: View {
    let desk: PCScreenDesk

    private struct Key: Identifiable {
        let name: String, label: String, keys: String
        var id: String { keys }
    }
    private static let left = [Key(name: "esc", label: "Escape", keys: "escape"), Key(name: "tab", label: "Tab", keys: "tab")]
    private static let right = [Key(name: "win", label: "Windows", keys: "win"), Key(name: "←", label: "Left", keys: "left"), Key(name: "↑", label: "Up", keys: "up"),
                                Key(name: "↓", label: "Down", keys: "down"), Key(name: "→", label: "Right", keys: "right")]
    /// What's done with ctrl held.
    private static let held = [Key(name: "Copy", label: "Copy", keys: "ctrl+c"), Key(name: "Paste", label: "Paste", keys: "ctrl+v"), Key(name: "Cut", label: "Cut", keys: "ctrl+x"),
                               Key(name: "Undo", label: "Undo", keys: "ctrl+z"), Key(name: "Select all", label: "Select all", keys: "ctrl+a"),
                               Key(name: "Save", label: "Save", keys: "ctrl+s"), Key(name: "Find", label: "Find", keys: "ctrl+f")]

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            if let last = desk.rows.last, last.kind == .said || last.kind == .failed {
                Text(verbatim: last.text).font(Theme.Typography.line).foregroundStyle(Theme.Palette.text).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            PCTrackpad(moved: { dx, dy, width, speed in desk.move(dx, dy, across: width, speed: speed) },
                       tapped: { click(.click) }, twice: { click(.double) },
                       rolled: { n in desk.hand(PCAct(.scroll, x: desk.pointer.x, y: desk.pointer.y, by: n)) })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
            HStack(spacing: Theme.Space.m) {
                Button("Click") { click(.click) }
                Button("Right click") { click(.right) }
            }
            .buttonStyle(.wideQuiet)
            HStack(spacing: Theme.Space.s + 2) {
                ForEach(Self.left) { key($0) }
                Menu {
                    ForEach(Self.held) { k in Button(k.name) { press(k) } }
                } label: { cap("ctrl") }
                .accessibilityLabel("Control")
                ForEach(Self.right) { key($0) }
            }
            .buttonStyle(.press)
        }
        .padding(.horizontal, Theme.Space.page)
        .disabled(desk.card != nil || !desk.isOpen)
    }

    private func key(_ k: Key) -> some View {
        Button { press(k) } label: { cap(k.name) }
            .accessibilityLabel(k.label)
    }

    private func cap(_ name: String) -> some View {
        Text(name).font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text).lineLimit(1)
            .frame(maxWidth: .infinity).frame(height: Theme.Size.iconButton)
            .background(Theme.Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
    }

    private func press(_ k: Key) {
        Feel.tick()
        desk.hand(PCAct(.key, keys: k.keys))
    }

    private func click(_ what: PCAct.Do) {
        Feel.tick()
        desk.hand(PCAct(what, x: desk.pointer.x, y: desk.pointer.y))
    }
}

/// The glass under the finger: it only says what the finger does.
private struct PCTrackpad: UIViewRepresentable {
    /// how far, how wide the pad is, how fast
    let moved: (Double, Double, Double, Double) -> Void
    let tapped: () -> Void
    let twice: () -> Void
    let rolled: (Int) -> Void

    func makeUIView(context: Context) -> PCTrackpadView { PCTrackpadView() }

    func updateUIView(_ v: PCTrackpadView, context: Context) {
        v.moved = moved
        v.tapped = tapped
        v.twice = twice
        v.rolled = rolled
    }
}

private final class PCTrackpadView: UIView {
    var moved: (Double, Double, Double, Double) -> Void = { _, _, _, _ in }
    var tapped: () -> Void = {}
    var twice: () -> Void = {}
    var rolled: (Int) -> Void = { _ in }
    /// A notch of the wheel for every so many points.
    private static let notch: CGFloat = 26

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        let move = UIPanGestureRecognizer(target: self, action: #selector(movedOn))
        move.maximumNumberOfTouches = 1
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(rolledOn))
        wheel.minimumNumberOfTouches = 2
        let two = UITapGestureRecognizer(target: self, action: #selector(tappedTwice))
        two.numberOfTapsRequired = 2
        let one = UITapGestureRecognizer(target: self, action: #selector(tappedOnce))
        one.require(toFail: two)
        for g in [move, wheel, two, one] { addGestureRecognizer(g) }
        isAccessibilityElement = true
        accessibilityLabel = "Trackpad"
        accessibilityTraits = .allowsDirectInteraction
    }

    required init?(coder: NSCoder) { fatalError("not in a storyboard") }

    @objc private func movedOn(_ g: UIPanGestureRecognizer) {
        guard g.state == .began || g.state == .changed else { return }
        let by = g.translation(in: self), v = g.velocity(in: self)
        g.setTranslation(.zero, in: self)
        moved(Double(by.x), Double(by.y), Double(bounds.width), Double(hypot(v.x, v.y)))
    }

    @objc private func rolledOn(_ g: UIPanGestureRecognizer) {
        guard g.state == .began || g.state == .changed else { return }
        let y = g.translation(in: self).y, n = Int(-y / Self.notch)   // the fingers go up, the page goes down
        guard n != 0 else { return }
        g.setTranslation(CGPoint(x: 0, y: y + CGFloat(n) * Self.notch), in: self)
        rolled(n)
    }

    @objc private func tappedOnce() { tapped() }
    @objc private func tappedTwice() { twice() }
}
