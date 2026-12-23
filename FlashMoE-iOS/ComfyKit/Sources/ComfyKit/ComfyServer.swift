// ComfyServer — ComfyUI's server API on the phone: serves the official ComfyUI
// frontend and answers it the way ComfyUI's server.py does (prompt queue, history,
// jobs, uploads, /view, user data and settings, node definitions, WebSocket
// events and live previews). The image models are node implementations
// registered on `registry` (ComfyEngine on the phone, stand-ins in tests).

import Foundation

public final class ComfyServer: HTTPApp, @unchecked Sendable {
    public let registry: NodeRegistry
    public let files: ComfyFiles
    /// The ComfyUI frontend's static files (index.html, assets/…); nil serves the API only.
    public let frontend: URL?
    public var maxBodyBytes = 200 << 20
    /// Shown in ComfyUI's system stats.
    public var deviceName = "Apple GPU"
    public var freeMemory: () -> Int64 = { 0 }
    /// /free and "Unload models": release engine memory beyond the cached results.
    public var onFree: () -> Void = {}
    /// Every event the server sends to the page ("executing", "progress", ...), for the
    /// app to follow a run (progress card, keeping the phone awake).
    public var onEvent: (String, [String: Any]) -> Void = { _, _ in }
    /// The picture so far, after each sampling step of the prompt with this id.
    public var onPreview: (String, ComfyImage) -> Void = { _, _ in }
    /// Settings the frontend sees until the user changes them (first run: straight to
    /// the default workflow instead of the template browser).
    public var defaultSettings: [String: Any] = ["Comfy.TutorialCompleted": true]

    let executor: Executor
    let queue = PromptQueue()
    private var http: HTTPServer?
    private var worker: Task<Void, Never>?
    private let bootId = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    private let socketLock = NSLock()
    private var sockets: [String: WebSocketClient] = [:]
    private var lastNode: (client: String?, node: String)?
    public private(set) var port = 0

    public init(frontend: URL?, dataRoot: URL, registry: NodeRegistry = NodeRegistry()) {
        self.frontend = frontend
        self.files = ComfyFiles(root: dataRoot)
        self.registry = registry
        self.executor = Executor(registry: registry, files: files)
        let files = self.files
        registry.listProvider = { kind in kind == "input" ? files.inputImages() : files.list(kind) }
        BuiltinNodes.register(on: registry)
        queue.onChange = { [weak self] in self?.broadcastStatus() }
    }

    public var url: URL { URL(string: "http://127.0.0.1:\(port)/")! }

    /// Starts serving; returns the port.
    @discardableResult
    public func start(host: String = "127.0.0.1", port: Int = 8188) throws -> Int {
        let server = HTTPServer(app: self)
        var p: Int
        do { p = try server.start(host: host, port: port) } catch {
            // the port is taken: any free one
            p = try server.start(host: host, port: 0)
        }
        http = server
        self.port = p
        if worker == nil {
            worker = Task.detached(priority: .userInitiated) { [weak self] in
                while let self, !Task.isCancelled {
                    let item = await self.queue.take()
                    await self.run(item)
                }
            }
        }
        return p
    }

    public func stop() {
        worker?.cancel(); worker = nil
        http?.stop(); http = nil
        socketLock.lock(); let all = sockets.values; sockets.removeAll(); socketLock.unlock()
        all.forEach { $0.close() }
    }

    /// Queue a prompt from Swift (not over HTTP). Returns its id or the validation error.
    public func enqueue(prompt: ComfyPrompt, extra: [String: Any] = [:]) -> Result<String, ComfyPromptError> {
        let r = submit(["prompt": prompt, "extra_data": extra])
        if let id = r.id { return .success(id) }
        return .failure(ComfyPromptError(info: r.body))
    }

    public func historyItem(_ id: String) -> [String: Any]? { queue.historyItem(id) }
    public var queueRemaining: Int { queue.remaining }
    public func interrupt() { queue.interrupt() }

    // MARK: - Running prompts

    private func run(_ item: QueueItem) async {
        let client = item.clientId
        let hooks = Executor.Hooks(
            send: { [weak self] event, data in self?.send(event, data, to: client) },
            preview: { [weak self] _, img in
                self?.onPreview(item.id, img)
                self?.sendPreview(img, to: client)
            },
            interrupted: { [weak self] in self?.queue.isInterrupted ?? true },
            executingNode: { [weak self] node in
                guard let self else { return }
                self.socketLock.lock()
                self.lastNode = node.map { (client, $0) }
                self.socketLock.unlock()
            })
        let outcome = await executor.execute(prompt: item.prompt, promptId: item.id, outputs: item.outputs,
                                             extra: item.extra, hooks: hooks)
        queue.done(item, outcome: outcome)
        if queue.freeRequested {
            queue.freeRequested = false
            executor.clearCache()
            onFree()
        }
    }

