import CCStudioModel
import Foundation
import os
import UserNotifications

/// What the app says of its notifications: what macOS refused, by identifier. Never a
/// title, a body or a key.
private let log = Logger(subsystem: "com.commitcycle.mac", category: "notifications")

/// macOS's user notification center, behind ``CCNotificationCenter``: it posts, schedules
/// and takes back what the notifier decided, asks permission when the notifier asks, and
/// says what System Settings allows. It decides nothing.
///
/// Not isolated to the main actor: the system calls its completion handlers on a queue of
/// its own, and Swift 6 checks a closure made on the main actor runs there.
final class SystemNotificationCenter: CCNotificationCenter, @unchecked Sendable {
    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter) {
        self.center = center
    }

    func post(_ notification: CCNotification) {
        add(notification, trigger: nil)
    }

    func schedule(_ notification: CCNotification, at date: Date) {
        // In place of the request scheduled under the same identifier, if any. A second at
        // least: a trigger must lie ahead.
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(date.timeIntervalSinceNow, 1), repeats: false)
        add(notification, trigger: trigger)
    }

    func cancel(_ identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    /// Every request of the board still to show, and every notification of it shown, in
    /// Notification Center: each carries the board as its thread.
    func removeAll(of board: BoardName) async {
        let thread = board.description
        let pending = await center.pendingNotificationRequests()
            .filter { $0.content.threadIdentifier == thread }
            .map(\.identifier)
        if !pending.isEmpty { center.removePendingNotificationRequests(withIdentifiers: pending) }
        let delivered = await center.deliveredNotifications()
            .filter { $0.request.content.threadIdentifier == thread }
            .map(\.request.identifier)
        if !delivered.isEmpty { center.removeDeliveredNotifications(withIdentifiers: delivered) }
    }

    func requestAuthorization() async -> Bool {
        do {
            // Banners and the system's sound, which System Settings turns off as it does any
            // app's: CC has no setting of its own for either, and no badge.
            return try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            log.error("notifications: macOS did not ask: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    func authorization() async -> NotificationAuthorization {
        let status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined { return .notDetermined }
        if status == .denied { return .denied }
        return .allowed
    }

    private func add(_ notification: CCNotification, trigger: UNNotificationTrigger?) {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        if let subtitle = notification.subtitle { content.subtitle = subtitle }
        content.body = notification.body
        content.sound = .default
        // A board's notifications group together in Notification Center.
        content.threadIdentifier = notification.board.description
        // The page a click opens, as plain strings: the board, the kind of page, a task's id.
        content.userInfo = notification.payload
        let identifier = notification.id
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        center.add(request) { error in
            if let error {
                log.error("notifications: macOS refused \(identifier, privacy: .public): \(String(describing: error), privacy: .public)")
            }
        }
    }
}

/// A click on one of CC's notifications: it opens the notification's page inside the app,
/// through the Studio's own action, and never the console. It is macOS's delegate from
/// before the app finishes launching, so that a click that launched the app reaches it.
///
/// Not isolated to the main actor: macOS calls it on a queue of its own. It reads the
/// notification's strings there, and hands the main actor only the place, which is Sendable.
///
/// Owner's check on the Mac: with the macOS 15 SDK the delegate protocol is tied to no actor,
/// and these methods are right as they are. If a newer SDK (Xcode 26's) ties it to the main
/// actor and Swift 6 rejects them, make the class `@MainActor` and mark both methods
/// `nonisolated`, reading the strings in them as now and handing `open` the place.
final class NotificationClicks: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let open: @MainActor @Sendable (Place) -> Void

    init(open: @escaping @MainActor @Sendable (Place) -> Void) {
        self.open = open
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let strings = NotificationPayload.strings(response.notification.request.content.userInfo)
        guard let place = NotificationPayload.place(strings) else {
            log.error("notifications: a click named no page CC opens")
            return
        }
        await open(place)
    }

    /// While CC is the active app, a notification still shows, as a banner and in the list.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

/// The center when the app runs outside its bundle, from `swift run`, where macOS has no
/// notification center for it: nothing is shown, and nothing is asked.
struct NoNotificationCenter: CCNotificationCenter {
    func post(_ notification: CCNotification) {}
    func schedule(_ notification: CCNotification, at date: Date) {}
    func cancel(_ identifiers: [String]) {}
    func removeAll(of board: BoardName) async {}
    func requestAuthorization() async -> Bool { false }
    func authorization() async -> NotificationAuthorization { .notDetermined }
}
