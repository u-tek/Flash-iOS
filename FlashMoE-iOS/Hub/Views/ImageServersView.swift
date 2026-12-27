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
                NavigationLink { SSHHostEditor(host: nil) } label: { Label("Add a computer", systemImage: "plus") }
            }
            ForEach(servers) { s in
                NavigationLink { ImageServerEditor(server: s) } label: {
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(s.name)
                        Text("\(s.kindName) · \(s.baseURL)").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                    }
                }
            }
            .onDelete { idx in for i in idx { ImageServers.remove(servers[i].id) }; servers = ImageServers.all }
        }
        .settingsPage()
        .navigationTitle("Picture servers")
        .navigationBarTitleDisplayMode(.inline)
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
            SettingsGroup {
                TextField("Name", text: $server.name)
                TextField("Address", text: $server.baseURL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            }
            SettingsGroup(title: "New images") {
                Stepper("Width \(server.width)", value: $server.width, in: 256...2048, step: 64)
                Stepper("Height \(server.height)", value: $server.height, in: 256...2048, step: 64)
                Stepper("Steps \(server.steps)", value: $server.steps, in: 1...100)
            }
            SettingsGroup(title: "Edits") {
                VStack(alignment: .leading) {
                    Text("Edit strength \(Int((server.editStrength * 100).rounded()))%")
                    Slider(value: $server.editStrength, in: 0.1...1)
                }
            }
            if server.kind == .comfy {
                SettingsGroup(title: "ComfyUI") {
                    Picker("Checkpoint", selection: Binding(get: { server.checkpoint ?? "" }, set: { server.checkpoint = $0.isEmpty ? nil : $0 })) {
                        Text("First one").tag("")
                        ForEach(checkpoints, id: \.self) { Text($0).tag($0) }
                    }
                    TextField("ComfyUI workflow JSON, with %prompt%", text: Binding(get: { server.workflow ?? "" }, set: { server.workflow = $0.isEmpty ? nil : $0 }), axis: .vertical)
                        .lineLimit(3...10).font(Theme.Typography.code)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            SettingsGroup {
                Button(testing ? "Making a test image…" : "Make a test image") { Task { await test() } }
                    .disabled(testing)
                if let preview { Image(uiImage: preview).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card)) }
                if let error { ErrorNotice(text: error) }
            }
        }
        .settingsPage()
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
