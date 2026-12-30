/*
 * AccountsPage.swift — every outside account in one place. Any key can be pasted at the top: it
 * says itself whose it is. Under that what's connected, each a card in its service's colours,
 * then the services there are, like apps on a home screen. A tap opens one: sign in, or get a
 * key and paste it.
 */

import SwiftUI
import HubKit

struct AccountsPage: View {
    @Environment(ProviderStore.self) private var providers
    @Environment(AppRouter.self) private var router
    @State private var sheet: Sheet?
    @State private var adding: AddKind?
    /// how each account answered just now
    @State private var health: [UUID: Health] = [:]
    /// those that answered in the last five minutes aren't asked again
    private static var answered: [UUID: Date] = [:]
    @State private var keys = 0   // a key was saved or taken out
    private let pc = PCLink.shared

    enum Health { case good, refused, away }

    private enum Sheet: Identifiable, Hashable {
        case service(String), account(UUID)
        var id: Self { self }
    }

    private var mine: [ProviderConfig] { providers.cloudProviders.filter { !pc.isPC($0.id) } }

    /// Everything that can still be added, the best known first.
    private var others: [Brand] {
        let have = Set(mine.compactMap(\.knownService))
        return Brand.all.filter { b in ProviderPreset.all.contains { $0.id == b.id } || b.id == "chatgpt" }
            .filter { $0.id != "openai" && !have.contains($0.id) }
    }

    var body: some View {
        SettingsPage(title: SettingEntry.Page.accounts.name) {
            AddAccount(done: done).setting("account.add")
            if !mine.isEmpty { connected.transition(.opacity) }
            tiles(mine.isEmpty ? "Connect" : "Add", others.map { b in Tile(id: b.id, name: b.name, brand: b) { sheet = .service(b.id) } })
            tiles("At home", atHome)
            RowGroup(title: "Other keys") {
                KeyRow(id: "connect.github", name: "GitHub", brand: "github", account: GitHub.tokenAccount, link: GitHub.newTokenURL) { keys += 1 }
                KeyRow(id: "model.token", name: "Hugging Face token", brand: "huggingface", account: HuggingFace.tokenAccount,
                       link: URL(string: "https://huggingface.co/settings/tokens")) { keys += 1 }
                KeyRow(id: "keys.brave", name: "Brave Search", brand: "brave", account: SearchBackend.brave.keyAccount,
                       link: URL(string: "https://api-dashboard.search.brave.com/app/keys")) { keys += 1 }
                KeyRow(id: "keys.tavily", name: "Tavily Search", brand: "tavily", account: SearchBackend.tavily.keyAccount,
                       link: URL(string: "https://app.tavily.com/home")) { keys += 1 }
            }
        }
        .animation(Theme.Motion.pane, value: mine.map(\.id))
        .task(id: mine.map(\.id)) { await look() }
        .adds($adding)
        .sheet(item: $sheet) { s in
            switch s {
            case .service(let id): if let b = Brand.of(id) { ServiceSheet(brand: b, done: done) }
            case .account(let id): AccountSheet(id: id, health: health[id])
            }
        }
        .onChange(of: SettingsDesk.shared.target, initial: true) { _, t in
            if let id = t.flatMap({ $0.hasPrefix("account.") ? UUID(uuidString: String($0.dropFirst(8))) : nil }), health[id] == .refused { sheet = .account(id) }
        }
    }

    // MARK: connected

    private var connected: some View {
        let spent = Dictionary(SpendLedger.shared.byProvider(SpendLedger.shared.entries(in: SpendLedger.monthInterval())).compactMap { g in g.providerId.map { ($0, g.usd) } }, uniquingKeysWith: +)
        return VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text("Connected").font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text).padding(.leading, Theme.Space.s).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Theme.Space.m)], spacing: Theme.Space.m) {
                ForEach(mine) { a in
                    AccountCard(account: a, spent: spent[a.id] ?? 0, health: health[a.id]) { sheet = .account(a.id) }
                        .setting("account.\(a.id.uuidString)")
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .id("account.edit")
        }
    }

    /// Whether every account still answers. Its list of models is new then, too.
    private func look() async {
        await withTaskGroup(of: (UUID, Health).self) { g in
            for a in mine where health[a.id] == nil {
                if let at = Self.answered[a.id], at.timeIntervalSinceNow > -300 { health[a.id] = .good; continue }
                let store = providers
                g.addTask {
                    do {
                        try await Reach.within(12) { try await store.refreshModels(a.id) }
                        return (a.id, .good)
                    } catch { return (a.id, Reach.isRefusal(error) || a.isPlan && error is ProviderError ? .refused : .away) }
                }
            }
            for await (id, h) in g {
                withAnimation(Theme.Motion.quick) { health[id] = h }
                Self.answered[id] = h == .good ? Date() : nil
            }
        }
    }

    private func done(_ a: Added) {
        sheet = nil
        Feel.done()
        if let r = a.row { SettingsDesk.shared.light(r, after: 0.5) }
        AskStage.shared.say(a.words ?? "\(a.name) connected") { a.undo() }
    }

    // MARK: what there is

    private struct Tile: Identifiable {
        let id: String
        let name: String
        var brand: Brand? = nil
        var symbol = ""
        let act: () -> Void
    }

    private var atHome: [Tile] {
        let servers = ["lmstudio", "ollama"].compactMap(Brand.of).map { b in Tile(id: b.id, name: b.name, brand: b) { sheet = .service(b.id) } }
        return servers + [
            Tile(id: "comfyui", name: "ComfyUI", brand: Brand.of("comfyui")) { adding = .pictures },
            Tile(id: "pc", name: pc.pc?.name ?? "Your PC", symbol: "desktopcomputer") { if pc.pc == nil { adding = .pair } else { router.push(.setting(.computers)) } },
            Tile(id: "claudecode", name: "Claude Code", brand: Brand.of("claudecode")) { router.push(.setting(.computers)) },
            Tile(id: "mcp", name: "MCP server", symbol: "puzzlepiece.extension") { adding = .server },
        ]
    }

    private func tiles(_ title: String, _ all: [Tile]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Text(title).font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text).padding(.leading, Theme.Space.s).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: Theme.Space.s)], spacing: Theme.Space.xl) {
                ForEach(all) { t in
                    Button { Feel.tick(); t.act() } label: {
                        VStack(spacing: Theme.Space.s) {
                            if let b = t.brand { BrandIcon(brand: b) } else {
                                Image(systemName: t.symbol).font(.system(size: 24)).foregroundStyle(Theme.Palette.text)
                                    .frame(width: 60, height: 60)
                                    .background(Theme.Palette.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                            }
                            Text(t.name).font(Theme.Typography.label).foregroundStyle(Theme.Palette.text).lineLimit(2, reservesSpace: false).multilineTextAlignment(.center)
                                .frame(maxHeight: .infinity, alignment: .top)
                        }
                        .frame(maxWidth: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                }
            }
        }
    }
}

