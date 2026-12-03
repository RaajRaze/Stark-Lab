import AppKit
@preconcurrency import AVFoundation
import Observation
import os
import StarkLabCore

/// A pair of sounds with the timing of a double clap, still to be checked.
private struct ClapCandidate: Sendable {
    /// From just before the first sound to now.
    let clip: [Float]
    let sampleRate: Double
    let usedKeyOrClick: Bool
}

private enum ListenerSignal: Sendable {
    /// One sharp sound.
    case clap
    case candidate(ClapCandidate)
}

/// The audio callback runs on a background thread, so it is built here, outside
/// any actor. See `RecordingPipeline` for why that matters.
private enum ClapPipeline {
    private static let secondsKept = 3.0
    private static let secondsBeforeFirstSound = 0.25

    /// Used only by the audio thread after the tap is installed.
    private final class State: @unchecked Sendable {
        var detector: ClapDetector
        /// The last few seconds of audio, so a sound can be checked after it
        /// happens. Held only in memory and continually overwritten.
        var recent: [Float] = []
        var samplesDropped = 0
        init(_ detector: ClapDetector) { self.detector = detector }
    }

    static func installTap(
        on node: AVAudioInputNode, format: AVAudioFormat, sensitivity: ClapDetector.Sensitivity,
        signals: AsyncStream<ListenerSignal>.Continuation
    ) {
        let rate = format.sampleRate
        let state = State(ClapDetector(sampleRate: rate, sensitivity: sensitivity))
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, time in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let samples = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))

            state.recent.append(contentsOf: samples)
            let excess = state.recent.count - Int(secondsKept * rate)
            if excess > 0 {
                state.recent.removeFirst(excess)
                state.samplesDropped += excess
            }

            for event in state.detector.process(samples) {
                switch event {
                case .clap:
                    signals.yield(.clap)
                case .doubleClap:
                    guard let pair = state.detector.lastPair else { continue }
                    signals.yield(.candidate(candidate(for: pair, in: state, rate: rate,
                                                       buffer: samples.count, time: time)))
                }
            }
        }
    }

    private static func candidate(
        for pair: ClapDetector.Pair, in state: State, rate: Double, buffer: Int, time: AVAudioTime
    ) -> ClapCandidate {
        // How long ago the first sound happened, including the delay in
        // receiving this audio.
        var delay = 0.1
        if time.isHostTimeValid {
            let bufferEnd = AVAudioTime.seconds(forHostTime: time.hostTime) + Double(buffer) / rate
            delay = max(AVAudioTime.seconds(forHostTime: mach_absolute_time()) - bufferEnd, 0)
        }
        let received = Double(state.samplesDropped + state.recent.count) / rate
        let sinceFirstSound = received - pair.first + delay

        let first = Int((pair.first - secondsBeforeFirstSound) * rate) - state.samplesDropped
        return ClapCandidate(
            clip: Array(state.recent.dropFirst(max(first, 0))), sampleRate: rate,
            usedKeyOrClick: ClapVerifier.coincidesWithInput(
                secondsSinceInput: secondsSinceKeyOrClick(),
                secondsSinceFirstSound: sinceFirstSound))
    }

    /// How long since any key or mouse button was used. macOS gives only the
    /// time, not which key, and needs no permission for this.
    private static func secondsSinceKeyOrClick() -> Double {
        let kinds: [CGEventType] = [
            .keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp,
            .rightMouseDown, .rightMouseUp, .otherMouseDown,
        ]
        return kinds.map {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
        }.min() ?? .infinity
    }
}

/// Listens for a double clap while the feature is switched on.
///
/// This is the one feature that keeps the microphone open. It is off until the
/// user turns it on, and it pauses while STARK's main window is in use and when
/// the screen sleeps or locks. Besides
/// privacy, an open microphone would stop the Mac from sleeping when idle.
@MainActor
@Observable
final class ClapListener: NSObject {
    enum Pause: Hashable {
        /// Push-to-talk is using the microphone.
        case recording
        /// STARK's main window is the one being used, so there is nothing to bring back.
        case stageInFront
        case screenAsleep
        case systemAsleep
        case screenLocked
        case otherUserActive
    }

    enum Status: Equatable {
        case off
        case waitingForPermission
        case listening
        case paused
        case notAllowed
        case failed(String)
    }

