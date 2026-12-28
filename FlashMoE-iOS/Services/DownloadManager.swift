/*
 * DownloadManager.swift — Background download orchestration for HuggingFace models
 *
 * Uses URLSession background downloads that survive app termination.
 * Downloads files sequentially within a model for clean progress tracking.
 * State persisted to downloads.json for resume across app launches.
 */

import Foundation
import Network
import Observation
import HubKit

// MARK: - Download State

enum DownloadStatus: String, Codable, Sendable {
    case downloading
    case paused
    case failed
    case complete
}

struct DownloadState: Codable {
    let catalogId: String
    let repoId: String
    var completedFiles: [String]
    var completedBytes: UInt64
    var currentFile: String?
    var status: DownloadStatus
    var errorMessage: String?
}

// MARK: - DownloadManager

@Observable
final class DownloadManager: NSObject, @unchecked Sendable {
    static let shared = DownloadManager()

    // Observable state
    private(set) var activeDownload: DownloadState?
    private(set) var overallProgress: Double = 0
    private(set) var currentFileProgress: Double = 0
    private(set) var bytesDownloaded: UInt64 = 0
    private(set) var totalBytes: UInt64 = 0
    private(set) var error: String?
    private(set) var downloadSpeed: Double = 0 // bytes/sec

    // Background session callback
    var backgroundCompletionHandler: (() -> Void)?

    // Private state
    private var backgroundSession: URLSession!
    private var currentTask: URLSessionDownloadTask?
    private var currentEntry: CatalogEntry?
    /// The model being downloaded, for the Live Activity.
    var activeName: String? { currentEntry?.displayName }
    private var resumeData: Data?
    @ObservationIgnored private let speed = SpeedMeter()
    @ObservationIgnored private var lastProgressLog = Date.distantPast

    private static let sessionIdentifier = "com.flashmoe.model-download"

    // MARK: - Initialization

    override private init() {
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.allowsCellularAccess = true   // per-request flag below decides (Wi-Fi only by default)
        config.timeoutIntervalForResource = 7 * 24 * 3600
        backgroundSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)

        // Restore persisted state
        loadPersistedState()
        resumeData = try? Data(contentsOf: resumeDataURL)

