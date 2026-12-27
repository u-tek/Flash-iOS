/*
 * ImageServerEditor.swift — one picture server (Stable Diffusion WebUI or ComfyUI on a computer
 * of yours): size, steps, checkpoint and an optional workflow. A sheet over Settings →
 * Connections; servers are added in AddSheet.swift.
 */

import SwiftUI

struct ImageServerEditor: View {
    @State var server: ImageServer
    @Environment(\.dismiss) private var dismiss
    @State private var isGone = false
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
            SettingsGroup { Button("Remove", role: .destructive) { isGone = true; ImageServers.remove(server.id); dismiss() } }
        }
        .settingsPage()
        .navigationTitle(server.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if server.kind == .comfy { checkpoints = (try? await ImageServers.checkpoints(server)) ?? [] }
        }
        .onDisappear { if !isGone { ImageServers.update(server) } }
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
