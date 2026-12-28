/*
 * PCHelp.swift — what Claude Code on the PC asks this phone for (HubKit/PCAsk.swift): a photo, the
 * calendar, a contact, the clipboard, an answer. It's a card over whatever is open, or a
 * notification with the same buttons while the app isn't in front.
 *
 * Nothing goes there without a yes here. Only reading the calendar can be allowed for good, for one
 * program and so many days ahead. The PC waits five minutes, and says so when it stops waiting.
 */

import EventKit
import Foundation
import HubKit
import Observation
import PhotosUI
import SwiftUI
import UIKit
import UserNotifications

@MainActor @Observable
final class PCHelp {
    static let shared = PCHelp()

    /// What waits for the user, the first one on the card.
    private(set) var waiting: [PCAsk] = []
    /// What may be read without asking.
    private(set) var always: [PCAsk.Always] = []
    private(set) var isSending = false
    private(set) var problem: String?
    /// Several contacts fit: the user picks which one is sent.
    private(set) var people: [AddressBook.Person] = []

    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var ends: Task<Void, Never>?
    @ObservationIgnored private var posted: Set<String> = []
    /// Entries that are in the calendar already, though the PC hasn't heard so yet.
    @ObservationIgnored private var added: [String: String] = [:]

    private static let alwaysKey = "pc.asks.always"

    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.alwaysKey), let a = try? JSONDecoder().decode([PCAsk.Always].self, from: d) { always = a }
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.show() }
        }
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.show() }
        }
    }

    // MARK: what arrives

    private struct Left: Decodable { var left: Int }

    /// The PC asks for something, or doesn't wait for it any more.
    func arrived(_ i: PCMail.Item) async {
        guard i.kind == "ask" else { drop(i.job); return }
        guard var a = i.ask, !waiting.contains(where: { $0.id == i.job }) else { return }
        a.id = i.job
        // it hears that somebody is asked, and says how long it waits: its clock may be another one
        if let r = try? await PCLink.shared.call("POST", "pc/asks/\(a.id)/seen") {
            guard r.code == 200 else { return }
            if let left = try? JSONDecoder().decode(Left.self, from: r.data).left { a.until = Date().addingTimeInterval(TimeInterval(left)) }
        }
        guard !a.isOver() else { return }
        DiagnosticsCenter.shared.log("pc asks: \(a.kind.rawValue)")
        if a.kind == .unknown {
            _ = try? await send(.no("The app on the phone is too old for that."), for: a)
            return
        }
        if a.isAllowed(by: always), EKEventStore.authorizationStatus(for: .event) == .fullAccess, let text = try? await Self.days(a) {
            if (try? await send(.yes(text), for: a)) == true, isInFront { AskStage.shared.say("\(a.from) read your calendar") }
            return
        }
        waiting.append(a)
        show()
    }

    /// Unpaired.
    func clear() {
        for a in waiting { hide(a.id) }
        waiting = []; people = []; added = [:]; posted = []; problem = nil
        always = []
        UserDefaults.standard.removeObject(forKey: Self.alwaysKey)
        close()
    }

    func forget(_ a: PCAsk.Always) {
        always.removeAll { $0 == a }
        keep()
    }

    private func keep() { UserDefaults.standard.set(try? JSONEncoder().encode(always), forKey: Self.alwaysKey) }

    private func drop(_ id: String) {
        if waiting.first?.id == id { problem = nil; people = [] }
        waiting.removeAll { $0.id == id }
        added[id] = nil
        hide(id)
        if waiting.isEmpty { close() }
    }

    // MARK: the card, or a notification

    private var isInFront: Bool { UIApplication.shared.applicationState == .active }

    private func show() {
        for a in waiting where a.isOver() { drop(a.id) }
        guard !waiting.isEmpty else { return }
        if isInFront {
            for a in waiting { hide(a.id) }
            open()
        } else if UIApplication.shared.applicationState == .background {
            for a in waiting where posted.insert(a.id).inserted { post(a) }
        }
        watch()
    }

    /// Takes away what nobody waits for any more.
    private func watch() {
        ends?.cancel()
        guard let first = waiting.map(\.until).min() else { return }
        ends = Task {
            try? await Task.sleep(for: .seconds(max(0.5, first.timeIntervalSinceNow + 0.5)))
            guard !Task.isCancelled else { return }
            for a in waiting where a.isOver() { drop(a.id) }
            watch()
        }
    }

    /// Over everything, sheets too.
    private func open() {
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let top = UIWindow(windowScene: scene)
        top.windowLevel = .normal + 1
        top.backgroundColor = .clear
        let host = UIHostingController(rootView: Themed { PCAskCover() })
        host.view.backgroundColor = .clear
        top.rootViewController = host
        top.makeKeyAndVisible()
        window = top
    }

    private func close() {
        ends?.cancel(); ends = nil
        guard let w = window else { return }
        window = nil
        Task { try? await Task.sleep(for: .seconds(0.35)); w.isHidden = true }
    }

    // MARK: the user's word

    func no(_ a: PCAsk) async {
        guard !isSending else { return }
        isSending = true; problem = nil
        defer { isSending = false }
        do { try await send(.no(), for: a) } catch { drop(a.id) }   // it hears nothing, and that's a no too
    }

    /// `always`: and from now on without asking.
    func yes(_ a: PCAsk, photo: UIImage? = nil, text: String? = nil, person: AddressBook.Person? = nil, always new: PCAsk.Always? = nil) async {
        guard !isSending else { return }
        isSending = true; problem = nil
        defer { isSending = false }
        do {
            guard let given = try await make(a, photo: photo, text: text, person: person) else { return }
            if let new { always = PCAsk.adding(new, to: always); keep() }
            try await send(given, for: a)
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    /// Nil: the user has to pick first.
    private func make(_ a: PCAsk, photo: UIImage?, text: String?, person: AddressBook.Person?) async throws -> PCAsk.Answer? {
        switch a.kind {
        case .photo:
            guard let photo, let d = Self.small(photo) else { throw ProviderError("That photo couldn't be read.") }
            return .photo(d)
        case .calendar:
            return .yes(try await Self.days(a))
        case .add:
            if let done = added[a.id] { return .yes(done) }
            guard try await PCLink.shared.call("POST", "pc/asks/\(a.id)/seen").code == 200 else { return .yes("") }   // too late: sending it says so
            let entry: JSONValue = ["title": .string(a.title), "start": .string(a.start), "minutes": .number(Double(a.minutes)), "location": .string(a.place), "notes": .string(a.notes)]
            let out = try await CalendarAddTool().run(entry, context: ToolContext(conversationId: UUID()))
            guard !out.isError else { throw ProviderError(out.text) }
            added[a.id] = out.text
            return .yes(out.text)
        case .contact:
            if let person { return .yes(Self.words(person)) }
            try await AddressBook.access()
            let who = a.what
            let found = try await Task.detached { try AddressBook.find(who) }.value
            if found.count > 1 { people = Array(found.prefix(8)); return nil }
            return .yes(found.first.map(Self.words) ?? "No contact matches “\(who)”." + AddressBook.limits)
        case .clipboard:
            guard let t = UIPasteboard.general.string, !t.isEmpty else { return .yes("There's no text on the clipboard.") }
            return .yes(String(t.prefix(20_000)))
        case .question:
            guard let text, !text.isEmpty else { throw ProviderError("Write an answer first.") }
            return .yes(String(text.prefix(4000)))
        case .unknown:
            return .no()
        }
    }

    /// True once the PC has it. When it doesn't wait any more, that's said, and the card goes.
    @discardableResult
    private func send(_ given: PCAsk.Answer, for a: PCAsk) async throws -> Bool {
        let r = try await PCLink.shared.call("POST", "pc/asks/\(a.id)", try JSONEncoder().encode(given), within: 40,
                                             noted: given.yes ? .computer : nil, name: a.from, files: given.picture.map { [$0.count: "Photo.jpg"] } ?? [:])
        switch r.code {
        case 200:
            drop(a.id)
            return true
        case 410:
            drop(a.id)
            if given.yes { late(a) }
            return false
        default: throw ProviderError("Your PC answered with an error.")
        }
    }

    private func late(_ a: PCAsk) {
        let words = "\(a.from) isn't waiting for that any more."
        if isInFront { AskStage.shared.say(words); return }
        let c = UNMutableNotificationContent()
        c.title = a.headline
        c.body = words
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notice(a.id), content: c, trigger: nil))
    }

    // MARK: what is sent

    /// Titles, times and places on these days. Notes stay here.
    nonisolated private static func days(_ a: PCAsk) async throws -> String {
        try await PersonalData.calendarAccess()
        let cal = Calendar.current
        guard let from = a.firstDay(calendar: cal), let last = a.lastDay(calendar: cal), let end = cal.date(byAdding: .day, value: 1, to: last) else { throw ProviderError("That isn't a day.") }
        let s = PersonalData.store
        let events = s.events(matching: s.predicateForEvents(withStart: from, end: end, calendars: nil)).sorted { $0.startDate < $1.startDate }
        guard !events.isEmpty else { return "Nothing is in the calendar then." }
        return events.prefix(200).map { e in PCAsk.line(e.title ?? "", from: e.startDate, to: e.endDate, allDay: e.isAllDay, place: e.location) }.joined(separator: "\n")
    }

    nonisolated private static func words(_ p: AddressBook.Person) -> String {
        ([p.name + (p.company.map { " (\($0))" } ?? "")] + p.phones.map { "\($0.label): \($0.number)" } + p.emails.map { "\($0.label): \($0.address)" }).joined(separator: "\n")
    }

    /// Drawn again, 1600 points at most: where and when it was taken stays here.
    private static func small(_ photo: UIImage) -> Data? {
        let k = min(1, 1600 / max(photo.size.width, photo.size.height, 1))
        let size = CGSize(width: max(1, floor(photo.size.width * k)), height: max(1, floor(photo.size.height * k)))
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in photo.draw(in: CGRect(origin: .zero, size: size)) }.jpegData(compressionQuality: 0.8)
    }

    // MARK: notifications

    private enum Act { static let yes = "yes", no = "no", answer = "answer" }
    private static func notice(_ id: String) -> String { "pc.ask.\(id)" }

    /// `here`: answered where it is. The others open the app: only there can a photo be taken, the
    /// clipboard be read, or iOS ask for something the first time.
    private enum Verb: String, CaseIterable {
        case share = "Share", add = "Add", photo = "Choose a photo", answer = "Answer"
        func category(here: Bool) -> String { "pc.\(self).\(here ? "here" : "app")" }
    }

    /// For NoticeDesk, which registers them all at once.
    static var categories: Set<UNNotificationCategory> {
        let no = UNNotificationAction(identifier: Act.no, title: "Not now", options: [])
        var all = Set<UNNotificationCategory>()
        for v in Verb.allCases {
            for here in [true, false] {
                let yes: UNNotificationAction = v == .answer
                    ? UNTextInputNotificationAction(identifier: Act.answer, title: v.rawValue, options: [.authenticationRequired], textInputButtonTitle: "Send", textInputPlaceholder: "Answer")
                    : UNNotificationAction(identifier: Act.yes, title: v.rawValue, options: here ? [.authenticationRequired] : [.foreground])
                all.insert(UNNotificationCategory(identifier: v.category(here: here), actions: [yes, no], intentIdentifiers: [], options: []))
            }
        }
        return all
    }

    private static func category(_ a: PCAsk) -> String {
        let reads = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        switch a.kind {
        case .photo: return Verb.photo.category(here: false)
        case .calendar: return Verb.share.category(here: reads)
        case .add: return Verb.add.category(here: reads)
        case .question: return Verb.answer.category(here: true)
        case .contact, .clipboard, .unknown: return Verb.share.category(here: false)
        }
    }

    private func post(_ a: PCAsk, problem: String? = nil) {
        guard let d = try? JSONEncoder().encode(a) else { return }
        let c = UNMutableNotificationContent()
        c.title = a.headline
        c.subtitle = problem ?? a.whereFrom(PCLink.shared.pc?.name ?? "PC")
        c.body = a.lines().joined(separator: "\n")
        c.sound = .default
        c.categoryIdentifier = Self.category(a)
        c.userInfo = ["pcAsk": a.id, "ask": String(decoding: d, as: UTF8.self)]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notice(a.id), content: c, trigger: nil))
    }

    private func hide(_ id: String) {
        posted.remove(id)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.notice(id)])
    }

    /// One of its buttons, or the notification itself. The app may have been closed since it was shown.
    func tapped(_ action: String, id: String, ask: String, text: String?) async {
        guard action != UNNotificationDismissActionIdentifier, var a = try? JSONDecoder().decode(PCAsk.self, from: Data(ask.utf8)) else { return }
        a.id = id
        let time = BackgroundRun.moreTime("pc")
        defer { time() }
        if action == Act.no {
            await no(a)
            return
        }
        guard !a.isOver() else { late(a); return }
        if !waiting.contains(where: { $0.id == id }) { waiting.insert(a, at: 0) }
        posted.insert(id)   // it was there already
        if action == Act.answer {
            await yes(a, text: text?.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            let here = action == Act.yes && Self.category(a).hasSuffix(".here")
            if !here {
                for _ in 0..<20 where !isInFront { try? await Task.sleep(for: .milliseconds(250)) }
                bringUp(id)
                show()
            }
            if action == Act.yes, a.kind != .photo { await yes(a) }
        }
        // it didn't get there: it's asked again, with why
        if let problem, !isInFront, let still = waiting.first(where: { $0.id == id }) { post(still, problem: problem) }
    }

    /// The one that was tapped is on the card.
    private func bringUp(_ id: String) {
        guard let i = waiting.firstIndex(where: { $0.id == id }), i > 0 else { return }
        waiting.insert(waiting.remove(at: i), at: 0)
    }
}