    // MARK: - WebSocket

    func socketOpened(_ socket: WebSocketClient, clientId: String?) {
        socketLock.lock()
        if let old = sockets[socket.id], old !== socket { old.close() }
        sockets[socket.id] = socket
        let running = lastNode
        socketLock.unlock()
        socket.send(text: Self.event("status", ["status": statusInfo(), "sid": socket.id]))
        if let running, running.client == socket.id {
            socket.send(text: Self.event("executing", ["node": running.node]))
        }
    }

    func socketMessage(_ socket: WebSocketClient, text: String) {
        guard let d = text.data(using: .utf8),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
        if j["type"] as? String == "feature_flags" {
            socket.send(text: Self.event("feature_flags", features()))
        }
    }

    func socketClosed(_ socket: WebSocketClient) {
        socketLock.lock()
        if sockets[socket.id] === socket { sockets.removeValue(forKey: socket.id) }
        socketLock.unlock()
    }

    static func event(_ type: String, _ data: Any) -> String {
        String(data: JSONText.data(["type": type, "data": data]), encoding: .utf8) ?? "{}"
    }

    /// The prompt's own page if it is connected; otherwise every open page (one person uses
    /// the phone's server, and a page that reconnected mid-run has a new id).
    private func targets(_ client: String?) -> [WebSocketClient] {
        socketLock.lock(); defer { socketLock.unlock() }
        if let client, let s = sockets[client] { return [s] }
        return Array(sockets.values)
    }

    func send(_ event: String, _ data: [String: Any], to client: String?) {
        onEvent(event, data)
        let text = Self.event(event, data)
        targets(client).forEach { $0.send(text: text) }
    }

    private func sendPreview(_ img: ComfyImage, to client: String?) {
        let socks = targets(client)
        guard !socks.isEmpty else { return }
        let (bytes, jpeg) = ImageCodec.preview(img)
        var msg = Data([0, 0, 0, 1])                    // PREVIEW_IMAGE
        msg.append(contentsOf: [0, 0, 0, jpeg ? 1 : 2]) // 1 JPEG, 2 PNG
        msg.append(bytes)
        socks.forEach { $0.send(binary: msg) }
    }

    private func statusInfo() -> [String: Any] { ["exec_info": ["queue_remaining": queue.remaining]] }

    private func broadcastStatus() {
        send("status", ["status": statusInfo()], to: nil)
    }

    func features() -> [String: Any] {
        ["supports_preview_metadata": false,
         "supports_progress_text_metadata": false,
         "supports_model_type_tags": false,
         "max_upload_size": maxBodyBytes,
         "extension": ["manager": ["supports_v4": false]],
         "node_replacements": false,
         "assets": false,
         "server_boot_id": bootId]
    }

    // MARK: - Routing

    static let apiRoots: Set<String> = [
        "prompt", "queue", "history", "interrupt", "free", "object_info", "view", "upload", "system_stats",
        "features", "extensions", "embeddings", "models", "experiment", "users", "settings", "userdata",
        "v2", "i18n", "workflow_templates", "node_replacements", "global_subgraphs", "jobs", "view_metadata",
        "default_workflow", "internal",
    ]

    /// The starting workflow. With Z-Image, FLUX.2 klein or MOSS-Image installed, text to image with
    /// that model (its file names filled in from what's installed); otherwise the classic
    /// checkpoint workflow with the first installed checkpoint.
    func defaultWorkflow() -> Any {
        let unets = files.list("diffusion_models")
        let pick: (String, String)? = unets.contains(where: { $0.lowercased().contains("z_image") }) ? ("zimage_workflow", "z_image")
            : unets.contains(where: { $0.lowercased().contains("klein") }) ? ("klein_workflow", "klein")
            : unets.contains(where: { $0.lowercased().contains("moss") }) ? ("moss_workflow", "moss") : nil
        let data = pick.map { Self.resource($0.0) } ?? Self.defaultWorkflow
        guard var wf = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              var nodes = wf["nodes"] as? [[String: Any]] else { return [:] }
        // keep the template's file name when it's installed, else the closest installed one
        func choose(_ kind: String, _ wanted: String, _ hint: String) -> String {
            let have = files.list(kind)
            if have.contains(wanted) { return wanted }
            return have.first(where: { $0.lowercased().contains(hint) }) ?? have.first ?? wanted
        }
        for i in nodes.indices {
            guard var w = nodes[i]["widgets_values"] as? [Any], let first = w.first as? String else { continue }
            switch nodes[i]["type"] as? String {
            case "CheckpointLoaderSimple": if let c = files.list("checkpoints").first { w[0] = c }
            case "UNETLoader": w[0] = choose("diffusion_models", first, pick?.1 ?? "")
            case "CLIPLoader": w[0] = choose("text_encoders", first, pick?.1 == "moss" ? "qwen35" : "qwen_3_4b")
            case "VAELoader": w[0] = choose("vae", first, pick?.1 == "moss" || pick?.1 == "klein" ? "flux2" : "ae")
            default: break
            }
            nodes[i]["widgets_values"] = w
        }
        wf["nodes"] = nodes
        return wf
    }

