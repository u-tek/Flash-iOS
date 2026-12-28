/*
 * AccountSheets.swift — one service, to connect it: its logo over its colours, then signing in or
 * the two steps of a key. And one account that's connected, to change it.
 */

import SwiftUI
import HubKit

// MARK: - connecting one

struct ServiceSheet: View {
    let brand: Brand
    let done: (Added) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(ProviderStore.self) private var providers
    @State private var isBusy = false
    @State private var wrong: String?
    /// by a key, though there's a way to sign in
    @State private var byKey = false
    @State private var height: CGFloat = 420

    private var signsIn: Bool { brand.id == "chatgpt" || brand.id == "openrouter" }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Space.xl) {
                BrandHead(brand: brand)
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    Text(about).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Theme.Space.s)
                    if signsIn, !byKey {
                        Button { signIn() } label: {
                            ZStack {
                                Text("Sign in with \(brand.name)").opacity(isBusy ? 0 : 1)
                                if isBusy { ProgressView().tint(brand.onWash) }
                            }
                        }
                        .buttonStyle(BrandButtonStyle(brand: brand)).disabled(isBusy)
                        if let wrong { ErrorNotice(text: wrong).padding(.horizontal, Theme.Space.s).transition(TroubleLine.comes) }
                        Button("Use a key") { withAnimation(Theme.Motion.page) { byKey = true; wrong = nil } }.buttonStyle(.wideQuiet)
                    } else {
                        AddAccount(service: service, shows: .service, done: done)
                    }
                }
                .padding(.horizontal, Theme.Space.xl)
            }
            .padding(.bottom, Theme.Space.xxl)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in withAnimation(Theme.Motion.page) { height = h } }
        }
        .scrollBounceBehavior(.basedOnSize)
        .overlay(alignment: .topTrailing) { CloseOver(brand: brand) { dismiss() } }
        .ignoresSafeArea(.container, edges: .horizontal)
        .presentationDetents([.height(height)])
        .presentationSizing(.fitted)
    }

    /// the preset its key belongs to
    private var service: String {
        switch brand.id { case "chatgpt": "openai"; case "lmstudio", "ollama": "local"; default: brand.id }
    }

    private var about: String {
        switch brand.id {
        case "chatgpt": byKey ? "A key from OpenAI’s platform is paid by use, apart from a ChatGPT plan." : "Uses your ChatGPT Plus or Pro plan. No key needed."
        case "anthropic": "Claude needs a key from Anthropic’s console. A Claude plan only works in Anthropic’s own apps."
        case "openrouter": "One account for nearly every model there is."
        case "huggingface": "Many open models, and downloads of ones that need a sign-in."
        case "lmstudio": "Turn on the server in LM Studio’s developer tab, then type your computer’s address."
        case "ollama": "Ollama has to be open to your network. Type your computer’s address."
        default: "Needs a key from \(brand.name)."
        }
    }

    private func signIn() {
        isBusy = true
        withAnimation(Theme.Motion.quick) { wrong = nil }
        Task {
            defer { isBusy = false }
            do {
                if brand.id == "chatgpt" {
                    let (account, pass) = try await SignIn.shared.chatGPT()
                    done(providers.connect(account, key: pass.access, pass: pass))
                } else {
                    let key = try await SignIn.shared.openRouter()
                    var c = ProviderPreset.all.first { $0.id == brand.id }!.makeConfig()
                    try await ModelLister.refresh(&c, apiKey: key)
                    c.favoriteModels = Array(AddingThings.suggested(c.models).prefix(3))
                    done(providers.connect(c, key: key))
                }
            } catch is CancellationError {
            } catch {
                Feel.tick()
                withAnimation(Theme.Motion.quick) { wrong = error.localizedDescription }
            }
        }
    }
}