// MARK: - The card

/// The card at the foot of the screen, over the page that's dimmed.
private struct PCAskCover: View {
    @State private var help = PCHelp.shared
    @State private var isUp = false

    var body: some View {
        let ask = isUp ? help.waiting.first : nil
        ZStack(alignment: .bottom) {
            Color.black.opacity(ask == nil ? 0 : 0.34)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            if let ask {
                PCAskCard(ask: ask, help: help)
                    .id(ask.id)
                    .padding(.horizontal, Theme.Space.l).padding(.bottom, Theme.Space.l)
                    .readableOffFold(margin: Theme.Space.l)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(Theme.Motion.pop, value: ask?.id)
        .onAppear { isUp = true }
    }
}

/// For the buttons of a card that comes up by itself: a tap that was meant for what lay there
/// before isn't a yes.
struct NotAtOnce: ViewModifier {
    @State private var isReady = false

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(isReady)
            .task {
                try? await Task.sleep(for: .seconds(0.6))
                isReady = true
            }
    }
}

/// Who asks for what, and yes or no.
private struct PCAskCard: View {
    let ask: PCAsk
    let help: PCHelp
    @State private var words = ""
    @State private var camera = false
    @State private var library = false
    @State private var photos: [PhotosPickerItem] = []

    var body: some View {
        let card = VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(ask.headline).font(Theme.Typography.rowTitle.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(ask.whereFrom(PCLink.shared.pc?.name ?? "PC")).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            asked
            if let p = help.problem { ErrorNotice(text: p) }
            answers.disabled(help.isSending).modifier(NotAtOnce()).padding(.top, Theme.Space.s)
        }
        card
            .padding(Theme.Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassPane(Theme.Radius.askBox)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .onAppear { Feel.notch() }
            .animation(Theme.Motion.quick, value: help.problem)
            .animation(Theme.Motion.quick, value: help.people.count)
            .fullScreenCover(isPresented: $camera) { CameraPicker { taken($0) }.ignoresSafeArea() }
            .photosPicker(isPresented: $library, selection: $photos, maxSelectionCount: 1, matching: .images)
            .onChange(of: photos) { _, new in picked(new) }
    }

    /// Every word of it: what's asked for, and why.
    @ViewBuilder private var asked: some View {
        let text = ask.lines().joined(separator: "\n")
        if !text.isEmpty {
            if text.count < 300 { details(text).fixedSize(horizontal: false, vertical: true) }
            else { ScrollView { details(text) }.frame(height: 180) }
        }
    }

    private func details(_ t: String) -> some View {
        Text(verbatim: t).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var answers: some View {
        if ask.kind == .photo {
            HStack(spacing: Theme.Space.s + 2) {
                Button("Camera") { camera = true }.buttonStyle(.wideMain)
                Button("Photos") { library = true }.buttonStyle(.wideQuiet)
                notNow
            }
        } else if ask.kind == .question {
            question
        } else if !help.people.isEmpty {
            VStack(spacing: Theme.Space.s) {
                ForEach(Array(help.people.enumerated()), id: \.offset) { _, p in
                    Button(p.name + (p.company.map { " · \($0)" } ?? "")) { yes(person: p) }.buttonStyle(.wideQuiet)
                }
                HStack { Spacer(minLength: 0); notNow }
            }
        } else {
            VStack(spacing: Theme.Space.s + 2) {
                HStack(spacing: Theme.Space.s + 2) {
                    Button(ask.kind == .add ? "Add" : "Share") { yes() }.buttonStyle(.wideMain)
                    notNow
                }
                if let a = ask.always() {
                    Button("Always share \(a.word.prefix(1).lowercased() + a.word.dropFirst())") { yes(always: a) }.buttonStyle(.wideQuiet)
                }
            }
        }
    }

    private var question: some View {
        VStack(spacing: Theme.Space.s + 2) {
            ForEach(ask.choices, id: \.self) { c in
                Button(c) { yes(text: c) }.buttonStyle(.wideQuiet)
            }
            TextField("Answer", text: $words, axis: .vertical).lineLimit(1...4).fieldStyle()
            HStack(spacing: Theme.Space.s + 2) {
                Button("Send") { yes(text: said) }.buttonStyle(.wideMain).disabled(said.isEmpty)
                notNow
            }
        }
    }

    private var said: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var notNow: some View { Button("Not now") { Task { await help.no(ask) } }.buttonStyle(.pillQuiet) }

    private func yes(photo: UIImage? = nil, text: String? = nil, person: AddressBook.Person? = nil, always: PCAsk.Always? = nil) {
        Feel.send()
        Task { await help.yes(ask, photo: photo, text: text, person: person, always: always) }
    }

    private func taken(_ photo: UIImage?) {
        camera = false
        if let photo { yes(photo: photo) }
    }

    private func picked(_ new: [PhotosPickerItem]) {
        guard let one = new.first else { return }
        photos = []
        Task {
            let d = try? await one.loadTransferable(type: Data.self)
            await help.yes(ask, photo: d.flatMap { UIImage(data: $0) })   // without one it says so
        }
    }
}
