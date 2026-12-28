import Foundation
import UserNotifications

/// Posts a notification. Asks for permission the first time it is needed.
enum Notifier {
    static let stoppedID = "zapretmac.stopped"
    /// The strategy watch replaces its own notification, never another one.
    static let watchID = "zapretmac.watch"
    static let updateID = "zapretmac.update"

    static func post(title: String, body: String, id: String = stoppedID) {
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    /// Removes a notification that is no longer true.
    static func withdraw(id: String) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }
}