extension ProviderStore {
    /// An account that was found or signed in to. The same one again: its key is the new one.
    func connect(_ c: ProviderConfig, key: String?, pass: SigningIn.Pass? = nil) -> Added {
        if let old = cloudProviders.first(where: { $0.baseURL == c.baseURL && $0.kind == c.kind && $0.isPlan == c.isPlan }) {
            let was = apiKey(old.id), before = PassKeeper.pass(old.id)
            var n = old
            n.models = c.models; n.imageInput = c.imageInput; n.service = c.service
            n.favoriteModels += c.favoriteModels.filter { !old.favoriteModels.contains($0) }
            update(n)
            setAPIKey(key, for: old.id)
            if let pass { PassKeeper.keep(pass, for: old.id) }
            return Added(name: old.name, row: "account.\(old.id.uuidString)", words: "\(old.name) updated") { [self] in
                update(old); setAPIKey(was, for: old.id)
                if pass != nil { PassKeeper.keep(before, for: old.id) }
            }
        }
        let before = defaultModel
        if let pass { PassKeeper.keep(pass, for: c.id) }
        add(c, apiKey: key)
        if c.service == "huggingface", Keychain.get(HuggingFace.tokenAccount) == nil { Keychain.set(key, for: HuggingFace.tokenAccount) }
        return Added(name: c.name, row: "account.\(c.id.uuidString)", words: "\(c.name) connected") { [self] in
            remove(c.id)
            if defaultModel == nil { defaultModel = before }
        }
    }
}

// MARK: - one that's connected

struct AccountSheet: View {
    let id: UUID
    let health: AccountsPage.Health?
    @Environment(\.dismiss) private var dismiss
    @Environment(ProviderStore.self) private var providers
    @State private var models = false
    @State private var isBusy = false
    @State private var wrong: String?

    var body: some View {
        if let a = providers.provider(id) {
            let brand = Brand.of(a.knownService)
            ScrollView {
                VStack(spacing: Theme.Space.xl) {
                    BrandHead(brand: brand, name: a.name)
                    VStack(alignment: .leading, spacing: Theme.Space.l) {
                        if a.isPlan, health == .refused, let brand {
                            Button { again(a) } label: { ZStack { Text("Sign in again").opacity(isBusy ? 0 : 1); if isBusy { ProgressView().tint(brand.onWash) } } }
                                .buttonStyle(BrandButtonStyle(brand: brand)).disabled(isBusy)
                        }
                        if let wrong { ErrorNotice(text: wrong).padding(.horizontal, Theme.Space.s) }
                        RowGroup { AccountRows(account: a, models: { models = true }, removed: { dismiss() }) }
                    }
                    .padding(.horizontal, Theme.Space.xl)
                }
                .padding(.bottom, Theme.Space.xxl)
            }
            .overlay(alignment: .topTrailing) { CloseOver(brand: brand) { dismiss() } }
            .screenBackground()
            .sheet(isPresented: $models) { SettingsSheet { AccountModels(id: id) } }
            .presentationDetents([.large])
        }
    }

    private func again(_ a: ProviderConfig) {
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let (new, pass) = try await SignIn.shared.chatGPT()
                _ = providers.connect(new, key: pass.access, pass: pass)
                Feel.done()
                dismiss()
            } catch is CancellationError {
            } catch { withAnimation(Theme.Motion.quick) { wrong = error.localizedDescription } }
        }
    }
}

// MARK: - what they share

/// The top of the sheet: the service's colours, its logo and its name.
struct BrandHead: View {
    let brand: Brand?
    var name: String? = nil

    var body: some View {
        VStack(spacing: Theme.Space.l) {
            if let brand { BrandMark(brand: brand, size: 56) } else { Image(systemName: "server.rack").font(.system(size: 40)) }
            Text(name ?? brand?.name ?? "").font(Theme.Typography.pageTitle)
        }
        .foregroundStyle(brand?.onWash ?? Theme.Palette.text)
        .frame(maxWidth: .infinity)
        .padding(.top, Theme.Space.xxxl + Theme.Space.s).padding(.bottom, Theme.Space.xxl + Theme.Space.s)
        .background { if let brand { brand.wash } else { Theme.Palette.surface } }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// The cross over those colours.
private struct CloseOver: View {
    let brand: Brand?
    let act: () -> Void

    var body: some View {
        let ink = brand?.onWash ?? Theme.Palette.text
        Button(action: act) {
            Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(ink)
                .frame(width: 32, height: 32).background(ink.opacity(0.16), in: Circle())
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Circle())
        }
        .buttonStyle(.press)
        .padding(Theme.Space.m)
        .accessibilityLabel("Close")
    }
}

/// The one button that goes to the service, in its colours.
struct BrandButtonStyle: ButtonStyle {
    let brand: Brand
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typography.rowTitle.weight(.semibold)).foregroundStyle(brand.onWash)
            .frame(maxWidth: .infinity).frame(height: 54)
            .background(brand.wash, in: Pill())
            .opacity(configuration.isPressed ? 0.82 : 1)
            .contentShape(Pill())
    }
}
