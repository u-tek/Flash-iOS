/*
 * ImageServersView.swift — Settings → Tools → Images → Your computers:
 * the Stable Diffusion WebUI / ComfyUI servers found on your computers,
 * with their size, steps, checkpoint and an optional custom workflow.
 */

import SwiftUI

struct ImageServersView: View {
    @State private var servers = ImageServers.all

    var body: some View {
        List {
            if servers.isEmpty {
                ContentUnavailableView("No image servers yet", systemImage: "desktopcomputer",
                                       description: Text("Add a computer under Settings → Computers, then tap Find image servers."))
            }
            ForEach(servers) { s in
                NavigationLink { ImageServerEditor(server: s) } label: {
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(s.name)
                        Text("\(s.kindName) · \(s.baseURL)").font(Theme.Typography.meta).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { idx in for i in idx { ImageServers.remove(servers[i].id) }; servers = ImageServers.all }
            Section {
            } footer: {
                Text("Stable Diffusion WebUI or Forge: start it with --api --listen. ComfyUI: start it with --listen 0.0.0.0. Allow it through the computer's firewall if asked.")
            }
        }
        .navigationTitle("Your computers")
        .onAppear { servers = ImageServers.all }
    }
}

private struct ImageServerEditor: View {
    @State var server: ImageServer
    @State private var checkpoints: [String] = []
    @State private var error: String?
    @State private var testing = false
    @State private var preview: UIImage?

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $server.name)
                TextField("Address", text: $server.baseURL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            } footer: { Text(server.kindName) }
            Section("New images") {
                Stepper("Width \(server.width)", value: $server.width, in: 256...2048, step: 64)
                Stepper("Height \(server.height)", value: $server.height, in: 256...2048, step: 64)
                Stepper("Steps \(server.steps)", value: $server.steps, in: 1...100)
            }
            Section {
                VStack(alignment: .leading) {
                    Text("Edit strength \(Int((server.editStrength * 100).rounded()))%")
                    Slider(value: $server.editStrength, in: 0.1...1)
                }
            } header: { Text("Edits") } footer: {
                Text("How much an edited picture may change. Lower keeps more of the original.")
            }
            if server.kind == .comfy {
                Section {
                    Picker("Checkpoint", selection: Binding(get: { server.checkpoint ?? "" }, set: { server.checkpoint = $0.isEmpty ? nil : $0 })) {
                        Text("First one").tag("")
                        ForEach(checkpoints, id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Custom workflow (API format JSON)", text: Binding(get: { server.workflow ?? "" }, set: { server.workflow = $0.isEmpty ? nil : $0 }), axis: .vertical)
                        .lineLimit(3...10).font(Theme.Typography.code)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { Text("ComfyUI") } footer: {
                    Text("Leave the workflow empty for a standard checkpoint workflow. For Flux or your own setup, paste a workflow exported with Save (API Format), with %prompt% where the prompt goes, %seed% for the seed and %image% for the picture to edit.")
                }
            }
            Section {
                Button(testing ? "Making a test image…" : "Make a test image") { Task { await test() } }
                    .disabled(testing)
                if let preview { Image(uiImage: preview).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card)) }
                if let error { ErrorNotice(text: error) }
            }
        }
        .navigationTitle(server.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if server.kind == .comfy { checkpoints = (try? await ImageServers.checkpoints(server)) ?? [] }
        }
        .onDisappear { ImageServers.update(server) }
    }

    private func test() async {
        ImageServers.update(server)
        testing = true; error = nil
        defer { testing = false }
        do {
            let (data, _) = try await ImageServers.generate(server, prompt: "a lighthouse on a cliff at sunset, detailed", size: nil, inputs: [])
            preview = UIImage(data: data)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