        // Reconnect to any in-flight background tasks. If the app was killed while a
        // download was running and iOS dropped the task, pick it up again.
        backgroundSession.getTasksWithCompletionHandler { [weak self] _, _, downloadTasks in
            guard let self else { return }
            if let task = downloadTasks.first {
                self.currentTask = task
                DiagnosticsCenter.shared.log("download: reattached to background task \(task.taskDescription ?? "?")")
                return
            }
            DispatchQueue.main.async {
                if self.activeDownload?.status == .downloading {
                    DiagnosticsCenter.shared.log("download: no live task after relaunch — resuming")
                    self.activeDownload?.status = .paused
                    self.resumeDownload()
                }
            }
        }
    }

    // MARK: - Settings

    /// Downloads are Wi-Fi only unless the user opts in (models are 13–35 GB).
    static var allowCellular: Bool {
        UserDefaults.standard.bool(forKey: "allowCellularDownload")
    }

    private var resumeDataURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("download-resume.data")
    }

    private func storeResumeData(_ data: Data?) {
        resumeData = data
        if let data {
            try? data.write(to: resumeDataURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: resumeDataURL)
        }
    }

    private var retryCount = 0
    @ObservationIgnored private var watch: Task<Void, Never>?

    /// The download stopped because the internet went away.
    var lostConnection: Bool {
        guard activeDownload?.status == .failed, let why = activeDownload?.errorMessage else { return false }
        return Self.connectionCodes.contains { why.contains("(\(NSURLErrorDomain) \($0))") }
    }

    private static let connectionCodes: Set<Int> = [NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorNotConnectedToInternet,
                                                    NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed, NSURLErrorBackgroundSessionWasDisconnected,
                                                    NSURLErrorInternationalRoamingOff, NSURLErrorDataNotAllowed, NSURLErrorCannotFindHost]

    /// Goes on as soon as the internet is back, for ten minutes.
    private func watchForInternet(wasOut: Bool) {
        guard watch == nil else { return }
        watch = Task { @MainActor [weak self] in
            let until = Date().addingTimeInterval(600)
            var out = wasOut
            for await p in NWPathMonitor() {
                guard let self, Date() < until, self.activeDownload?.status == .failed else { break }
                if p.status != .satisfied { out = true; continue }
                guard out else { continue }
                try? await Task.sleep(for: .seconds(2))
                if self.activeDownload?.status == .failed {
                    DiagnosticsCenter.shared.log("download: the internet is back")
                    self.resumeDownload()
                }
                break
            }
            self?.watch = nil
        }
    }

    // MARK: - Public API

    // MARK: Queue — tap Download on as many models as you like; they run one after
    // another (they'd share the Wi-Fi anyway, so side by side finishes none sooner).

    private(set) var queue: [CatalogEntry] = []
    @ObservationIgnored private var queuePump: Task<Void, Never>?

    func isQueued(_ catalogId: String) -> Bool { queue.contains { $0.id == catalogId } }

    func unqueue(_ catalogId: String) {
        queue.removeAll { $0.id == catalogId }
        saveQueue()
    }

    private var queueFile: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("download-queue.json")
    }

    private func saveQueue() {
        if queue.isEmpty { try? FileManager.default.removeItem(at: queueFile); return }
        if let d = try? JSONEncoder().encode(queue) { try? d.write(to: queueFile, options: .atomic) }
    }

    /// Starts the next queued download once the current one has finished or failed.
    func pumpQueue() {
        if queue.isEmpty, let d = try? Data(contentsOf: queueFile), let q = try? JSONDecoder().decode([CatalogEntry].self, from: d) {
            queue = q
        }
        guard queuePump == nil, !queue.isEmpty else { return }
        queuePump = Task { @MainActor [weak self] in
            while let self, !self.queue.isEmpty {
                let s = self.activeDownload?.status
                if s == nil || s == .complete || s == .failed {
                    let next = self.queue.removeFirst()
                    self.saveQueue()
                    self.startDownload(entry: next)
                }
                try? await Task.sleep(for: .seconds(2))
            }
            self?.queuePump = nil
        }
    }

    // MARK: Additions

    @ObservationIgnored private var adding = false

    /// A file a downloaded model lacks, that it works without.
    private struct Addition {
        let model: String   // its folder
        let name: String
        let file: RepoFile
        let url: URL
        var wifiOnly = false
    }

    private func additions() -> [Addition] {
        var all: [Addition] = []
        // small files a model has gained since (ModelCatalog.additions)
        for entry in ModelCatalog.models {
            let names = ModelCatalog.additions[entry.id] ?? []
            for file in entry.files where names.contains(file.filename) {
                all.append(Addition(model: entry.id, name: entry.displayName, file: file, url: entry.downloadURL(for: file)))
            }
        }
        // helper models that make it faster (SpeedHelpers.swift), if there's plenty of space
        let docs = modelDirectory(for: "").path
        for id in (try? FileManager.default.contentsOfDirectory(atPath: docs)) ?? [] {
            guard let marker = LocalModelMarker.read(modelPath(for: id)), marker.runtime == ModelRuntime.gguf.rawValue,
                  let file = SpeedHelpers.of(marker.repo)?.asFile, let url = file.url.flatMap(URL.init(string:)),
                  availableDiskSpace() > file.sizeBytes + 2_000_000_000 else { continue }
            all.append(Addition(model: id, name: marker.displayName, file: file, url: url, wifiOnly: true))
        }
        // what lets a picture model draw in fewer steps, or draw someone again
        for (pack, file) in ComfyPacks.all.flatMap({ p in p.addOns.map { (p, $0) } }) {
            guard let url = file.url.flatMap(URL.init(string:)),
                  availableDiskSpace() > file.sizeBytes + 2_000_000_000 else { continue }
            all.append(Addition(model: pack.id, name: pack.name, file: file, url: url, wifiOnly: true))
        }
        return all.filter { isModelDownloaded($0.model) && !FileManager.default.fileExists(atPath: destination($0).path) }
    }

    private func destination(_ a: Addition) -> URL { modelDirectory(for: a.model).appendingPathComponent(a.file.filename) }

    /// Fetches what downloaded models lack: at launch, and after each download. The models work
    /// without it, so a failure only waits for the next time.
    func fetchAdditions() {
        guard !adding else { return }
        adding = true
        Task { @MainActor in
            defer { adding = false }
            var tried = Set<URL>()
            while let a = additions().first(where: { !tried.contains(destination($0)) }) {   // a model may arrive meanwhile
                tried.insert(destination(a))
                if let d = activeDownload, d.catalogId == a.model, d.status != .complete { continue }
                let file = a.file
                var dest = destination(a)
                var request = URLRequest(url: a.url)
                request.allowsCellularAccess = Self.allowCellular && !a.wifiOnly
                request.allowsExpensiveNetworkAccess = request.allowsCellularAccess   // a hotspot
                do {
                    let (tmp, _) = try await URLSession.shared.download(for: request)
                    let size = try FileManager.default.attributesOfItem(atPath: tmp.path)[.size] as? UInt64
                    guard size == file.sizeBytes else {
                        try? FileManager.default.removeItem(at: tmp)
                        DiagnosticsCenter.shared.log("download: \(file.filename) came as \(size ?? 0) bytes, not \(file.sizeBytes)")
                        continue
                    }
                    // deleted, or being downloaded again, in the meantime
                    guard isModelDownloaded(a.model), !FileManager.default.fileExists(atPath: dest.path) else { continue }
                    try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try FileManager.default.moveItem(at: tmp, to: dest)
                    var values = URLResourceValues()
                    values.isExcludedFromBackup = true
                    try? dest.setResourceValues(values)
                    DiagnosticsCenter.shared.log("download: added \(file.filename) to \(a.name)")
                } catch {
                    DiagnosticsCenter.shared.log("download: \(file.filename) not added yet: \(error.localizedDescription)")
                }
            }
        }
    }

    func startDownload(entry: CatalogEntry) {
        // Allow starting if no active download, or previous one finished/failed
        if let status = activeDownload?.status, status == .downloading || status == .paused {
            if activeDownload?.catalogId != entry.id {
                if !isQueued(entry.id) { queue.append(entry); saveQueue() }
                error = nil
                pumpQueue()
                return
            }
            // Same model — resume instead
            resumeDownload()
            return
        }

        // Clear stale state from previous download
        if activeDownload != nil {
            activeDownload = nil
            clearPersistedState()
        }

        // Check disk space
        let available = availableDiskSpace()
        if available < entry.totalSizeBytes {
            let needed = formatBytes(entry.totalSizeBytes)
            let have = formatBytes(available)
            error = "Not enough space: \(needed) needed, \(have) available"
            return
        }

        error = nil
        currentEntry = entry
        totalBytes = entry.totalSizeBytes

        // Create model directory
        let modelDir = modelDirectory(for: entry.id)
        createDirectoryStructure(for: entry, at: modelDir)

        activeDownload = DownloadState(
            catalogId: entry.id,
            repoId: entry.repoId,
            completedFiles: [],
            completedBytes: 0,
            currentFile: nil,
            status: .downloading
        )
        persistState()
        try? JSONEncoder().encode(entry).write(to: entryFileURL, options: .atomic)
        downloadNextFile()
    }

    func pauseDownload() {
        guard activeDownload?.status == .downloading else { return }

        currentTask?.cancel(byProducingResumeData: { [weak self] data in
            guard let self else { return }
            self.storeResumeData(data)
            self.activeDownload?.status = .paused
            self.persistState()
            self.currentTask = nil
        })
    }

    func resumeDownload() {
        guard activeDownload?.status == .paused || activeDownload?.status == .failed else { return }

        // Resolve the catalog entry
        if currentEntry == nil, let catalogId = activeDownload?.catalogId {
            currentEntry = entry(for: catalogId)
        }
        guard currentEntry != nil else {
            error = "Cannot find model in catalog"
            return
        }

        error = nil
        activeDownload?.status = .downloading
        activeDownload?.errorMessage = nil
        totalBytes = currentEntry?.totalSizeBytes ?? 0
        persistState()

        if let resumeData, let file = activeDownload?.currentFile {
            DiagnosticsCenter.shared.log("download: resuming \(file) from saved resume data")
            let task = backgroundSession.downloadTask(withResumeData: resumeData)
            task.taskDescription = file
            task.resume()
            currentTask = task
            storeResumeData(nil)
        } else {
            storeResumeData(nil)
            downloadNextFile()
        }
    }

    func cancelDownload() {
        currentTask?.cancel()
        currentTask = nil
        storeResumeData(nil)

        if let catalogId = activeDownload?.catalogId {
            let dir = modelDirectory(for: catalogId)
            try? FileManager.default.removeItem(at: dir)
        }

        activeDownload = nil
        overallProgress = 0
        currentFileProgress = 0
        bytesDownloaded = 0
        totalBytes = 0
        error = nil
        currentEntry = nil
        clearPersistedState()
    }

    func deleteModel(catalogId: String) {
        let dir = modelDirectory(for: catalogId)
        try? FileManager.default.removeItem(at: dir)

        if activeDownload?.catalogId == catalogId {
            activeDownload = nil
            clearPersistedState()
        }
    }

    func isModelDownloaded(_ catalogId: String) -> Bool {
        let dir = modelDirectory(for: catalogId)
        return FlashMoEEngine.validateModel(at: dir.path) || LocalModelMarker.read(dir.path) != nil
    }

    func modelPath(for catalogId: String) -> String {
        modelDirectory(for: catalogId).path
    }

    // MARK: - File Management

    private func modelDirectory(for catalogId: String) -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent(catalogId)
    }

    private func createDirectoryStructure(for entry: CatalogEntry, at baseURL: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: baseURL, withIntermediateDirectories: true)

        // Create subdirectories for expert files
        var subdirs = Set<String>()
        for file in entry.files {
            let url = baseURL.appendingPathComponent(file.filename)
            let parent = url.deletingLastPathComponent()
            if parent != baseURL {
                subdirs.insert(parent.path)
            }
        }
        for dir in subdirs {
            try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
    }

    // MARK: - Sequential Download Engine

    private func downloadNextFile() {
        guard var state = activeDownload, let entry = currentEntry else { return }

        // Find next file to download
        let nextFile = entry.files.first { !state.completedFiles.contains($0.filename) }

        guard let file = nextFile else {
            // All files downloaded
            state.status = .complete
            state.currentFile = nil
            activeDownload = state
            overallProgress = 1.0
            persistState()

            // Protect from iOS storage optimization (exclude from backup/purge)
            let dir = modelDirectory(for: entry.id)
            var dirURL = dir
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dirURL.setResourceValues(values)
            if let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) {
                while let fileURL = enumerator.nextObject() as? URL {
                    var fURL = fileURL
                    try? fURL.setResourceValues(values)
                }
            }

            // Validate the model
            let filesPresent = entry.files.allSatisfy { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0.filename).path) }
            // image models (runtime "coreml-diffusion") aren't a ModelRuntime: marked, not validated
            let markOnly = entry.engine != .flashMoE || (entry.runtime != nil && ModelRuntime(rawValue: entry.runtime!) == nil)
            if markOnly {
                if filesPresent {
                    LocalModelMarker(repo: entry.repoId, runtime: entry.runtime ?? entry.engine.rawValue, displayName: entry.displayName,
                                     mainFile: entry.mainFile, vision: entry.vision, visionFile: entry.visionFile).write(dir)
                    fetchAdditions()
                } else {
                    error = "Download complete but some files are missing"
                    state.status = .failed
                    state.errorMessage = "Some files are missing — tap retry"
                    activeDownload = state
                    persistState()
                }
            } else if !FlashMoEEngine.validateModel(at: dir.path) {
                error = "Download complete but model validation failed"
                state.status = .failed
                state.errorMessage = "Validation failed — some files may be corrupt"
                activeDownload = state
                persistState()
            }
            if state.status == .complete {
                let id = entry.id, name = entry.displayName, day = Date().formatted(.iso8601.year().month().day())
                Task { @MainActor in RoutineWatch.shared.ready(.download, id: "\(id) \(day)", "The model “\(name)” is downloaded.") }
            }
            return
        }

        state.currentFile = file.filename
        activeDownload = state
        persistState()

        let url = entry.downloadURL(for: file)
        var request = URLRequest(url: url)
        request.allowsCellularAccess = Self.allowCellular
        // gated or private repos (the redirect to the file store is pre-signed)
        if url.host() == "huggingface.co", let t = HuggingFace.token { request.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
        DiagnosticsCenter.shared.log("download: start \(file.filename) (\(file.sizeBytes) bytes, cellular \(Self.allowCellular))")
        let task = backgroundSession.downloadTask(with: request)
        task.taskDescription = file.filename
        task.resume()
        currentTask = task
        // what the last model or a broken-off try of this file had reached doesn't count
        currentFileProgress = 0
        bytesDownloaded = state.completedBytes
        overallProgress = totalBytes > 0 ? Double(bytesDownloaded) / Double(totalBytes) : 0
        downloadSpeed = 0
        speed.start(bytesDownloaded)
    }

    // MARK: - Disk Space

    private func availableDiskSpace() -> UInt64 {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        guard let values = try? docs.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let capacity = values.volumeAvailableCapacityForImportantUsage else {
            return 0
        }
        return UInt64(capacity)
    }

    // MARK: - State Persistence

    private var stateFileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("downloads.json")
    }

    /// What's being downloaded, for models that aren't in ModelCatalog (picture models):
    /// without it a download couldn't carry on after the app was closed.
    private var entryFileURL: URL { stateFileURL.deletingLastPathComponent().appendingPathComponent("download-entry.json") }

    private func entry(for catalogId: String) -> CatalogEntry? {
        if let e = ModelCatalog.all.first(where: { $0.id == catalogId }) { return e }
        let saved = (try? Data(contentsOf: entryFileURL)).flatMap { try? JSONDecoder().decode(CatalogEntry.self, from: $0) }
        return saved?.id == catalogId ? saved : nil
    }

    private func persistState() {
        guard let state = activeDownload else { return }
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateFileURL)
        }
    }

    private func clearPersistedState() {
        try? FileManager.default.removeItem(at: stateFileURL)
        try? FileManager.default.removeItem(at: entryFileURL)
    }

    private func loadPersistedState() {
        guard let data = try? Data(contentsOf: stateFileURL),
              let state = try? JSONDecoder().decode(DownloadState.self, from: data) else {
            return
        }

        activeDownload = state
        currentEntry = entry(for: state.catalogId)

        if let entry = currentEntry {
            totalBytes = entry.totalSizeBytes
            bytesDownloaded = state.completedBytes
            overallProgress = totalBytes > 0 ? Double(bytesDownloaded) / Double(totalBytes) : 0
        }
    }

    // MARK: - Formatting

    private func formatBytes(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / (1024 * 1024 * 1024)
        if gb >= 1 {
            return String(format: "%.1f GB", gb)
        }
        let mb = Double(bytes) / (1024 * 1024)
        return String(format: "%.0f MB", mb)
    }
}

