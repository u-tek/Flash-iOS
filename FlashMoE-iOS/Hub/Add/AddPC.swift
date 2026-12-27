/*
 * AddPC.swift — pairing with the PC app: point the camera at the code on its screen and the
 * frame closes on it, or paste its link.
 */

import SwiftUI
import Vision
import VisionKit
import HubKit

struct AddPC: View {
    let done: () -> Void
    @State private var link = PCLink.shared
    @State private var mayLook = false
    @State private var isDenied = false
    /// where the code is in the picture, once it's found
    @State private var code: CGRect?
    @State private var paired: PCLink.PC?
    @State private var wrong: String?
    @State private var isPairing = false
    /// The code that didn't work: it's tried again once it has been out of sight, or a while later.
    @State private var refused: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if let paired {
                AddCard {
                    HStack(spacing: Theme.Space.m) {
                        GlowDot(color: Theme.Palette.good)
                        Text(paired.name).font(.body.weight(.semibold)).foregroundStyle(Theme.Palette.text).lineLimit(1)
                        Spacer(minLength: Theme.Space.m)
                        if let s = paired.speed, s > 0 {
                            WhenSeen(value: s, from: 0) { v in Text("\(ModelFit.formatSpeed(v)) tok/s").rolling(v) }
                                .font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary)
                        }
                    }
                    .padding(.horizontal, RowSpace.side).frame(minHeight: RowSpace.height)
                }
                .transition(TroubleLine.comes)
                Button("Done", action: done).buttonStyle(.wideMain)
            } else {
                if mayLook { camera.transition(.opacity) }
                if let wrong { ErrorNotice(text: wrong).padding(.horizontal, Theme.Space.s).transition(TroubleLine.comes) }
                if isPairing, !mayLook { ProgressRow(text: "Pairing") }
                HStack(spacing: Theme.Space.m) {
                    Text("Paste a link").font(.body.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                    Spacer()
                    PastePill { take($0, at: nil) }
                }
                .padding(.leading, RowSpace.side).padding(.trailing, Theme.Space.s).frame(minHeight: 56)
                .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
                ShareLink(item: PCRows.download) {
                    Label("Send the PC app to your PC", systemImage: "square.and.arrow.up").font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.textSecondary)
                }
                .padding(.leading, Theme.Space.s)
                if isDenied {
                    Button("Allow the camera") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                        .font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.textSecondary).padding(.leading, Theme.Space.s)
                }
            }
        }
        .task {
            guard DataScannerViewController.isSupported else { return }
            let ok = await CameraFeed.authorize()
            withAnimation(Theme.Motion.page) { mayLook = ok; isDenied = !ok }
        }
    }

    private var camera: some View {
        CodeCamera(seen: { said, at in take(said, at: at) }, lost: { refused = nil })
            .frame(height: 270)
            .overlay {
                GeometryReader { g in
                    let r = code ?? CGRect(x: g.size.width / 2 - 85, y: g.size.height / 2 - 85, width: 170, height: 170)
                    Corners().stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                        .shadow(color: .black.opacity(0.35), radius: 5)
                        .frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                }
                .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .accessibilityLabel("Camera")
    }

    private func take(_ said: String, at place: CGRect?) {
        guard !isPairing, paired == nil, place == nil || said != refused else { return }
        guard let a = PCAddress(link: said) else {
            // the camera sees all kinds of codes; only a pasted one is worth a word
            if place == nil { withAnimation(Theme.Motion.page) { wrong = "That isn't a pairing link from the PC app." } }
            return
        }
        isPairing = true
        Feel.tick()
        withAnimation(Theme.Motion.page) { wrong = nil }
        if let place { withAnimation(.spring(response: 0.42, dampingFraction: 0.74)) { code = place.insetBy(dx: -10, dy: -10) } }
        Task {
            let closing = Task { try? await Task.sleep(for: .milliseconds(520)) }   // the frame closes on it
            await link.pair(a)
            _ = await closing.value
            isPairing = false
            if let p = link.problem {
                withAnimation(Theme.Motion.page) { wrong = p; code = nil }
                refused = said
                try? await Task.sleep(for: .seconds(6))
                if refused == said { refused = nil }
            } else if let pc = link.pc {
                Feel.done()
                withAnimation(Theme.Motion.page) { paired = pc }
            }
        }
    }
}

/// Four corners.
private struct Corners: Shape {
    func path(in r: CGRect) -> Path {
        let l = min(r.width, r.height) * 0.22, c = min(14, l / 2)
        var p = Path()
        let corners: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(r.minX, r.minY, 1, 1), (r.maxX, r.minY, -1, 1), (r.maxX, r.maxY, -1, -1), (r.minX, r.maxY, 1, -1)]
        for (x, y, dx, dy) in corners {
            p.move(to: CGPoint(x: x + dx * l, y: y))
            p.addLine(to: CGPoint(x: x + dx * c, y: y))
            p.addQuadCurve(to: CGPoint(x: x, y: y + dy * c), control: CGPoint(x: x, y: y))
            p.addLine(to: CGPoint(x: x, y: y + dy * l))
        }
        return p
    }
}

/// The camera, looking for a QR code. `seen`: what it says and where it is.
private struct CodeCamera: UIViewControllerRepresentable {
    let seen: (String, CGRect) -> Void
    /// no code in sight any more
    let lost: () -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let v = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced, recognizesMultipleItems: false,
                                          isHighFrameRateTrackingEnabled: false, isPinchToZoomEnabled: false, isGuidanceEnabled: false, isHighlightingEnabled: false)
        v.delegate = context.coordinator
        // it can only look once it's on the screen
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            if !v.isScanning { try? v.startScanning() }
        }
        return v
    }

    func updateUIViewController(_ v: DataScannerViewController, context: Context) {
        context.coordinator.seen = seen
        context.coordinator.lost = lost
    }

    static func dismantleUIViewController(_ v: DataScannerViewController, coordinator: Eye) { v.stopScanning() }
    func makeCoordinator() -> Eye { Eye(seen, lost) }

    @MainActor final class Eye: NSObject, DataScannerViewControllerDelegate {
        var seen: (String, CGRect) -> Void
        var lost: () -> Void
        init(_ seen: @escaping (String, CGRect) -> Void, _ lost: @escaping () -> Void) { self.seen = seen; self.lost = lost }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) { look(items) }
        func dataScanner(_ scanner: DataScannerViewController, didUpdate items: [RecognizedItem], allItems: [RecognizedItem]) { look(items) }

        func dataScanner(_ scanner: DataScannerViewController, didRemove items: [RecognizedItem], allItems: [RecognizedItem]) { if allItems.isEmpty { lost() } }

        private func look(_ items: [RecognizedItem]) {
            for case .barcode(let b) in items {
                guard let said = b.payloadStringValue else { continue }
                let all = [b.bounds.topLeft, b.bounds.topRight, b.bounds.bottomLeft, b.bounds.bottomRight], x = all.map(\.x), y = all.map(\.y)
                let r = CGRect(x: x.min() ?? 0, y: y.min() ?? 0, width: (x.max() ?? 0) - (x.min() ?? 0), height: (y.max() ?? 0) - (y.min() ?? 0))
                seen(said, r)
            }
        }
    }
}