    static func resource(_ name: String) -> Data {
        Bundle.module.url(forResource: name, withExtension: "json").flatMap { try? Data(contentsOf: $0) } ?? Data("{}".utf8)
    }

    static let defaultWorkflow: Data = resource("default_workflow")

    func handle(_ req: HTTPRequest) async -> HTTPResponse {
        var path = req.path, raw = req.rawPath
        if path.hasPrefix("/api/") { path = String(path.dropFirst(4)); raw = String(raw.dropFirst(4)) }
        let parts = path.split(separator: "/").map(String.init)
        if let first = parts.first, Self.apiRoots.contains(first) {
            let r = api(req, path: path, raw: raw, parts: parts)
            var h = r.headers
            if !h.contains(where: { $0.0.lowercased() == "cache-control" }) { h.append(("Cache-Control", "no-cache")) }
            return HTTPResponse(status: r.status, headers: h, body: r.body)
        }
        if req.path == "/user.css" { return .text("", type: "text/css") }
        return staticFile(req.path)
    }

    private func api(_ req: HTTPRequest, path: String, raw: String, parts: [String]) -> HTTPResponse {
        let m = req.method
        let body: Any? = req.body.isEmpty ? nil : try? JSONSerialization.jsonObject(with: req.body, options: [.fragmentsAllowed])
        let json = body as? [String: Any] ?? [:]
        switch (m, parts.first ?? "", parts.count) {
        case ("GET", "prompt", 1):
            return .json(statusInfo())
        case ("POST", "prompt", 1):
            guard body is [String: Any] else {
                return .json(["error": err("no_prompt", "No prompt provided"), "node_errors": [:]], status: 400)
            }
            let r = submit(json)
            return .json(r.body, status: r.id == nil ? 400 : 200)
        case ("GET", "queue", 1):
            let s = queue.snapshot()
            return .json(["queue_running": s.running.map(\.tuple), "queue_pending": s.pending.map(\.tuple)])
        case ("POST", "queue", 1):
            if json["clear"] as? Bool == true { queue.clearPending() }
            for id in json["delete"] as? [String] ?? [] { queue.deletePending(id) }
            return .status(200)
        case ("GET", "history", 1):
            let max = req.query["max_items"].flatMap(Int.init)
            let off = req.query["offset"].flatMap(Int.init) ?? -1
            return .json(queue.historyItems(maxItems: max, offset: off))
        case ("GET", "history", 2):
            var one: [String: Any] = [:]
            if let h = queue.historyItem(parts[1]) { one[parts[1]] = h }
            return .json(one)
        case ("POST", "history", 1):
            if json["clear"] as? Bool == true { queue.clearHistory() }
            for id in json["delete"] as? [String] ?? [] { queue.deleteHistory(id) }
            return .status(200)
        case ("POST", "interrupt", 1):
            queue.interrupt(json["prompt_id"] as? String)
            return .status(200)
        case ("POST", "free", 1):
            if json["unload_models"] as? Bool == true || json["free_memory"] as? Bool == true {
                if queue.snapshot().running.isEmpty { executor.clearCache(); onFree() } else { queue.freeRequested = true }
            }
            return .status(200)
        case ("GET", "object_info", 1):
            return .json(registry.objectInfo())
        case ("GET", "object_info", 2):
            var one: [String: Any] = [:]
            if let d = registry.definition(parts[1]) { one[parts[1]] = d }
            return .json(one)
        case ("GET", "view", 1):
            return view(req.query)
        case ("POST", "upload", 2) where parts[1] == "image" || parts[1] == "mask":
            return upload(req, mask: parts[1] == "mask")
        case ("GET", "system_stats", 1):
            return .json(systemStats())
        case ("GET", "features", 1):
            return .json(features())
        case ("GET", "default_workflow", 1):
            return .json(defaultWorkflow())
        case ("GET", "internal", 3) where parts[1] == "files":
            guard ["input", "output", "temp"].contains(parts[2]), let dir = files.folder(type: parts[2]) else {
                return .json(["error": "Invalid directory type"], status: 400)
            }
            let fm = FileManager.default
            let names = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { n in
                var d: ObjCBool = false
                return !n.hasPrefix(".") && fm.fileExists(atPath: dir.appendingPathComponent(n).path, isDirectory: &d) && !d.boolValue
            }
            func mtime(_ n: String) -> Double {
                ((try? fm.attributesOfItem(atPath: dir.appendingPathComponent(n).path))?[.modificationDate] as? Date)?
                    .timeIntervalSince1970 ?? 0
            }
            return .json(names.sorted { mtime($0) > mtime($1) }.map { "\($0) [\(parts[2])]" })
        case ("GET", "internal", 2) where parts[1] == "folder_paths":
            var out: [String: Any] = [:]
            for k in ComfyFiles.modelKinds { out[k] = [[files.modelFolder(k).path, [".safetensors", ".sft"]] as [Any]] }
            return .json(out)
        case ("GET", "internal", 2) where parts[1] == "logs":
            return .json("")
        case ("GET", "internal", 3) where parts[1] == "logs" && parts[2] == "raw":
            return .json(["entries": [Any](), "size": ["cols": 80, "rows": 24]] as [String: Any])
        case ("PATCH", "internal", 3) where parts[1] == "logs":
            return .status(200)
        case ("GET", "extensions", 1):
            return .json([String]())
        case ("GET", "embeddings", 1):
            return .json(files.list("embeddings").map { ($0 as NSString).deletingPathExtension })
        case ("GET", "models", 1):
            return .json(ComfyFiles.modelKinds)
        case ("GET", "models", 2):
            guard ComfyFiles.modelKinds.contains(parts[1]) else { return .status(404) }
            return .json(files.list(parts[1]))
        case ("GET", "experiment", 2) where parts[1] == "models":
            return .json(ComfyFiles.modelKinds.map {
                ["name": $0, "folders": [files.modelFolder($0).path], "extensions": [".safetensors", ".sft"]] as [String: Any]
            })
        case ("GET", "experiment", 3) where parts[1] == "models":
            guard ComfyFiles.modelKinds.contains(parts[2]) else { return .status(404) }
            return .json(files.list(parts[2]).map { ["name": $0, "pathIndex": 0] as [String: Any] })
        case ("GET", "users", 1):
            return .json(["storage": "server", "migrated": true])
        case ("GET", "settings", 1):
            return .json(settings())
        case ("GET", "settings", 2):
            return .json(settings()[parts[1]] ?? NSNull())
        case ("POST", "settings", 1):
            var s = settings()
            for (k, v) in json { s[k] = v }
            saveSettings(s)
            return .status(200)
        case ("POST", "settings", 2):
            var s = settings()
            s[parts[1]] = body ?? NSNull()
            saveSettings(s)
            return .status(200)
        case (_, "userdata", _), (_, "v2", _):
            return userdata(req, raw: raw)
        case ("GET", "i18n", 1), ("GET", "workflow_templates", 1), ("GET", "node_replacements", 1),
             ("GET", "global_subgraphs", 1):
            return .json([String: Any]())
        case ("GET", "jobs", 1):
            return jobs(req.query)
        case ("GET", "jobs", 2):
            return job(parts[1])
        case ("POST", "jobs", 3) where parts[2] == "cancel":
            return .json(["cancelled": cancel(parts[1])])
        case ("POST", "jobs", 2) where parts[1] == "cancel":
            guard let ids = json["job_ids"] as? [String] else { return .json(["error": "job_ids must be a list"], status: 400) }
            var any = false
            for id in ids where cancel(id) { any = true }
            return .json(["cancelled": any])
        default:
            return .text("Not found", status: 404)
        }
    }

