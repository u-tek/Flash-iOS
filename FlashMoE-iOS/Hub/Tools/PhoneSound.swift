/*
 * PhoneSound.swift — what everything that plays for long needs from the phone: a pause when headphones are taken out,
 * quiet at a call and on again after it, and the title with working buttons on the lock screen.
 */

import AVFoundation
import MediaPlayer

@MainActor
final class PhoneSound {
    private var observers: [NSObjectProtocol] = []
    private var targets: [(MPRemoteCommand, Any)] = []
    var isShown: Bool { !targets.isEmpty }

    func observe(_ name: Notification.Name, _ object: Any? = nil, _ heard: @escaping @Sendable (Notification) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main, using: heard))
    }

    /// As long as it plays. `pause`: headphones were taken out, and nobody else is to hear it. `hush`: a call, an alarm or
    /// another app; then `goOn`, once that's over and iOS says so. Whoever pauses or plays something else unwatches.
    func watch(pause: @escaping @MainActor () -> Void, hush: @escaping @MainActor () -> Void, goOn: (@MainActor () -> Void)? = nil) {
        unwatch()
        observe(AVAudioSession.routeChangeNotification) { n in
            guard (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor in pause() }
        }
        observe(AVAudioSession.interruptionNotification) { [weak self] n in
            guard (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in
                guard let self, !self.observers.isEmpty else { return }
                hush()
                if let goOn { self.wait(goOn) }
            }
        }
    }

    private func wait(_ goOn: @escaping @MainActor () -> Void) {
        observe(AVAudioSession.interruptionNotification) { [weak self] n in
            guard (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.ended.rawValue else { return }
            let may = AVAudioSession.InterruptionOptions(rawValue: n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0).contains(.shouldResume)
            Task { @MainActor in
                guard let self, !self.observers.isEmpty else { return }
                self.unwatch()
                if may { goOn() }
            }
        }
    }

    func unwatch() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
    }

    // MARK: the lock screen

    func show(_ title: String, by artist: String? = nil, seconds: Double, at: Double, runs: Bool, play: @escaping @MainActor () -> Void,
              pause: @escaping @MainActor () -> Void, toggle: @escaping @MainActor () -> Void, seek: (@MainActor (Double) -> Void)? = nil) {
        if targets.isEmpty {
            let c = MPRemoteCommandCenter.shared()
            add(c.playCommand) { _ in play() }
            add(c.pauseCommand) { _ in pause() }
            add(c.togglePlayPauseCommand) { _ in toggle() }
            if let seek { add(c.changePlaybackPositionCommand) { if let t = $0 { seek(t) } } }
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyPlaybackDuration: seconds,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: at,
            MPNowPlayingInfoPropertyPlaybackRate: runs ? 1.0 : 0.0,
        ]
        if let artist { info[MPMediaItemPropertyArtist] = artist }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func clear() {
        guard isShown else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        for t in targets { t.0.isEnabled = false; t.0.removeTarget(t.1) }
        targets = []
    }

    private func add(_ command: MPRemoteCommand, _ what: @escaping @MainActor (Double?) -> Void) {
        targets.append((command, command.addTarget(handler: Self.does(what))))
        command.isEnabled = true
    }

    /// Built outside the main actor: the phone may call it on a thread of its own.
    private nonisolated static func does(_ what: @escaping @MainActor (Double?) -> Void) -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { event in
            let time = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime
            DispatchQueue.main.async { MainActor.assumeIsolated { what(time) } }
            return .success
        }
    }
}
