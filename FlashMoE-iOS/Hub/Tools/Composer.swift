/*
 * Composer.swift — iOS's own text and email sheets, filled in, over whatever is on screen.
 * Waits until the user sends or closes it and says which.
 */

import HubKit
import MessageUI
import UIKit

@MainActor
final class Composer: NSObject, MFMessageComposeViewControllerDelegate, MFMailComposeViewControllerDelegate {
    enum Outcome: Sendable {
        case sent, saved, cancelled
        /// Opened in another mail app, which doesn't say what happens next.
        case handedOver
        case failed(String)
    }

    private static var current: Composer?   // kept while its sheet is up
    private var sheet: UIViewController?
    private var waiting: CheckedContinuation<Outcome, Never>?

    static var canText: Bool { MFMessageComposeViewController.canSendText() }

    static func text(to: [String], body: String) async -> Outcome {
        guard canText else { return .failed("This phone can't send texts.") }
        let c = Composer(), v = MFMessageComposeViewController()
        v.messageComposeDelegate = c
        v.recipients = to
        v.body = body
        return note(await c.show(v), "Messages", to, body)
    }

    static func email(to: [String], cc: [String], subject: String, body: String) async -> Outcome {
        guard MFMailComposeViewController.canSendMail() else {
            // no account in Apple's Mail: the user's own mail app, if there is one
            if let url = MailLink.url(to: to, cc: cc, subject: subject, body: body), await UIApplication.shared.open(url) { return note(.handedOver, "Mail", to + cc, subject + "\n\n" + body) }
            return .failed("No mail app on this phone could open the draft.")
        }
        let c = Composer(), v = MFMailComposeViewController()
        v.mailComposeDelegate = c
        v.setToRecipients(to)
        v.setCcRecipients(cc)
        v.setSubject(subject)
        v.setMessageBody(body, isHTML: false)
        return note(await c.show(v), "Mail", to + cc, subject + "\n\n" + body)
    }

    /// For the outbox: what the draft said. The sheet doesn't tell what the user changed in it.
    private static func note(_ o: Outcome, _ app: String, _ to: [String], _ words: String) -> Outcome {
        switch o {
        case .sent, .handedOver: try? SentLog.shared.leaves(.message, to: "", name: app) { [SentPart(.address, to.joined(separator: ", ")), SentPart(.you, words)] }
        case .saved, .cancelled, .failed: break
        }
        return o
    }

    private func show(_ v: UIViewController) async -> Outcome {
        guard Self.current == nil else { return .failed("Another draft is still open.") }
        guard let top = Self.top else { return .failed("The app has to be open on screen to show the draft.") }
        v.isModalInPresentation = true   // closed with its own buttons, which report back; a swipe might not
        Self.current = self
        sheet = v
        return await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                waiting = c
                if Task.isCancelled { finish(.cancelled); return }
                top.present(v, animated: true)
                Task { @MainActor [weak self] in   // iOS turns a sheet down silently while another is on its way in or out
                    try? await Task.sleep(for: .seconds(2))
                    if let self, self.sheet?.presentingViewController == nil { self.finish(.failed("The draft couldn't be shown.")) }
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.cancelled) }
        }
    }

    /// Takes the sheet away first, so that the next one can come up.
    private func finish(_ o: Outcome) {
        guard let c = waiting else { return }
        waiting = nil
        let done = { Self.current = nil; c.resume(returning: o) }
        if let s = sheet, s.presentingViewController != nil { s.dismiss(animated: true, completion: done) } else { done() }
        sheet = nil
    }

    private static var top: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        // inactive for a moment after a permission question closes
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first { $0.activationState == .foregroundInactive }
        guard var v = (scene?.keyWindow ?? scene?.windows.first { $0.rootViewController != nil })?.rootViewController else { return nil }
        while let next = v.presentedViewController, !next.isBeingDismissed { v = next }
        return v
    }

    nonisolated func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
        MainActor.assumeIsolated {
            switch result {
            case .sent: finish(.sent)
            case .failed: finish(.failed("Messages couldn't send it."))
            default: finish(.cancelled)
            }
        }
    }

    nonisolated func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
        let why = error?.localizedDescription
        MainActor.assumeIsolated {
            switch result {
            case .sent: finish(.sent)
            case .saved: finish(.saved)
            case .failed: finish(.failed("Mail couldn't send it\(why.map { ": \($0)" } ?? ".")"))
            default: finish(.cancelled)
            }
        }
    }
}