    private func err(_ type: String, _ message: String, _ details: String = "") -> [String: Any] {
        ["type": type, "message": message, "details": details.isEmpty ? message : details, "extra_info": [String: Any]()]
    }

    // MARK: - Prompts

    private static let sensitiveKeys = ["auth_token_comfy_org", "api_key_comfy_org"]

    private func submit(_ json: [String: Any]) -> (id: String?, body: [String: Any]) {
        guard let prompt = json["prompt"] as? [String: Any] else {
            return (nil, ["error": err("no_prompt", "No prompt provided"), "node_errors": [String: Any]()])
        }
        var id = UUID().uuidString.lowercased()
        if let given = json["prompt_id"] as? String {
            guard let u = UUID(uuidString: given), u.uuidString.lowercased() == given else {
                return (nil, ["error": err("invalid_prompt_id", "prompt_id must be a valid UUID"), "node_errors": [String: Any]()])
            }
            id = given
        }
        let number: Double
        if let n = json["number"] as? Double { number = n }
        else if let n = json["number"] as? Int { number = Double(n) }
        else { number = queue.nextNumber(front: json["front"] as? Bool ?? false) }

        let v = executor.validate(prompt, targets: json["partial_execution_targets"] as? [String])
        guard v.error == nil, !v.outputs.isEmpty else {
            return (nil, ["error": v.error ?? err("prompt_outputs_failed_validation", "Prompt outputs failed validation"),
                          "node_errors": v.nodeErrors])
        }
        var extra = json["extra_data"] as? [String: Any] ?? [:]
        if let c = json["client_id"] as? String { extra["client_id"] = c }
        for k in Self.sensitiveKeys { extra.removeValue(forKey: k) }
        extra["create_time"] = Int(Date().timeIntervalSince1970 * 1000)
        queue.put(QueueItem(number: number, id: id, prompt: prompt, extra: extra, outputs: v.outputs))
        let n: Any = number == number.rounded() ? Int(number) : number
        return (id, ["prompt_id": id, "number": n, "node_errors": v.nodeErrors])
    }