    private static let enabledKey = "clapToReturn"
    private static let sensitivityKey = "clapSensitivity"

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            update()
        }
    }

    var sensitivity: ClapDetector.Sensitivity {
        didSet {
            UserDefaults.standard.set(sensitivity.rawValue, forKey: Self.sensitivityKey)
            stopListening()  // Restart with the new setting.
            update()
        }
    }

    private(set) var status = Status.off
    /// Single clap-like sounds heard, to help choose a sensitivity.
    private(set) var clapsHeard = 0
    /// Why the last pair of sounds was accepted or ignored.
    private(set) var lastResult: String?
    @ObservationIgnored private let log = Logger(subsystem: "com.starklab.assistant", category: "clap")

    @ObservationIgnored var onDoubleClap: () -> Void = {}
    @ObservationIgnored private var pauses: Set<Pause> = []
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var signals: AsyncStream<ListenerSignal>.Continuation?
    @ObservationIgnored private var consumer: Task<Void, Never>?
    @ObservationIgnored private var activity: (any NSObjectProtocol)?

    override init() {
        let defaults = UserDefaults.standard
        isEnabled = defaults.bool(forKey: Self.enabledKey)  // Off unless chosen.
        sensitivity = defaults.string(forKey: Self.sensitivityKey)
            .flatMap(ClapDetector.Sensitivity.init) ?? .medium
        super.init()
    }

    func start() {
        let workspace = NSWorkspace.shared.notificationCenter
        let observed: [(Notification.Name, Selector)] = [
            (NSWorkspace.screensDidSleepNotification, #selector(screenDidSleep)),
            (NSWorkspace.screensDidWakeNotification, #selector(screenDidWake)),
            (NSWorkspace.willSleepNotification, #selector(systemWillSleep)),
            (NSWorkspace.didWakeNotification, #selector(systemDidWake)),
            (NSWorkspace.sessionDidResignActiveNotification, #selector(userDidSwitchAway)),
            (NSWorkspace.sessionDidBecomeActiveNotification, #selector(userDidReturn)),
        ]
        for (name, selector) in observed {
            workspace.addObserver(self, selector: selector, name: name, object: nil)
        }
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(
            self, selector: #selector(screenDidLock),
            name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        distributed.addObserver(
            self, selector: #selector(screenDidUnlock),
            name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        // Sent when the input device changes, for example headphones.
        NotificationCenter.default.addObserver(
            self, selector: #selector(audioDevicesChanged),
            name: .AVAudioEngineConfigurationChange, object: nil)
        update()
    }

    func setPaused(_ reason: Pause, _ paused: Bool) {
        if paused { pauses.insert(reason) } else { pauses.remove(reason) }
        update()
    }

    /// Someone is using the app, so the screen can't be asleep or locked.
    /// Guards against a missed wake or unlock notice.
    func userIsPresent() {
        pauses.subtract([.screenAsleep, .systemAsleep, .screenLocked])
        update()
    }

    /// Makes the microphone match the current settings.
    private func update() {
        guard isEnabled else {
            stopListening()
            status = .off
            return
        }
        guard pauses.isEmpty else {
            stopListening()
            status = .paused
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            startListening()
        case .notDetermined:
            status = .waitingForPermission
            Task { [weak self] in
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                self?.update()
            }
        default:
            stopListening()
            status = .notAllowed
        }
    }

    private func startListening() {
        guard engine == nil else { return }
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            status = .failed("No working microphone was found.")
            return
        }
        let (stream, continuation) = AsyncStream.makeStream(of: ListenerSignal.self)
        ClapPipeline.installTap(
            on: node, format: format, sensitivity: sensitivity, signals: continuation)
        do {
            engine.prepare()
            try engine.start()
        } catch {
            node.removeTap(onBus: 0)
            status = .failed(error.localizedDescription)
            return
        }
        self.engine = engine
        signals = continuation
        // Stops macOS slowing the app down while it's in the background.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Listening for a double clap")
        consumer = Task { [weak self] in
            for await signal in stream {
                guard !Task.isCancelled else { return }
                switch signal {
                case .clap: self?.clapsHeard += 1
                case .candidate(let candidate): await self?.check(candidate)
                }
            }
        }
        status = .listening
    }

    private func stopListening() {
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        consumer?.cancel()
        consumer = nil
        signals?.finish()
        signals = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private func check(_ candidate: ClapCandidate) async {
        let verdict: ClapVerifier.Verdict
        var heard = ""
        if candidate.usedKeyOrClick {
            verdict = .keyOrClick
        } else {
            let sensitivity = sensitivity
            let scores = await Task.detached {
                SoundClassifier.scores(samples: candidate.clip, sampleRate: candidate.sampleRate)
            }.value
            verdict = ClapVerifier.judge(scores: scores, sensitivity: sensitivity)
            heard = (scores ?? [:]).sorted { $0.value > $1.value }.prefix(5)
                .map { "\($0.key) \(Int($0.value * 100))" }.joined(separator: ", ")
        }
        // The feature may have been switched off or paused while checking.
        guard !Task.isCancelled else { return }
        lastResult = verdict.explanation
        // Sound names and scores only; no audio is ever logged.
        log.notice("\(verdict.explanation, privacy: .public) [\(heard, privacy: .public)]")
        if verdict.isClap { onDoubleClap() }
    }

    // MARK: - System events

    @objc private func screenDidSleep() { setPaused(.screenAsleep, true) }
    @objc private func screenDidWake() { setPaused(.screenAsleep, false) }
    @objc private func systemWillSleep() { setPaused(.systemAsleep, true) }
    @objc private func systemDidWake() { setPaused(.systemAsleep, false) }
    @objc private func userDidSwitchAway() { setPaused(.otherUserActive, true) }
    @objc private func userDidReturn() { setPaused(.otherUserActive, false) }
    @objc private func screenDidLock() { setPaused(.screenLocked, true) }
    @objc private func screenDidUnlock() { setPaused(.screenLocked, false) }

    /// May arrive on any thread.
    @objc private nonisolated func audioDevicesChanged(_ notification: Notification) {
        let changed = (notification.object as? AVAudioEngine).map(ObjectIdentifier.init)
        Task { @MainActor in
            // Ignore other engines, such as the push-to-talk one.
            guard let engine = self.engine, changed == ObjectIdentifier(engine) else { return }
            self.stopListening()
            try? await Task.sleep(for: .milliseconds(500))
            self.update()
        }
    }
}
