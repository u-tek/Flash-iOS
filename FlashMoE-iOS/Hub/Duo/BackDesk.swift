/*
 * BackDesk.swift — the screen on the back of the open iPhone Duo: switching it on and off, the
 * camera iOS wants for it, and the pieces its pages are made of (BackPages.swift). When it may be
 * on and what it says when it can't are BackScreen's to decide (HubKit); FoldEye.swift asks iOS.
 *
 * The camera runs only while it's switched on. Nothing in the app gets its pictures: BackCamera has
 * no output, so there's nothing that could be kept, looked at or sent.
 */

import AVFoundation
import SwiftUI
import UIKit
import HubKit

/// The camera on the back, only to be seen on the page.
final class BackCamera: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "camera.back")

    /// The one that runs now; nil: it didn't start.
    func start() async -> AVCaptureDevice? {
        await withCheckedContinuation { c in queue.async { [self] in c.resume(returning: run()) } }
    }

    func stop() { queue.async { [self] in if session.isRunning { session.stopRunning() } } }

    private func run() -> AVCaptureDevice? {
        guard let lens = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back), let input = try? AVCaptureDeviceInput(device: lens) else { return nil }
        session.beginConfiguration()
        session.automaticallyConfiguresApplicationAudioSession = false   // a song goes on
        for i in session.inputs { session.removeInput(i) }
        let fits = session.canAddInput(input)
        if fits { session.addInput(input) }
        session.commitConfiguration()
        guard fits else { return nil }
        session.startRunning()
        return session.isRunning ? lens : nil
    }
}

@MainActor @Observable
final class BackDesk {
    static let shared = BackDesk()

    private(set) var screen = BackScreen()
    private(set) var lens: AVCaptureDevice?
    @ObservationIgnored let camera = BackCamera()
    /// goes up with every switch: what was begun for an earlier one is over
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {}

    func flip(_ on: Bool) { change { $0.flip(on) } }
    func turns(_ pose: Hinge.Pose) { change { $0.turns(pose) } }
    func available(_ yes: Bool) { change { $0.available(yes) } }
    func leaves() { change { $0.leaves() } }

    /// Dictation and other work let the phone sleep again once they're done.
    func keepAwake() { if screen.isOn { UIApplication.shared.isIdleTimerDisabled = true } }

    /// Why nothing is seen on the back.
    var trouble: String? {
        switch screen.trouble {
        case nil: nil
        case .notOpen: "Open the phone all the way"
        case .taken: "iOS took the back screen away"
        case .refused: "iOS doesn’t allow it right now"
        case .blocked: "Allow the camera in Settings"
        case .camera: "The camera isn’t available"
        }
    }

    /// The camera runs as long as it's on, and not a moment longer, whatever switched it off.
    private func change(_ what: (inout BackScreen) -> Void) {
        var new = screen
        what(&new)
        guard new != screen else { return }
        let was = screen.isOn
        screen = new
        guard new.isOn != was else { return }
        if screen.isOn { begin() } else { end() }
    }

    private func begin() {
        turn += 1
        let mine = turn
        UIApplication.shared.isIdleTimerDisabled = true
        let center = NotificationCenter.default
        // another app has it, or it broke
        observers = ["AVCaptureSessionWasInterruptedNotification", "AVCaptureSessionRuntimeErrorNotification"].map { name in
            center.addObserver(forName: Notification.Name(name), object: camera.session, queue: .main) { _ in
                Task { @MainActor in BackDesk.shared.lost(mine) }
            }
        }
        clock = Task {
            let may = await CameraFeed.authorize()
            guard mine == turn else { return }
            guard may else { change { $0.fails(.blocked) }; return }
            let lens = await camera.start()
            guard mine == turn else {
                if !screen.isOn { camera.stop() }   // switched off just before it got to start
                return
            }
            guard let lens else { change { $0.fails(.camera) }; return }
            self.lens = lens
            change { $0.runs() }
            while mine == turn, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard mine == turn else { return }
                // iOS says so itself, too; this is for when it doesn't
                guard camera.session.isRunning, !camera.session.isInterrupted else { lost(mine); return }
                keepAwake()   // whatever else kept the phone awake may be done by now
                change { $0.passes() }
            }
        }
    }

    private func lost(_ which: Int) {
        guard which == turn, screen.isOn else { return }
        DiagnosticsCenter.shared.log("[back] the camera stopped")
        change { $0.fails(.camera) }
    }

    private func end() {
        turn += 1
        clock?.cancel(); clock = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        camera.stop()
        lens = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }
}

