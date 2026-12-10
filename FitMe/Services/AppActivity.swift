import UIKit

/// What studio photos need from the running app: time to finish a drawing when the owner leaves the app, and whether
/// the app is in the background, where nothing new is sent. The proxy counts a drawing against the month as soon as
/// it takes the request, so one cut off by iOS mid-way costs the owner a photo they never get.
protocol AppActivity: Sendable {
    /// Asks iOS for time to keep running in the background; nil when it says no. `expired` runs when the time is up,
    /// and must give it back. iOS promises no particular length.
    @MainActor func beginBackgroundTime(named name: String, expired: @escaping @MainActor () -> Void) -> Int?
    @MainActor func endBackgroundTime(_ id: Int)
    /// Returns once the app isn't in the background: at once when it isn't, or when the task is cancelled.
    @MainActor func untilForeground() async
}

/// Background time held for one drawing, given back exactly once: by `end()`, or by iOS's expiry, whichever is first.
@MainActor
final class BackgroundHold {
    private let activity: any AppActivity
    private var id: Int?

    init(_ activity: any AppActivity, name: String) {
        self.activity = activity
        id = activity.beginBackgroundTime(named: name) { [weak self] in self?.end() }
    }

    func end() {
        guard let id else { return }
        self.id = nil
        activity.endBackgroundTime(id)
    }
}

/// The app's own `UIApplication`.
struct UIKitAppActivity: AppActivity {
    @MainActor func beginBackgroundTime(named name: String, expired: @escaping @MainActor () -> Void) -> Int? {
        // iOS calls the expiration handler on the main thread.
        let id = UIApplication.shared.beginBackgroundTask(withName: name) { MainActor.assumeIsolated { expired() } }
        return id == .invalid ? nil : id.rawValue
    }

    @MainActor func endBackgroundTime(_ id: Int) {
        UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: id))
    }

    /// Only `.background` waits: `.inactive` (a call banner, Control Center over the app) still runs and may send.
    @MainActor func untilForeground() async {
        await ForegroundWait().run()
    }
}

/// One wait for the app to come back to the foreground.
@MainActor
private final class ForegroundWait {
    private var continuation: CheckedContinuation<Void, Never>?
    private var observer: (any NSObjectProtocol)?

    func run() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // Checked and observed in one turn of the main actor, where the notification is delivered: the app
                // can't come back in between and be missed.
                guard !Task.isCancelled, UIApplication.shared.applicationState == .background else {
                    continuation.resume()
                    return
                }
                self.continuation = continuation
                observer = NotificationCenter.default.addObserver(
                    forName: UIApplication.willEnterForegroundNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.finish() }
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish() }
        }
    }

    private func finish() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
        continuation?.resume()
        continuation = nil
    }
}