// MARK: - URLSessionDownloadDelegate

extension DownloadManager: URLSessionDownloadDelegate {

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let entry = currentEntry,
              let filename = downloadTask.taskDescription else { return }

        // Check HTTP status code — HuggingFace returns 200 HTML pages for 404s
        if let httpResponse = downloadTask.response as? HTTPURLResponse,
           !(200...299).contains(httpResponse.statusCode) {
            let statusCode = httpResponse.statusCode
            DispatchQueue.main.async { [weak self] in
                guard let self, var state = self.activeDownload else { return }
                self.error = HuggingFace.describe(status: statusCode, file: filename, source: entry.sourceName)
                DiagnosticsCenter.shared.recordError("download", self.error ?? "")
                state.status = .failed
                state.errorMessage = self.error
                self.activeDownload = state
                self.persistState()
            }
            return
        }

        // Move from temp to model directory (must happen synchronously before this method returns)
        let dest = modelDirectory(for: entry.id).appendingPathComponent(filename)
        let fm = FileManager.default
        try? fm.removeItem(at: dest)

        var moveError: Error?
        do {
            try fm.moveItem(at: location, to: dest)
        } catch {
            moveError = error
        }

        // Compute file size on this thread before dispatching
        let actualSize: UInt64
        if moveError == nil {
            let attrs = try? fm.attributesOfItem(atPath: dest.path)
            actualSize = attrs?[.size] as? UInt64 ?? 0
        } else {
            actualSize = 0
        }