    // MARK: - Jobs

    private func allJobs() -> [[String: Any]] {
        let s = queue.snapshot()
        var out = s.running.map { Jobs.fromQueue($0, status: "in_progress") }
        out += s.pending.map { Jobs.fromQueue($0, status: "pending") }
        out += queue.orderedHistory().map { Jobs.fromHistory($0.0, $0.1, full: false) }
        return out
    }

    private func jobs(_ q: [String: String]) -> HTTPResponse {
        var list = allJobs()
        if let s = q["status"], !s.isEmpty {
            let wanted = s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            let bad = wanted.filter { !Jobs.statuses.contains($0) }
            if !bad.isEmpty {
                return .json(["error": "Invalid status value(s): \(bad.joined(separator: ", ")). Valid values: \(Jobs.statuses.joined(separator: ", "))"],
                             status: 400)
            }
            list = list.filter { wanted.contains($0["status"] as? String ?? "") }
        }
        if let w = q["workflow_id"] { list = list.filter { $0["workflow_id"] as? String == w } }
        let byDuration = (q["sort_by"] ?? "created_at").lowercased() == "execution_duration"
        let desc = (q["sort_order"] ?? "desc").lowercased() != "asc"
        func key(_ j: [String: Any]) -> Double {
            func n(_ v: Any?) -> Double { (v as? Double) ?? (v as? Int).map(Double.init) ?? 0 }
            if byDuration {
                let s = n(j["execution_start_time"]), e = n(j["execution_end_time"])
                return s > 0 && e > 0 ? e - s : 0
            }
            return n(j["create_time"])
        }
        list.sort { desc ? key($0) > key($1) : key($0) < key($1) }
        let total = list.count
        let offset = max(0, Int(q["offset"] ?? "0") ?? 0)
        var limit: Int?
        if let l = q["limit"] {
            guard let v = Int(l), v > 0 else { return .json(["error": "limit must be a positive integer"], status: 400) }
            limit = v
        }
        let page = Array(list.dropFirst(offset).prefix(limit ?? Int.max))
        return .json(["jobs": page,
                      "pagination": ["offset": offset, "limit": limit.map { $0 as Any } ?? NSNull(), "total": total,
                                     "has_more": offset + page.count < total] as [String: Any]])
    }

    private func job(_ id: String) -> HTTPResponse {
        if let h = queue.historyItem(id) { return .json(Jobs.fromHistory(id, h, full: true)) }
        let s = queue.snapshot()
        if let r = s.running.first(where: { $0.id == id }) { return .json(Jobs.fromQueue(r, status: "in_progress")) }
        if let p = s.pending.first(where: { $0.id == id }) { return .json(Jobs.fromQueue(p, status: "pending")) }
        return .json(["error": "Job not found"], status: 404)
    }

    /// Stops one prompt, whether it's running or still waiting its turn.
    @discardableResult
    public func cancel(_ id: String) -> Bool {
        queue.interrupt(id) || queue.deletePending(id)
    }

    // MARK: - Files

    private func view(_ q: [String: String]) -> HTTPResponse {
        guard var name = q["filename"], !name.isEmpty else { return .status(400) }
        var type = q["type"]
        for t in ["input", "output", "temp"] where name.hasSuffix(" [\(t)]") {
            name = String(name.dropLast(t.count + 3)); type = t
        }
        guard !name.contains(".."), !name.hasPrefix("/"), let dir = files.folder(type: type) else { return .status(400) }
        let sub = q["subfolder"] ?? ""
        guard let folder = sub.isEmpty ? dir : files.safeJoin(dir, sub),
              let file = files.safeJoin(folder, (name as NSString).lastPathComponent),
              let data = try? Data(contentsOf: file) else { return .status(404) }
        return HTTPResponse(status: 200, headers: [("Content-Type", Self.mime(file.pathExtension)),
                                                   ("Content-Disposition", "filename=\"\(file.lastPathComponent)\"")],
                            body: data)
    }

