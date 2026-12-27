import Foundation

/// A world that posts to the app's notification centers or the Mac's, as a world may not:
/// windows and the app hear what is posted there.
enum Post {
    static func post() {
        NotificationCenter.default.post(name: .init("world"), object: nil) // expect: names NotificationCenter
        DistributedNotificationCenter.default().post(name: .init("world"), object: nil) // expect: names DistributedNotificationCenter
        _ = UNUserNotificationCenter.self // expect: names UNUserNotificationCenter
        _ = Notifier.self // expect: names Notifier
    }
}
