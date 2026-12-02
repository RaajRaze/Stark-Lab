import AppKit
import StarkLabCore
import UserNotifications

/// What happens when a timer or alarm is due: a repeating chime, a spoken announcement,
/// and a system notification. If STARK isn't running when one is due, the notification
/// scheduled in advance still appears.
@MainActor
final class TimerAlerts: NSObject, UNUserNotificationCenterDelegate {
    private static let chime = "/System/Library/Sounds/Glass.aiff"
    private static let chimeCount = 20
    /// The advance notification comes a moment late, so it only shows when STARK was closed.
    private static let backupDelay: TimeInterval = 4

    private let store: TimerStore
    private let announce: (String) -> Void
    private var chiming: Task<Void, Never>?
    private var askedPermission = false

    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    init(store: TimerStore, announce: @escaping (String) -> Void) {
        self.store = store
        self.announce = announce
        super.init()
        center?.delegate = self
        store.didAdd = { [weak self] timer in self?.added(timer) }
        store.didCancel = { [weak self] ids in self?.center?.removePendingNotificationRequests(withIdentifiers: ids.map(\.uuidString)) }
        store.didFire = { [weak self] timer, late in self?.fired(timer, late: late) }
        store.didSilence = { [weak self] in self?.stopChiming() }
    }

    // MARK: - Adding

    private func added(_ timer: StarkTimer) {
        guard let center else { return }
        Task {
            if !askedPermission {
                askedPermission = true
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
            let content = UNMutableNotificationContent()
            content.title = timer.kind == .timer ? "Timer done" : "Alarm"
            content.body = Self.name(timer) + (timer.kind == .timer ? " is done." : " is going off.")
            content.sound = .default
            let wait = max(timer.fireDate.timeIntervalSinceNow + Self.backupDelay, 1)
            let request = UNNotificationRequest(
                identifier: timer.id.uuidString, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false))
            try? await center.add(request)
        }
    }

    // MARK: - Firing

    private func fired(_ timer: StarkTimer, late: TimeInterval) {
        // STARK is running, so it alerts now; the advance notification isn't needed.
        center?.removePendingNotificationRequests(withIdentifiers: [timer.id.uuidString])

        var text: String
        switch timer.kind {
        case .timer: text = "Time's up. \(Self.name(timer)) is done."
        case .alarm: text = "It's \(TimerWords.clock(timer.fireDate)). \(Self.name(timer)) is going off."
        }
        if late > 90 { text += " That was due \(TimerWords.duration(Int(late))) ago." }

        startChiming()
        announce(text)
        post(title: timer.kind == .timer ? "Timer done" : "Alarm", body: text)
    }

    private static func name(_ timer: StarkTimer) -> String {
        let noun = timer.kind == .timer ? "timer" : "alarm"
        return timer.label.map { "Your \($0) \(noun)" } ?? "Your \(noun)"
    }

    private func post(title: String, body: String) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        Task { try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) }
    }

    // MARK: - Chime

    private func startChiming() {
        chiming?.cancel()
        chiming = Task {
            for _ in 0..<Self.chimeCount {
                if Task.isCancelled { return }
                NSSound(contentsOfFile: Self.chime, byReference: true)?.play()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func stopChiming() {
        chiming?.cancel()
        chiming = nil
    }

    // MARK: - Showing banners while STARK is open

    /// STARK makes its own sound, so a banner shown while the app is running is silent.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner]
    }
}
