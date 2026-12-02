import Foundation
import Observation
import StarkLabCore

/// Keeps STARK's timers and alarms, waits for each to come due, and remembers them if the
/// app is closed. Waiting uses a clock that keeps counting while the Mac sleeps, so a timer
/// that came due during sleep goes off as soon as the Mac wakes.
@MainActor
@Observable
final class TimerStore {
    private static let key = "starkTimers"
    private static let ringingLimit: Duration = .seconds(90)

    /// Timers and alarms that haven't gone off yet, soonest first.
    private(set) var timers: [StarkTimer] = []
    /// Ones that have gone off and haven't been silenced.
    private(set) var ringing: [StarkTimer] = []

    @ObservationIgnored var didAdd: ((StarkTimer) -> Void)?
    @ObservationIgnored var didCancel: (([UUID]) -> Void)?
    /// Called when one is due, with how many seconds late it is (more than a few means the Mac slept or the app was closed).
    @ObservationIgnored var didFire: ((StarkTimer, TimeInterval) -> Void)?
    @ObservationIgnored var didSilence: (() -> Void)?

    @ObservationIgnored private var waiting: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var quiet: [UUID: Task<Void, Never>] = [:]
    /// Stops macOS slowing the app down while timers are waiting, without keeping the Mac awake.
    @ObservationIgnored private var activity: NSObjectProtocol?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([StarkTimer].self, from: data) {
            timers = saved.sorted { $0.fireDate < $1.fireDate }
        }
    }

    /// Starts waiting for the saved timers. Call once the callbacks are set.
    func start() {
        for timer in timers { schedule(timer) }
        updateActivity()
    }

    // MARK: - Changing

    @discardableResult
    func add(kind: StarkTimer.Kind, label: String?, fireDate: Date) -> StarkTimer {
        let timer = StarkTimer(kind: kind, label: label, fireDate: fireDate)
        timers.append(timer)
        timers.sort { $0.fireDate < $1.fireDate }
        save()
        schedule(timer)
        updateActivity()
        didAdd?(timer)
        return timer
    }

    func cancel(ids: [UUID]) {
        for id in ids {
            waiting.removeValue(forKey: id)?.cancel()
        }
        timers.removeAll { ids.contains($0.id) }
        save()
        updateActivity()
        didCancel?(ids)
    }

    /// Stops what is ringing. True if anything was.
    @discardableResult
    func silence() -> Bool {
        let wasRinging = !ringing.isEmpty
        ringing.removeAll()
        for task in quiet.values { task.cancel() }
        quiet.removeAll()
        didSilence?()
        return wasRinging
    }

    // MARK: - Waiting

    private func schedule(_ timer: StarkTimer) {
        waiting[timer.id]?.cancel()
        waiting[timer.id] = Task { [weak self] in
            let wait = max(timer.fireDate.timeIntervalSinceNow, 0)
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.fire(timer.id)
        }
    }

    private func fire(_ id: UUID) {
        waiting.removeValue(forKey: id)
        guard let index = timers.firstIndex(where: { $0.id == id }) else { return }
        let timer = timers.remove(at: index)
        save()
        updateActivity()
        ringing.append(timer)
        // Stop counting it as ringing after a while, in case nobody is there.
        quiet[id] = Task { [weak self] in
            try? await Task.sleep(for: Self.ringingLimit)
            guard !Task.isCancelled else { return }
            self?.ringing.removeAll { $0.id == id }
        }
        didFire?(timer, Date().timeIntervalSince(timer.fireDate))
    }

    private func updateActivity() {
        if timers.isEmpty {
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
        } else if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Waiting for timers and alarms")
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(timers) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
