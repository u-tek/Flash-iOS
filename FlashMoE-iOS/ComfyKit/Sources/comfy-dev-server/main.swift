// comfy-dev-server <frontend dir or -> <data dir> [port]
// The ComfyKit server with stand-in model nodes, for trying the real ComfyUI
// frontend against it on any computer (CI drives it with a headless browser).

import Foundation
import ComfyKit

let args = CommandLine.arguments
let frontend = args.count > 1 && args[1] != "-" ? URL(fileURLWithPath: args[1]) : nil
let data = URL(fileURLWithPath: args.count > 2 ? args[2] : "comfy-data")
let port = args.count > 3 ? Int(args[3]) ?? 8188 : 8188

let server = ComfyServer(frontend: frontend, dataRoot: data)
StandInNodes.register(on: server.registry, stepDelay: 0.05)
// something for the checkpoint loader's list
let ckpt = server.files.modelFolder("checkpoints").appendingPathComponent("standin-v1.safetensors")
if !FileManager.default.fileExists(atPath: ckpt.path) {
    _ = FileManager.default.createFile(atPath: ckpt.path, contents: Data("{}".utf8))
}
do {
    let p = try server.start(host: "127.0.0.1", port: port)
    print("ComfyKit dev server on http://127.0.0.1:\(p)/")
    fflush(stdout)
} catch {
    print("Couldn't start: \(error)")
    exit(1)
}
dispatchMain()
