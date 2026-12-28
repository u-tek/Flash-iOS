/*
 * NoticeDesk.swift — notifications that can be answered where they are: a yes or no to what the
 * AI asks, and a reply to a companion. The same yes comes from the Home Screen widget.
 *
 * iOS starts the app in the background for these, for up to half a minute, and without the GPU:
 * the PC or a cloud model answers right away, a model on the phone when the app is next opened.
 */

import HubKit
import ImageIO
import UIKit
import UserNotifications

@MainActor
enum NoticeDesk {
    private enum Act { static let yes = "yes", no = "no", reply = "reply" }
    private static let companion = "companion", question = "question"

    /// Once, while the app launches.
    static func start() {
        var all = Set(ApprovalNotice.verbs.map { verb in
            UNNotificationCategory(identifier: ApprovalNotice.category(verb), actions: [
                UNNotificationAction(identifier: Act.yes, title: verb, options: [.authenticationRequired]),
                UNNotificationAction(identifier: Act.no, title: "Not now", options: []),
            ], intentIdentifiers: [], options: [])
        })
        all.insert(UNNotificationCategory(identifier: companion, actions: [
            UNTextInputNotificationAction(identifier: Act.reply, title: "Reply", options: [], textInputButtonTitle: "Send", textInputPlaceholder: "Message"),
        ], intentIdentifiers: [], options: []))
        all.formUnion(PCHelp.categories)
        all.insert(LooseEndDesk.category)
        UNUserNotificationCenter.current().setNotificationCategories(all)
        ApproveIntent.approve = { id in await answer(id, yes: true) }
        StopIntent.stop = { stop() }
    }

    /// Something on a notification was tapped, or the notification itself.
    static func tapped(_ action: String, text: String?, chat: UUID?, asked: String?) async {
        switch action {
        case Act.yes, Act.no:
            if let asked { await answer(asked, yes: action == Act.yes, chat: chat) }
        case Act.reply:
            if let chat, let text { await reply(text, in: chat) }
        case UNNotificationDismissActionIdentifier: break
        default:
            if let chat { HubServices.shared.router.pending = .chat(chat) }
        }
    }

    /// A banner says nothing new about the chat that's on screen.
    static func isOnScreen(_ chat: UUID?) -> Bool {
        guard let chat else { return false }
        let hub = HubServices.shared
        switch hub.router.path.last {
        case .chat(let id): return id == chat
        case .companion(let id): return hub.store.chat(with: id)?.id == chat
        default: return false
        }
    }

    // MARK: a yes or no

    /// The question that waits now. Only an answer to this very one counts.
    private(set) static var asking: (id: String, chat: UUID)?

    static func asks(in chat: UUID?) { asking = chat.map { (UUID().uuidString, $0) } }

    /// It's on screen in the app now, or it has to be asked outside.
    static func show() {
        guard asking != nil else { return }
        if UIApplication.shared.applicationState != .active { post() }
        WidgetShelf.shared.leave()
    }

    /// It was answered, or what asked was stopped.
    static func settled() {
        guard asking != nil else { return }
        asking = nil
        hide()
        WidgetShelf.shared.leave()
    }