        let catalogSize = entry.files.first(where: { $0.filename == filename })?.sizeBytes ?? 0
        let serverSize = downloadTask.countOfBytesExpectedToReceive > 0
            ? UInt64(downloadTask.countOfBytesExpectedToReceive) : 0
        // Trust the server's Content-Length over the catalog (files may be re-uploaded).
        // For resumed transfers it covers only the remainder, so it can only under-estimate.
        let expectedSize = serverSize > 0 ? serverSize : catalogSize
        if catalogSize > 0 && actualSize > 0 && actualSize != catalogSize {
            DiagnosticsCenter.shared.log("download: \(filename) is \(actualSize) bytes, catalog says \(catalogSize)")
        }

        // Check if we got an HTML error page instead of the actual file
        // (HuggingFace sometimes returns 200 with HTML for missing LFS files)
        if actualSize > 0 && actualSize < 10_000 && expectedSize > 100_000 {
            // Downloaded file is suspiciously small — likely an error page
            try? fm.removeItem(at: dest)
            DispatchQueue.main.async { [weak self] in
                guard let self, var state = self.activeDownload else { return }
                self.error = "File \(filename) not found on server (got \(actualSize) bytes, expected \(self.formatBytes(expectedSize)))"
                state.status = .failed
                state.errorMessage = self.error
                self.activeDownload = state
                self.persistState()
            }
            return
        }

