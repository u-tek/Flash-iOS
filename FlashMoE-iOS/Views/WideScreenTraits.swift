// WideScreenTraits — the iPhone Duo's 7.6-inch inner screen (and any iPhone screen
// at least 600 points both ways) gets the iPad layout: tabs in a sidebar and the chat
// list beside the chat. Folded, on the 5.4-inch outer screen, it's the phone layout.

import SwiftUI
import UIKit

struct WideScreenTraits: UIViewRepresentable {
    final class Probe: UIView {
        static var demoStart: Date?

        /// The size class this app set, or nil. (Reading `traitOverrides.horizontalSizeClass`
        /// before one is set throws, which crashed the app the moment the Duo unfolded.)
        static func override(of root: UIViewController) -> UIUserInterfaceSizeClass? {
            root.traitOverrides.contains(UITraitHorizontalSizeClass.self) ? root.traitOverrides.horizontalSizeClass : nil
        }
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
                if Self.override(of: root) != (wide ? .regular : .compact) {
                    root.traitOverrides.horizontalSizeClass = wide ? .regular : .compact
                    UIDemo.note("unfold: \(wide ? "wide" : "folded") at \(Int(s.width))x\(Int(s.height))")
                }
                return
            }
            if wide {
                if Self.override(of: root) != .regular { root.traitOverrides.horizontalSizeClass = .regular }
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

/// Screenshot mode on an iPad, which stands in for the Duo's inner screen (its simulator
/// can't be unfolded from the command line): the app at the Duo's size, scaled to fit.
struct DemoScreenSize: ViewModifier {
    static let duoInner = CGSize(width: 951, height: 669)
    static let duoCover = CGSize(width: 466, height: 678)
    /// the "unfold" scene starts on the cover and opens after 4 s, while a reply is coming in
    @State private var folded = UIDemo.scene == "unfold"

    @MainActor private static func setSizeClass(_ c: UIUserInterfaceSizeClass) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        scenes.flatMap(\.windows).first { $0.rootViewController != nil }?.rootViewController?.traitOverrides.horizontalSizeClass = c
    }

    func body(content: Content) -> some View {
        if UIDemo.isOn, UIDevice.current.userInterfaceIdiom == .pad {
            let size = folded ? Self.duoCover : Self.duoInner
            GeometryReader { g in
                content
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .overlay { Rectangle().stroke(.gray.opacity(0.5)).allowsHitTesting(false) }
                    .scaleEffect(min(1, g.size.width / size.width))
                    .position(x: g.size.width / 2, y: g.size.height / 2)
            }
            .ignoresSafeArea()
            .background(Color.gray.opacity(0.3).ignoresSafeArea())
            .statusBarHidden()
            .task {
                guard folded else { return }
                Self.setSizeClass(.compact)
                try? await Task.sleep(for: .seconds(4))
                // the same way it happens on the phone: the window's trait, then the new size
                Self.setSizeClass(.regular)
                folded = false
                UIDemo.note("unfold: opened")
            }
        } else {
            content
        }
    }
}
