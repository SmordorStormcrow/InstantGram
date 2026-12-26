import UIKit
import UserNotifications
import BackgroundTasks

/// Message notifications, done the safe way: Kept never talks to Instagram itself.
///
/// Instagram can't push to an app it doesn't make, so Kept watches the unread count that
/// Instagram's own inbox page shows (the "(3)" in the page title) and:
///   - puts that number on Kept's app icon,
///   - shows a "New message" notification when it goes up while you're not looking,
///   - asks iOS to wake Kept now and then to check, while it's closed (Background App Refresh).
/// iOS decides how often that happens (often every 15 minutes to a few hours), so a
/// notification can arrive late. Nothing extra is sent to Instagram: it's the normal inbox page.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    static let refreshID = "com.kept.inboxcheck"

    private var lastCount: Int? = UserDefaults.standard.object(forKey: "kept.unread") as? Int
    private var waiting: (() -> Void)?

    /// Called once at launch.
    func start() {
        UNUserNotificationCenter.current().delegate = self
        // Only if you've turned on Background fetch (see README); otherwise iOS would crash Kept.
        let allowed = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        if allowed.contains(Self.refreshID) {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshID, using: .main) { task in
                MainActor.assumeIsolated { Notifier.shared.handle(task as! BGAppRefreshTask) }
            }
        }
    }

    /// Shows iOS's "Allow notifications?" prompt the first time. Afterwards it does nothing.
    func askPermission() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// The inbox page reported its unread count.
    func unread(_ count: Int) {
        let before = lastCount
        lastCount = count
        UserDefaults.standard.set(count, forKey: "kept.unread")
        UNUserNotificationCenter.current().setBadgeCount(count, withCompletionHandler: nil)

        let away = UIApplication.shared.applicationState != .active
        if let before, count > before, away {
            let content = UNMutableNotificationContent()
            content.title = "Instagram"
            content.body = count - before == 1 ? "You have a new message." : "You have \(count - before) new messages."
            content.sound = .default
            content.badge = NSNumber(value: count)
            content.threadIdentifier = "messages"
            let request = UNNotificationRequest(identifier: "kept.messages", content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request)
        }
        waiting?()
        waiting = nil
    }

    /// Asks iOS to wake Kept again later. Called whenever Kept goes into the background.
    func scheduleRefresh() {
        let allowed = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        guard allowed.contains(Self.refreshID) else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        if #available(iOS 27.0, *) {
            Task { try? await BGTaskScheduler.shared.submitTaskRequest(request) }
        } else {
            Self.legacySubmit(request)
        }
    }

    /// Older iOS versions (before 27) only have the original submit call.
    @available(iOS, deprecated: 27.0)
    private static func legacySubmit(_ request: BGAppRefreshTaskRequest) {
        try? BGTaskScheduler.shared.submit(request)
    }

    /// iOS woke Kept: reload the inbox and wait (up to 25 seconds) for its unread count.
    private func handle(_ task: BGAppRefreshTask) {
        scheduleRefresh()
        var finished = false
        let done = { (ok: Bool) in
            guard !finished else { return }
            finished = true
            task.setTaskCompleted(success: ok)
        }
        task.expirationHandler = { MainActor.assumeIsolated { done(false) } }
        waiting = { done(true) }
        WebViewStore.shared.open(AppTab.messages.homeURL.absoluteString, in: .messages)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(25))
            self.waiting = nil
            done(false)
        }
    }

    // Tapping a notification just opens Kept on Messages.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.badge]   // Kept is already open: no banner, just the badge
    }
}