        // All @Observable mutations on main thread
        DispatchQueue.main.async { [weak self] in
            guard let self, var state = self.activeDownload else { return }

            if let moveError {
                self.error = "Failed to save \(filename): \(moveError.localizedDescription)"
                DiagnosticsCenter.shared.recordError("download", self.error ?? "")
                state.status = .failed
                state.errorMessage = self.error
                self.activeDownload = state
                self.persistState()
                return
            }

            // Validate file size
            if actualSize > 0 && expectedSize > 0 && actualSize < expectedSize * 9 / 10 {
                self.error = "File \(filename) is too small (\(actualSize) vs expected \(expectedSize))"
                DiagnosticsCenter.shared.recordError("download", self.error ?? "")
                state.status = .failed
                state.errorMessage = self.error
                self.activeDownload = state
                self.persistState()
                return
            }

            state.completedBytes += actualSize > 0 ? actualSize : expectedSize
            self.retryCount = 0
            DiagnosticsCenter.shared.log("download: done \(filename) (\(actualSize) bytes)")
            state.completedFiles.append(filename)
            state.currentFile = nil
            self.activeDownload = state
            self.bytesDownloaded = state.completedBytes
            self.persistState()

            // Start next file
            self.downloadNextFile()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        // Compute values on background thread
        let fileProgress = totalBytesExpectedToWrite > 0
            ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        let completed = activeDownload?.completedBytes ?? 0
        let currentTotal = completed + UInt64(max(0, totalBytesWritten))
        let total = totalBytes
        let overall = total > 0 ? Double(currentTotal) / Double(total) : 0

        let newSpeed = speed.read(currentTotal)
        if let newSpeed, Date().timeIntervalSince(lastProgressLog) >= 15 {
            lastProgressLog = Date()
            DiagnosticsCenter.shared.log(String(format: "download: %@ %.0f%%, %.1f MB/s", downloadTask.taskDescription ?? "?", fileProgress * 100, newSpeed / 1e6))
        }

        // All @Observable mutations on main thread
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.currentFileProgress = fileProgress
            self.bytesDownloaded = currentTotal
            self.overallProgress = overall
            if let newSpeed {
                self.downloadSpeed = newSpeed
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let error else { return }

        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled {
            return
        }

        // Save resume data if available so the transfer continues where it stopped
        if let data = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            storeResumeData(data)
        }

        let errorMsg = "\(error.localizedDescription) (\(nsError.domain) \(nsError.code))"
        DiagnosticsCenter.shared.recordError("download", "\(task.taskDescription ?? "?"): \(errorMsg)")

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.error = errorMsg
            self.activeDownload?.status = .failed
            self.activeDownload?.errorMessage = errorMsg
            self.persistState()
            if nsError.domain == NSURLErrorDomain && Self.connectionCodes.contains(nsError.code) && self.retryCount < 8 {
                self.watchForInternet(wasOut: nsError.code == NSURLErrorNotConnectedToInternet)
                self.retryCount += 1
                let delay = min(300.0, 10.0 * pow(2.0, Double(self.retryCount - 1)))
                DiagnosticsCenter.shared.log("download: retry \(self.retryCount)/8 in \(Int(delay))s")
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.activeDownload?.status == .failed else { return }
                    self.resumeDownload()
                }
            }
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { [weak self] in
            self?.backgroundCompletionHandler?()
            self?.backgroundCompletionHandler = nil
        }
    }
}
