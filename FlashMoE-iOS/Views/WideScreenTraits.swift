// WideScreenTraits — the iPhone Duo's 7.6-inch inner screen (and any iPhone screen
// at least 600 points both ways) gets the iPad layout: tabs in a sidebar and the chat
// list beside the chat. Folded, on the 5.4-inch outer screen, it's the phone layout.

import SwiftUI
import UIKit

struct WideScreenTraits: UIViewRepresentable {
    final class Probe: UIView {
        static var demoStart: Date?
        override func layoutSubviews() {
            super.layoutSubviews()
            guard UIDevice.current.userInterfaceIdiom == .phone, let w = window, let root = w.rootViewController else { return }
            let s = w.bounds.size
            var wide = min(s.width, s.height) >= 600
            if UIDemo.scene == "unfold" {
                // screenshot mode: folded for 3 s, then the unfolded layout, with a reply in progress
                if Self.demoStart == nil {
                    Self.demoStart = Date()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.setNeedsLayout() }
                }
                wide = Date().timeIntervalSince(Self.demoStart ?? Date()) >= 3
                if root.traitOverrides.horizontalSizeClass != (wide ? .regular : .compact) {
                    root.traitOverrides.horizontalSizeClass = wide ? .regular : .compact
                    UIDemo.note("unfold: \(wide ? "wide" : "folded") at \(Int(s.width))x\(Int(s.height))")
                }
                return
            }
            if wide {
                if root.traitOverrides.horizontalSizeClass != .regular { root.traitOverrides.horizontalSizeClass = .regular }
            } else if root.traitOverrides.contains(UITraitHorizontalSizeClass.self) {
                root.traitOverrides.remove(UITraitHorizontalSizeClass.self)
            }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let v = Probe()
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ v: Probe, context: Context) { v.setNeedsLayout() }
}
