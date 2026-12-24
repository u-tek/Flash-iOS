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
        BackgroundWork.shared.start()
        DownloadManager.shared.pumpQueue()
        DownloadManager.shared.fetchAdditions()
        return true
    }

    /// Tapping a notification (a routine's result, a finished reply) opens its chat.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if response.notification.request.content.userInfo["journal"] != nil {
            await MainActor.run { HubServices.shared.router.open(.journal) }
            return
        }
        guard let s = response.notification.request.content.userInfo["conversation"] as? String,
              let id = UUID(uuidString: s) else { return }
        await MainActor.run { HubServices.shared.router.pending = .chat(id) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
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
