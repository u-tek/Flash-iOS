#if canImport(UIKit) && !isMacro
/*
 * AppDelegate.swift — Background URL session event handling
 *
 * Required for URLSession background downloads to reconnect
 * when iOS relaunches the app to deliver completed download events.
 */

import UIKit
import UserNotifications

class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        NoticeDesk.start()
        BackgroundWork.shared.start()
        DownloadManager.shared.pumpQueue()
        DownloadManager.shared.fetchAdditions()
        return true
    }

    /// A tap on a notification (a routine's result, a finished reply) opens its chat; its buttons
    /// answer without opening the app.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if response.notification.request.content.userInfo["journal"] != nil {
            await MainActor.run { HubServices.shared.router.open(.journal) }
            return
        }
        let info = response.notification.request.content.userInfo
        if let id = info["loose"] as? String {
            let action = response.actionIdentifier
            await MainActor.run { LooseEndDesk.shared.tapped(action, id) }
            return
        }
        if info["quiz"] != nil {
            await MainActor.run { HubServices.shared.router.open(.quiz(nil)) }
            return
        }
        if let exam = (info["exam"] as? String).flatMap({ UUID(uuidString: $0) }) {
            await MainActor.run { HubServices.shared.router.open(.examRound(exam)) }
            return
        }
        if info["profileRule"] != nil {
            await MainActor.run { _ = ProfileRules.shared.tapped(info) }
            return
        }
        if let page = info["pcPage"] as? String {   // a video, or a change to the app
            await MainActor.run { PCSaid.tapped(page) }
            return
        }
        let chat = (info["conversation"] as? String).flatMap(UUID.init(uuidString:)), asked = info["asked"] as? String
        let action = response.actionIdentifier, text = (response as? UNTextInputNotificationResponse)?.userText
        if let id = info["pcAsk"] as? String, let ask = info["ask"] as? String {   // Claude Code on the PC wants something
            await PCHelp.shared.tapped(action, id: id, ask: ask, text: text)
            return
        }
        await NoticeDesk.tapped(action, text: text, chat: chat, asked: asked)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let chat = (notification.request.content.userInfo["conversation"] as? String).flatMap(UUID.init(uuidString:))
        return await NoticeDesk.isOnScreen(chat) ? [] : [.banner, .sound]
    }
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        if identifier == "com.flashmoe.model-download" {
            DownloadManager.shared.backgroundCompletionHandler = completionHandler
        } else if identifier == KiwixDownloader.sessionIdentifier {
            KiwixDownloader.shared.backgroundCompletionHandler = completionHandler
        } else if identifier.hasPrefix(PCPost.prefix) {
            PCPost.shared.wake(identifier, completionHandler)
        }
    }
}
#endif