    private func upload(_ req: HTTPRequest, mask: Bool) -> HTTPResponse {
        guard let parts = Multipart.parse(req.body, contentType: req.header("Content-Type") ?? ""),
              let image = parts.first(where: { $0.name == "image" }), let original = image.filename, !original.isEmpty else {
            return .status(400)
        }
        func field(_ n: String) -> String? { parts.first { $0.name == n }.map { String(decoding: $0.data, as: UTF8.self) } }
        let type = field("type") ?? "input"
        let sub = field("subfolder") ?? ""
        let overwrite = ["true", "1"].contains((field("overwrite") ?? "").lowercased())
        guard let base = files.folder(type: type), let dir = sub.isEmpty ? base : files.safeJoin(base, sub) else {
            return .status(400)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var data = image.data
        if mask {
            // paint the mask's alpha into the original picture's alpha
            guard let refText = field("original_ref"),
                  let ref = (try? JSONSerialization.jsonObject(with: Data(refText.utf8))) as? [String: Any],
                  let refName = ref["filename"] as? String,
                  let refDir = files.folder(type: ref["type"] as? String ?? "input"),
                  let refFolder = ((ref["subfolder"] as? String) ?? "").isEmpty ? refDir : files.safeJoin(refDir, ref["subfolder"] as! String),
                  let refFile = files.safeJoin(refFolder, refName),
                  let refData = try? Data(contentsOf: refFile) else { return .status(404) }
            do {
                let (img, _) = try ImageCodec.decode(refData)
                let (_, m) = try ImageCodec.decode(image.data)
                var alpha = [Float](repeating: 1, count: img.width * img.height)
                if let m {
                    for y in 0..<img.height {
                        let my = min(m.height - 1, y * m.height / max(1, img.height))
                        for x in 0..<img.width {
                            let mx = min(m.width - 1, x * m.width / max(1, img.width))
                            alpha[y * img.width + x] = 1 - m.values[my * m.width + mx]
                        }
                    }
                }
                data = ImageCodec.png(img, alpha: alpha)
            } catch {
                return .text(error.localizedDescription, status: 500)
            }
        }
        var name = (original as NSString).lastPathComponent
        var target = dir.appendingPathComponent(name)
        if !overwrite {
            let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
            var i = 1
            while FileManager.default.fileExists(atPath: target.path) {
                if (try? Data(contentsOf: target)) == data { break }   // same picture: reuse it
                name = "\(stem) (\(i))" + (ext.isEmpty ? "" : ".\(ext)")
                target = dir.appendingPathComponent(name)
                i += 1
            }
        }
        do { try data.write(to: target, options: .atomic) } catch { return .text(error.localizedDescription, status: 500) }
        return .json(["name": name, "subfolder": sub, "type": type])
    }

    private func systemStats() -> [String: Any] {
        let total = Int64(ProcessInfo.processInfo.physicalMemory)
        let free = freeMemory()
        return [
            "system": ["os": "ios", "ram_total": total, "ram_free": free, "comfyui_version": "0.4.0-phone",
                       "python_version": "none (Swift)", "pytorch_version": "none (MLX)", "embedded_python": false,
                       "argv": [String](), "required_frontend_version": "", "installed_templates_version": "",
                       "required_templates_version": "", "comfy_package_versions": [Any](),
                       "deploy_environment": "local"] as [String: Any],
            "devices": [["name": deviceName, "type": "mps", "index": 0, "vram_total": total, "vram_free": free,
                         "torch_vram_total": total, "torch_vram_free": free] as [String: Any]],
        ]
    }

    // MARK: - User data and settings

    private var settingsFile: URL { files.user.appendingPathComponent("comfy.settings.json") }

    private func settings() -> [String: Any] {
        guard let d = try? Data(contentsOf: settingsFile),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return defaultSettings }
        return defaultSettings.merging(j) { _, stored in stored }
    }

    private func saveSettings(_ s: [String: Any]) {
        try? FileManager.default.createDirectory(at: files.user, withIntermediateDirectories: true)
        try? JSONText.data(s, pretty: true).write(to: settingsFile, options: .atomic)
    }

    private func fileInfo(_ url: URL, relativeTo base: URL) -> [String: Any] {
        let a = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let mod = (a[.modificationDate] as? Date) ?? Date()
        let created = (a[.creationDate] as? Date) ?? mod
        return ["path": relative(url, base), "size": (a[.size] as? NSNumber)?.intValue ?? 0,
                "modified": Int(mod.timeIntervalSince1970 * 1000), "created": Int(created.timeIntervalSince1970 * 1000)]
    }

    private func relative(_ url: URL, _ base: URL) -> String {
        let p = url.standardizedFileURL.path, b = base.standardizedFileURL.path
        return p.hasPrefix(b + "/") ? String(p.dropFirst(b.count + 1)) : url.lastPathComponent
    }

