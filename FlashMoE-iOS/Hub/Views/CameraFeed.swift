/*
 * CameraFeed.swift — the live camera in voice mode. It shows a preview and, when
 * you finish a sentence, hands the latest frame to the chat as a photo, so you can
 * point the phone at something and ask about it.
 */

import AVFoundation
import CoreImage
import SwiftUI
import UIKit

final class CameraFeed: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let configQueue = DispatchQueue(label: "camera.config")
    private let frameQueue = DispatchQueue(label: "camera.frames")
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private let context = CIContext()
    private(set) var position: AVCaptureDevice.Position = .back

    static func authorize() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    func start(_ position: AVCaptureDevice.Position = .back) {
        self.position = position
        configQueue.async { [self] in
            session.beginConfiguration()
            session.automaticallyConfiguresApplicationAudioSession = false   // voice mode owns the audio
            if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
            for input in session.inputs { session.removeInput(input) }
            if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
               let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                session.addInput(input)
            }
            if session.outputs.isEmpty {
                let out = AVCaptureVideoDataOutput()
                out.alwaysDiscardsLateVideoFrames = true
                out.setSampleBufferDelegate(self, queue: frameQueue)
                if session.canAddOutput(out) { session.addOutput(out) }
            }
            if let c = session.outputs.first?.connection(with: .video) {
                if c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }   // portrait frames
                if c.isVideoMirroringSupported {
                    c.automaticallyAdjustsVideoMirroring = false
                    c.isVideoMirrored = position == .front
                }
            }
            session.commitConfiguration()
            if !session.isRunning { session.startRunning() }
        }
    }

    func flip() { start(position == .back ? .front : .back) }

    func stop() {
        configQueue.async { [self] in if session.isRunning { session.stopRunning() } }
        lock.lock(); latest = nil; lock.unlock()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock(); latest = pb; lock.unlock()
    }

    /// The latest frame as a JPEG, at most `maxSide` pixels on its long side.
    func snapshot(maxSide: CGFloat = 1280) -> Data? {
        lock.lock(); let pb = latest; lock.unlock()
        guard let pb else { return nil }
        var image = CIImage(cvPixelBuffer: pb)
        let scale = min(1, maxSide / max(image.extent.width, image.extent.height))
        if scale < 1 { image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) }
        guard let cg = context.createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.75)
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    /// The one that runs: the picture is turned with the phone, to stand upright on any screen.
    var lens: AVCaptureDevice?

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        private var lens: AVCaptureDevice?
        private var level: AVCaptureDevice.RotationCoordinator?
        private var watch: NSKeyValueObservation?

        func turn(with new: AVCaptureDevice?) {
            guard lens !== new else { return }
            lens = new
            watch = nil
            level = lens.map { AVCaptureDevice.RotationCoordinator(device: $0, previewLayer: preview) }
            watch = level?.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] l, _ in
                let angle = l.videoRotationAngleForHorizonLevelPreview
                Task { @MainActor [weak self] in self?.turn(to: angle) }
            }
        }

        private func turn(to angle: CGFloat) {
            guard let c = preview.connection, c.isVideoRotationAngleSupported(angle) else { return }
            c.videoRotationAngle = angle
        }
    }

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.preview.session = session
        v.preview.videoGravity = .resizeAspectFill
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) { uiView.turn(with: lens) }
}
