import BackgroundTasks
import Foundation

/// Background refresh that looks on the server for the permissions still
/// waiting while the app is closed or suspended, and posts a notification for
/// each new one.
///
/// iOS decides when to run it (it learns from how the app is used and from its
/// own budget), so it normally arrives within minutes, not instantly: that is why
/// the notifications are also posted live while the app runs and once more when
/// it goes to the background, before iOS suspends it.
///
/// The identifier has to be declared in Info.plist
/// (`BGTaskSchedulerPermittedIdentifiers`) and the `fetch` background mode.
enum BackgroundPermissionCheck {
    static let identifier = "com.salva.Opencode.permissions"

    /// Registers the task. It has to be called before the app finishes
    /// launching: the launch itself does it.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }

            // The next check is always queued, also when this one fails.
            schedule()

            let work = Task { @MainActor in
                await PermissionNotifier.shared.pollServer()
                refresh.setTaskCompleted(success: true)
            }
            refresh.expirationHandler = { work.cancel() }
        }
    }

    /// Queues the next check, no sooner than five minutes from now.
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 5 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