    /// The app is in front: it asks there.
    static func hide() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [question])
    }

    private static func post() {
        let hub = HubServices.shared
        guard let a = asking, let call = hub.runner.approvalRequest else { return }
        let n = ApprovalNotice(chat: hub.store.conversation(a.chat)?.title ?? "Flash-MoE", status: hub.runner.tools.statusText(for: call), arguments: call.argumentsJSON)
        let c = UNMutableNotificationContent()
        c.title = n.title
        c.subtitle = n.question
        c.body = n.body
        c.sound = .default
        c.categoryIdentifier = n.category
        c.userInfo = ["conversation": a.chat.uuidString, "asked": a.id]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: question, content: c, trigger: nil))
    }

    private static func answer(_ id: String, yes: Bool, chat: UUID? = nil) async {
        let runner = HubServices.shared.runner
        guard let a = asking, a.id == id, runner.approvalRequest != nil else {
            // the app was closed in between, and what asked went with it
            if yes, let chat {
                let c = UNMutableNotificationContent()
                c.title = HubServices.shared.store.conversation(chat)?.title ?? "Flash-MoE"
                c.body = "This wasn't done: the app was closed in between. Ask again in the chat."
                c.userInfo = ["conversation": chat.uuidString]
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: question, content: c, trigger: nil))
            }
            WidgetShelf.shared.correct()
            return
        }
        DiagnosticsCenter.shared.log("answered outside the app: \(yes ? "yes" : "no")")
        let time = BackgroundRun.moreTime("approved")
        runner.answerApproval(yes)
        await quiet(runner)
        time()
    }

    /// Until what was started is done, or iOS wants the app to rest again.
    private static func quiet(_ runner: ChatRunner) async {
        for _ in 0..<50 {
            try? await Task.sleep(for: .milliseconds(500))
            if !runner.isRunning || runner.approvalRequest != nil { return }
        }
    }

    // MARK: writing back

    private static func reply(_ text: String, in chat: UUID) async {
        let hub = HubServices.shared, words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, let conv = hub.store.conversation(chat) else { return }
        let time = BackgroundRun.moreTime("reply")
        defer { time() }
        if conv.companionId != nil { CompanionLife.shared.arrive() }   // what this answers comes first in the chat
        let model = Seal.model(of: conv)
        var can = model != nil && model?.providerId != ProviderStore.onDeviceId
        if can, PCLink.shared.runs(model) { can = await PCLink.shared.ready() }
        if can || UIApplication.shared.applicationState == .active || hub.runner.activeConversation == chat {
            hub.runner.submit(words, attachments: [], mode: .chat, in: chat)
            await quiet(hub.runner)
        } else {
            hub.store.update(chat) { $0.messages.append(.user(words)) }
            if let c = conv.companionId { CompanionLife.shared.userWrote(to: c) }
            LeftOff.shared.owes(chat, model: model)
            hub.store.flush()
        }
        DiagnosticsCenter.shared.log("written from a notification: \(can ? "sent" : "waits for the app")")
    }

    /// A message from a companion, with a box to answer in and their face, or the photo they sent.
    static func message(from c: Companion, _ text: String, chat: UUID, photo: Attachment? = nil) -> UNMutableNotificationContent {
        let n = UNMutableNotificationContent()
        n.title = c.name
        n.body = text
        n.sound = .default
        n.threadIdentifier = "companion-\(c.id)"
        n.categoryIdentifier = companion
        n.userInfo = ["conversation": chat.uuidString]
        if let a = photo.flatMap({ picture(AttachmentStore.url($0)) }) ?? face(c) { n.attachments = [a] }
        return n
    }

    /// iOS moves the file it's given, so it gets a copy.
    private static func picture(_ file: URL) -> UNNotificationAttachment? {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(file.pathExtension)")
        guard (try? FileManager.default.copyItem(at: file, to: copy)) != nil else { return nil }
        return try? UNNotificationAttachment(identifier: "picture", url: copy)
    }

    private static func face(_ c: Companion) -> UNNotificationAttachment? {
        guard let name = c.face else { return nil }
        let small = FileManager.default.temporaryDirectory.appendingPathComponent("face-\(name).jpg")
        if !FileManager.default.fileExists(atPath: small.path) {
            guard let d = SmallPicture.jpeg(CompanionStore.file(face: name), side: 240), (try? d.write(to: small)) != nil else { return nil }
        }
        return picture(small)
    }

    // MARK: stopping

    /// What the Live Activity shows: the reply, the search, or the download.
    private static func stop() {
        let hub = HubServices.shared
        if hub.runner.isRunning { hub.runner.stop() }
        else if let s = hub.router.answers.values.first(where: \.isRunning) { s.stop() }
        else { DownloadManager.shared.pauseDownload() }
        LiveStatus.shared.putAway()
    }
}

/// A file's picture, small, for a notification or a widget.
enum SmallPicture {
    static func jpeg(_ file: URL, side: Int) -> Data? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                          kCGImageSourceCreateThumbnailWithTransform: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary) else { return nil }
        return UIImage(cgImage: small).jpegData(compressionQuality: 0.78)
    }
}