// MARK: - a card

/// An account, in its service's colours.
struct AccountCard: View {
    let account: ProviderConfig
    let spent: Double
    let health: AccountsPage.Health?
    let open: () -> Void

    var body: some View {
        let brand = Brand.of(account.knownService), shape = RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous)
        let ink = brand?.onWash ?? Theme.Palette.text
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    if let brand { BrandMark(brand: brand, size: 30) } else { Image(systemName: "server.rack").font(.system(size: 24)).foregroundStyle(ink) }
                    Spacer(minLength: 0)
                    if account.isPlan {
                        Text("Plan").font(Theme.Typography.label).foregroundStyle(ink).padding(.horizontal, Theme.Space.m).frame(height: 24).background(ink.opacity(0.18), in: Pill())
                    }
                }
                Spacer(minLength: Theme.Space.m)
                Text(account.name).font(Theme.Typography.heading).foregroundStyle(ink).lineLimit(1)
                Text(line).font(Theme.Typography.meta).foregroundStyle(ink.opacity(0.78)).lineLimit(1).monospacedDigit().contentTransition(.opacity)
            }
            .padding(Theme.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 124)
            .background { if let brand { shape.fill(brand.wash) } else { shape.fill(Theme.Palette.card) } }
            .overlay { shape.strokeBorder(brand == nil ? Theme.Palette.hairline : .white.opacity(0.12), lineWidth: 1) }
            .opacity(account.enabled ? 1 : 0.55)
            .contentShape(shape)
        }
        .buttonStyle(.press)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }

    private var line: String {
        switch health {
        case .refused: return account.isPlan ? "Sign in again" : "Key refused"
        case .away: return "Not reachable"
        default:
            let models = account.models.count == 1 ? "1 model" : "\(account.models.count) models"
            return spent > 0 ? "\(models), \(SpendLedger.money(spent)) this month" : models
        }
    }
}

/// A logo over its service's colours: one with colours of its own gets a white ground.
struct BrandMark: View {
    let brand: Brand
    let size: CGFloat

    var body: some View {
        if brand.isColourful {
            BrandLogo(brand: brand, size: size * 0.72).frame(width: size, height: size)
                .background(.white, in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
        } else {
            BrandLogo(brand: brand, size: size)
        }
    }
}

// MARK: - other keys

private struct KeyRow: View {
    let id: String
    let name: String
    let brand: String
    let account: String
    var link: URL? = nil
    let changed: () -> Void
    private var desk: SettingsDesk { .shared }

    var body: some View {
        let isOpen = desk.open.contains(id)
        VStack(spacing: 0) {
            Button { withAnimation(Theme.Motion.grow) { if isOpen { desk.open.remove(id); changed() } else { desk.open.insert(id) } } } label: {
                HStack(spacing: Theme.Space.l) {
                    if let b = Brand.of(brand) { BrandIcon(brand: b, size: 32) }
                    Text(name).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                    Spacer(minLength: Theme.Space.m)
                    if Keychain.get(account) != nil { Text("Saved").font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary) }
                    RowArrow(down: isOpen)
                }
                .padding(.horizontal, RowSpace.side).frame(minHeight: RowSpace.height).contentShape(Rectangle())
            }
            .buttonStyle(RowStyle())
            if isOpen {
                VStack(alignment: .leading, spacing: 0) {
                    SecretField(prompt: "Key", account: account)
                    if let link {
                        Link(destination: link) { Label("Get a key", systemImage: "arrow.up.right") }
                            .font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.textSecondary)
                            .padding(.leading, RowSpace.side).padding(.bottom, Theme.Space.l)
                    }
                }
                .transition(.opacity.combined(with: .offset(y: -Theme.Space.m)))
            }
        }
        .clipped()
        .setting(id)
    }
}