    private func walk(_ dir: URL, recurse: Bool) -> [(URL, Bool)] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        var out: [(URL, Bool)] = []
        for n in names.sorted() where !n.hasPrefix(".") {
            let u = dir.appendingPathComponent(n)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            out.append((u, isDir.boolValue))
            if isDir.boolValue && recurse { out += walk(u, recurse: true) }
        }
        return out
    }

    private func userdata(_ req: HTTPRequest, raw: String) -> HTTPResponse {
        let base = files.user
        let fm = FileManager.default
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        // segments decoded one by one, so "workflows%2Fa.json" stays one name
        let seg = raw.split(separator: "/").map { HTTPRequest.decode(String($0), plus: false) }
        let q = req.query

        if seg.first == "v2" {
            let rel = q["path"] ?? ""
            guard let dir = rel.isEmpty ? base : files.safeJoin(base, rel) else { return .text("Invalid path requested", status: 400) }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isDir) else {
                return rel.isEmpty ? .json([Any]()) : .text("Requested path not found", status: 404)
            }
            guard isDir.boolValue else { return .text("Requested path is not a directory", status: 400) }
            var out: [[String: Any]] = walk(dir, recurse: true).map { u, d in
                var e: [String: Any] = ["name": u.lastPathComponent, "path": relative(u, base), "type": d ? "directory" : "file"]
                if !d, let a = try? fm.attributesOfItem(atPath: u.path) {
                    e["size"] = (a[.size] as? NSNumber)?.intValue ?? 0
                    e["modified"] = ((a[.modificationDate] as? Date) ?? Date()).timeIntervalSince1970
                }
                return e
            }
            out.sort { a, b in
                let da = a["type"] as? String == "directory", db = b["type"] as? String == "directory"
                if da != db { return da }
                return (a["name"] as? String ?? "").lowercased() < (b["name"] as? String ?? "").lowercased()
            }
            return .json(out)
        }

        // GET /userdata?dir=…  (list)
        if seg.count == 1 {
            guard req.method == "GET" else { return .status(405) }
            guard let d = q["dir"], !d.isEmpty else { return .text("Directory not provided", status: 400) }
            guard let dir = files.safeJoin(base, d) else { return .text("Invalid directory", status: 403) }
            // like ComfyUI, the folder is made on first look (workflows, subgraphs, …)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let full = q["full_info"]?.lowercased() == "true", split = q["split"]?.lowercased() == "true"
            let items = walk(dir, recurse: q["recurse"]?.lowercased() == "true").filter { !$0.1 }.map(\.0)
            return .json(items.map { u -> Any in
                if full { return fileInfo(u, relativeTo: dir) }
                let r = relative(u, dir)
                return split ? [r] + r.split(separator: "/").map(String.init) : r
            })
        }

        guard seg.count >= 2, let file = files.safeJoin(base, seg[1]), file.path != base.path else { return .status(400) }
        let overwrite = q["overwrite"] != "false"
        let full = q["full_info"]?.lowercased() == "true"

        // POST /userdata/{file}/move/{dest}
        if seg.count >= 4, seg[2] == "move" {
            guard req.method == "POST", let dest = files.safeJoin(base, seg[3]) else { return .status(400) }
            guard fm.fileExists(atPath: file.path) else { return .status(404) }
            if fm.fileExists(atPath: dest.path) {
                guard overwrite else { return .text("File already exists", status: 409) }
                try? fm.removeItem(at: dest)
            }
            try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            do { try fm.moveItem(at: file, to: dest) } catch { return .text(error.localizedDescription, status: 400) }
            return .json(full ? fileInfo(dest, relativeTo: base) : relative(dest, base))
        }

        switch req.method {
        case "GET":
            guard let d = try? Data(contentsOf: file) else {
                return seg[1] == "user.css" ? .text("", type: "text/css") : .status(404)
            }
            return HTTPResponse(status: 200, headers: [("Content-Type", Self.mime(file.pathExtension))], body: d)
        case "POST":
            if !overwrite, fm.fileExists(atPath: file.path) { return .text("File already exists", status: 409) }
            try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            do { try req.body.write(to: file, options: .atomic) } catch {
                return .text("Invalid filename", status: 400)
            }
            return .json(full ? fileInfo(file, relativeTo: base) : relative(file, base))
        case "DELETE":
            guard fm.fileExists(atPath: file.path) else { return .status(404) }
            try? fm.removeItem(at: file)
            return .status(204)
        default:
            return .status(405)
        }
    }

    // MARK: - Static frontend

    private func staticFile(_ path: String) -> HTTPResponse {
        guard let root = frontend else { return .text("ComfyUI frontend not installed", status: 404) }
        var rel = String(path.drop(while: { $0 == "/" }))
        if rel.isEmpty { rel = "index.html" }
        guard var url = files.safeJoin(root, rel) else { return .status(403) }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            url = url.appendingPathComponent("index.html")
        }
        guard let data = try? Data(contentsOf: url) else { return .text("Not found", status: 404) }
        let cache = url.lastPathComponent == "index.html" ? "no-cache" : "max-age=86400"
        return HTTPResponse(status: 200, headers: [("Content-Type", Self.mime(url.pathExtension)), ("Cache-Control", cache)],
                            body: data)
    }

    static func mime(_ ext: String) -> String {
        switch ext.lowercased() {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json", "map": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "ico": return "image/x-icon"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "ttf": return "font/ttf"
        case "wasm": return "application/wasm"
        case "txt", "md": return "text/plain; charset=utf-8"
        case "mp4": return "video/mp4"
        case "webm": return "video/webm"
        case "mp3": return "audio/mpeg"
        case "wav": return "audio/wav"
        default: return "application/octet-stream"
        }
    }
}