// MARK: - on this side

/// The camera's picture, which stands for the back screen being on; and what the back shows.
struct BackCameraView<Back: View>: View {
    @ViewBuilder let back: () -> Back
    @State private var desk = BackDesk.shared

    var body: some View {
        ZStack {
            Theme.Palette.card
            if desk.screen.isOn { CameraPreview(session: desk.camera.session, lens: desk.lens).transition(.opacity) }
        }
        .clipped()
        .backScreen(isOn: Binding(get: { desk.screen.isOn }, set: { if !$0 { desk.available(false) } }),
                    available: { desk.available($0) }, back)
        .animation(Theme.Motion.plain, value: desk.screen.isOn)
        .accessibilityHidden(true)
    }
}

/// Back at the left, the switch at the right: lit while the back screen is on, with a dot once
/// somebody opposite can see something. Under it, why nobody can.
struct BackBar<Lead: View>: View {
    @ViewBuilder let lead: () -> Lead
    @Environment(\.dismiss) private var dismiss
    @State private var desk = BackDesk.shared
    @State private var stage = AskStage.shared

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            GlassButton(symbol: "chevron.backward", label: "Back") { dismiss() }
            lead()
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: Theme.Space.m) {
                Button { Feel.send(); withAnimation(Theme.Motion.quick) { desk.flip(!desk.screen.isOn) } } label: {
                    HStack(spacing: Theme.Space.m) {
                        if desk.screen.isShowing { GlowDot(color: Theme.Palette.good).transition(.scale.combined(with: .opacity)) }
                        Text("Back screen")
                    }
                }
                .buttonStyle(PillButtonStyle(main: desk.screen.isOn))
                .accessibilityAddTraits(desk.screen.isOn ? .isSelected : [])
                .accessibilityValue(desk.screen.isShowing ? "Showing" : "")
                if desk.screen.trouble == .blocked {
                    Button { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } label: { note(desk.trouble ?? "") }
                        .buttonStyle(.press).transition(.opacity)
                } else if let t = desk.trouble ?? stage.toast {
                    note(t).transition(.opacity)
                }
            }
            .animation(Theme.Motion.quick, value: desk.screen)
        }
    }

    private func note(_ text: String) -> some View {
        StatusLine(text: text, color: Theme.Palette.doubt)
            .padding(.horizontal, Theme.Space.l).frame(minHeight: 38)
            .background(Color.black.opacity(0.6), in: Pill())
    }
}

extension View {
    /// Around a page that uses the back screen: it goes off when the phone is shut, or the page or the app is left.
    func usesBackScreen() -> some View { modifier(UsesBackScreen()) }
}

private struct UsesBackScreen: ViewModifier {
    @Environment(\.scenePhase) private var phase
    private let desk = BackDesk.shared

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(.dark)
            .onPose { desk.turns($0) }
            .onChange(of: phase) { _, p in if p == .background { desk.leaves() } }
            .onDisappear { desk.leaves() }
            // what's typed for somebody opposite is no question for a model
            .background { SealedMark().ignoresSafeArea() }
    }
}

// MARK: - on the other side

/// What stands on the back: white on black, clear of the camera and the clock at the right.
struct BackSheet<Content: View>: View {
    @ViewBuilder let content: () -> Content
    private static var margin: CGFloat { 28 }

    var body: some View {
        GeometryReader { g in
            let i = g.safeAreaInsets
            content()
                .padding(EdgeInsets(top: max(0, Self.margin - i.top), leading: max(0, Self.margin - i.leading),
                                    bottom: max(0, Self.margin - i.bottom), trailing: max(0, Self.margin - i.trailing)))
                .frame(width: g.size.width, height: g.size.height)
        }
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .persistentSystemOverlays(.hidden)
    }
}
