// BackgroundWork — long jobs (a ComfyUI picture, a reply from an on-phone model) keep
// going when you leave the app, as far as iOS allows.
//
// - iOS 26 "continued processing": the job shows as a progress card in the system and
//   the app keeps running until it ends. iOS lets apps use the GPU in the background only
//   on devices and builds it grants that to (`BGTaskScheduler.supportedResources`
//   contains .gpu); elsewhere GPU work would be refused, so the engines pause at their
//   next step (`pausePoint`) and carry on when you come back instead of failing.
// - The screen doesn't auto-lock while a job runs.

import UIKit
import BackgroundTasks
import ComfyEngine
import ComfyKit
import LocalEngines
import Forge

final class BackgroundWork: @unchecked Sendable {
    static let shared = BackgroundWork()

    // MARK: Pause point (engine threads)

    private let cond = NSCondition()
    private var gpuAllowed = true
    private var waiting = 0                       // engines at their pause point

    /// Called by the engines between steps; blocks while GPU work isn't allowed.
    static func pausePoint() { shared.waitForGPU() }

    private func waitForGPU() {
        cond.lock()
        if !gpuAllowed {
            waiting += 1
            cond.broadcast()
            while !gpuAllowed { cond.wait() }
            waiting -= 1
        }
        cond.unlock()
    }

    /// iOS lets GPU work finish until the app has said it's in the background: holds that back
    /// until the engine is at its pause point, or for as long as iOS puts up with.
    private func waitForPause() {
        let until = Date().addingTimeInterval(2.5)
        cond.lock()
        while waiting == 0, cond.wait(until: until) {}
        cond.unlock()
    }

    private func setGPUAllowed(_ v: Bool) {
        cond.lock()
        gpuAllowed = v
        cond.broadcast()
        cond.unlock()
    }

    // MARK: State (main thread)

    private var jobs: [String: String] = [:]      // id → title
    private var task: BGTask?
    private var gpuInBackground = false
    private var started = false

    /// Call once at launch.
    @MainActor func start() {
        guard !started else { return }
        started = true
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            guard !self.gpuInBackground else { return }
            self.setGPUAllowed(false)
            LivelyVoice.shared.leave()
            if !self.jobs.isEmpty { self.waitForPause() }
            Task { await ForgeRunner.shared.rest() }
        }
        nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.setGPUAllowed(true)
            LivelyVoice.shared.comeBack()
        }
        EngineHooks.pausePoint = { BackgroundWork.pausePoint() }
        EngineHooks.log = { DiagnosticsCenter.shared.trace("picture: \($0)") }
        ComfyHooks.node = { DiagnosticsCenter.shared.doing("picture", $0) }
        ComfyHooks.failed = { DiagnosticsCenter.shared.recordError("picture", "\($0): \($1.localizedDescription)") }
        LocalEngineHooks.pausePoint = { BackgroundWork.pausePoint() }
        LocalEngineHooks.loading = { ModelActivity.loaded($0) }
        LocalEngineHooks.log = { DiagnosticsCenter.shared.trace("engine: \($0)") }
        ForgeHooks.pausePoint = { BackgroundWork.pausePoint() }
        ForgeHooks.log = { DiagnosticsCenter.shared.log($0) }
        ForgeHooks.heldBack = { MemoryRoom.heldBack }
        EngineHooks.heldBack = { Int(MemoryRoom.heldBack) }
        #if !targetEnvironment(simulator)   // MLX doesn't run there
        DiagnosticsCenter.shared.gpuMemory = {
            if LocalEngineHooks.usesMLX { EngineHooks.inUse = true }
            return EngineHooks.gpuMemory()
        }
        #endif
    }


    /// A job started: keep the screen awake and ask iOS to let it finish in the background.
    func begin(_ id: String, title: String) { onMain { $0.beginNow(id, title: title) } }
    func progress(_ fraction: Double, subtitle: String? = nil) { onMain { $0.progressNow(fraction, subtitle: subtitle) } }
    func end(_ id: String, success: Bool = true) { onMain { $0.endNow(id, success: success) } }

    /// In order, on the main thread, from any thread.
    private func onMain(_ f: @escaping @MainActor (BackgroundWork) -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { f(self) } }
    }

    @MainActor private func beginNow(_ id: String, title: String) {
        jobs[id] = title
        UIApplication.shared.isIdleTimerDisabled = true
        if task == nil { submit(title: title) }
    }

    /// Progress of the running job, 0...1 (shown on the system's card).
    @MainActor private func progressNow(_ fraction: Double, subtitle: String?) {
        guard #available(iOS 26.0, *), let t = task as? BGContinuedProcessingTask else { return }
        t.progress.totalUnitCount = 1000
        t.progress.completedUnitCount = Int64(max(0, min(1, fraction)) * 1000)
        if let subtitle { t.updateTitle(t.title, subtitle: subtitle) }
    }

    @MainActor private func endNow(_ id: String, success: Bool) {
        jobs[id] = nil
        guard jobs.isEmpty else { return }
        UIApplication.shared.isIdleTimerDisabled = false
        if let t = task {
            task = nil
            gpuInBackground = false
            t.setTaskCompleted(success: success)
        }
    }

    @MainActor private func submit(title: String) {
        guard #available(iOS 26.0, *) else { return }
        let bundle = Bundle.main.bundleIdentifier ?? "app"
        let id = "\(bundle).work.\(UUID().uuidString)"
        let req = BGContinuedProcessingTaskRequest(identifier: id, title: title, subtitle: "Keeps going if you leave the app")
        req.strategy = .fail
        let gpu = BGTaskScheduler.supportedResources.contains(.gpu)
        if gpu { req.requiredResources = .gpu }
        var registered = false
        let failure = FMObjCTry {
            registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] t in
                guard let self else { t.setTaskCompleted(success: false); return }
                MainActor.assumeIsolated {
                    if self.jobs.isEmpty { t.setTaskCompleted(success: true); return }
                    self.task = t
                    self.gpuInBackground = gpu
                    t.expirationHandler = { [weak self] in
                        // iOS ended it: GPU work pauses until the app is back
                        self?.gpuInBackground = false
                        if UIApplication.shared.applicationState == .background { self?.setGPUAllowed(false) }
                        self?.task = nil
                    }
                }
            }
            if registered { try? BGTaskScheduler.shared.submit(req) }
        }
        if let failure { DiagnosticsCenter.shared.recordError("Background", "Keep-running request refused: \(failure)") }
    }
}