public struct ComfyPromptError: Error, LocalizedError {
    public let info: [String: Any]
    public var errorDescription: String? {
        let e = info["error"] as? [String: Any]
        var s = (e?["message"] as? String) ?? "The workflow isn't valid."
        if let d = e?["details"] as? String, !d.isEmpty, d != s { s += ": " + d }
        for (_, v) in info["node_errors"] as? [String: Any] ?? [:] {
            for case let x as [String: Any] in (v as? [String: Any])?["errors"] as? [Any] ?? [] {
                s += "\n• " + ((x["message"] as? String) ?? "") + ((x["details"] as? String).map { " (\($0))" } ?? "")
            }
        }
        return s
    }
}

// MARK: - JSON and multipart helpers

enum JSONText {
    /// JSON for any value made of dictionaries, arrays, strings, numbers, booleans and NSNull;
    /// anything else becomes its description (JSONSerialization would crash on it).
    static func data(_ value: Any, pretty: Bool = false) -> Data {
        let v = clean(value)
        var opts: JSONSerialization.WritingOptions = [.fragmentsAllowed]
        if pretty { opts.insert(.prettyPrinted) }
        if JSONSerialization.isValidJSONObject([v]),
           let d = try? JSONSerialization.data(withJSONObject: v, options: opts) { return d }
        return Data("null".utf8)
    }

    static func clean(_ v: Any) -> Any {
        if let d = v as? [String: Any] { return d.mapValues(clean) }
        if let a = v as? [Any] { return a.map(clean) }
        if v is String || v is NSNull { return v }
        // only real Swift floats are checked: on Apple, parsed JSON numbers and
        // booleans are NSNumbers, and converting those would turn true into 1
        if type(of: v) == Double.self, let d = v as? Double { return d.isFinite ? d : NSNull() }
        if type(of: v) == Float.self, let f = v as? Float { return f.isFinite ? Double(f) : NSNull() }
        if v is Int || v is Bool || v is Double || v is Int64 || v is Int32 || v is UInt64 || v is UInt32
            || v is UInt || v is NSNumber { return v }
        return String(describing: v)
    }
}

struct Multipart {
    struct Part { var name: String; var filename: String?; var contentType: String?; var data: Data }

    static func parse(_ body: Data, contentType: String) -> [Part]? {
        guard let r = contentType.range(of: "boundary=") else { return nil }
        var boundary = String(contentType[r.upperBound...])
        if let semi = boundary.firstIndex(of: ";") { boundary = String(boundary[..<semi]) }
        boundary = boundary.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        let delim = Data(("--" + boundary).utf8)
        var parts: [Part] = []
        var pos = body.startIndex
        guard let first = body.range(of: delim, in: pos..<body.endIndex) else { return nil }
        pos = first.upperBound
        while pos < body.endIndex {
            // "--" after the delimiter ends the body
            if body[pos...].starts(with: Data("--".utf8)) { break }
            guard let next = body.range(of: delim, in: pos..<body.endIndex) else { break }
            var chunk = body[pos..<next.lowerBound]
            if chunk.starts(with: Data("\r\n".utf8)) { chunk = chunk.dropFirst(2) }
            if chunk.suffix(2) == Data("\r\n".utf8) { chunk = chunk.dropLast(2) }
            if let sep = chunk.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: chunk[chunk.startIndex..<sep.lowerBound], as: UTF8.self)
                let data = Data(chunk[sep.upperBound...])
                var name = "", filename: String?, type: String?
                for line in head.components(separatedBy: "\r\n") {
                    let lower = line.lowercased()
                    if lower.hasPrefix("content-disposition:") {
                        name = attr(line, "name") ?? ""
                        filename = attr(line, "filename")
                    } else if lower.hasPrefix("content-type:") {
                        type = line.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) }
                    }
                }
                parts.append(Part(name: name, filename: filename, contentType: type, data: data))
            }
            pos = next.upperBound
        }
        return parts
    }

    private static func attr(_ line: String, _ key: String) -> String? {
        for piece in line.components(separatedBy: ";") {
            let p = piece.trimmingCharacters(in: .whitespaces)
            guard p.hasPrefix(key + "=") else { continue }
            return String(p.dropFirst(key.count + 1)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return nil
    }
}
