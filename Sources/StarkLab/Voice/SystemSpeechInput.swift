@preconcurrency import AVFoundation
import Observation
import StarkLabCore
@preconcurrency import Speech

enum VoiceInputError: LocalizedError {
    case speechNotAllowed
    case microphoneNotAllowed
    case onDeviceUnavailable
    case noMicrophone

    var errorDescription: String? {
        switch self {
        case .speechNotAllowed:
            "Speech recognition isn't allowed. Turn on STARK LAB in System Settings → "
                + "Privacy & Security → Speech Recognition."
        case .microphoneNotAllowed:
            "The microphone isn't allowed. Turn on STARK LAB in System Settings → "
                + "Privacy & Security → Microphone."
        case .onDeviceUnavailable:
            "This Mac has no on-device speech recognition for your language or US English. "
                + "STARK LAB won't send audio away to recognise it."
        case .noMicrophone:
            "No working microphone was found."
        }
    }
}

/// Push-to-talk speech recognition that stays on this Mac.
@MainActor
@Observable
final class SystemSpeechInput: SpeechInput {
    enum Availability {
        /// macOS will ask for permission on first use.
        case willAsk
        case ready
        case notAllowed
        case unavailable
    }

    private(set) var availability: Availability = .willAsk

    /// Told when push-to-talk starts and stops using the microphone.
    @ObservationIgnored var onCaptureChange: (Bool) -> Void = { _ in }
    /// More words the recogniser should expect, such as routine names.
    @ObservationIgnored var extraPhrases: () -> [String] = { [] }

    @ObservationIgnored private let signal: VoiceSignal
    @ObservationIgnored private let recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var events: AsyncStream<RecordingEvent>.Continuation?
    /// Counts recordings, so an older one can tell it has been replaced.
    @ObservationIgnored private var generation = 0
    /// Set if Send is pressed while permission is still being requested.
    @ObservationIgnored private var finishEarly = false

    init(signal: VoiceSignal) {
        self.signal = signal
        // Your language if it can be recognised on this Mac, otherwise US English.
        recognizer = [Locale.current, Locale(identifier: "en-US")]
            .lazy
            .compactMap { SFSpeechRecognizer(locale: $0) }
            .first { $0.supportsOnDeviceRecognition }
        refreshAvailability()
    }

    func refreshAvailability() {
        guard recognizer != nil else {
            availability = .unavailable
            return
        }
        let speech = SFSpeechRecognizer.authorizationStatus()
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        if speech == .authorized && microphone == .authorized {
            availability = .ready
        } else if speech == .denied || speech == .restricted
                    || microphone == .denied || microphone == .restricted {
            availability = .notAllowed
        } else {
            availability = .willAsk
        }
    }

    func finish() {
        if let events {
            events.yield(.finishRequested)
        } else {
            finishEarly = true
        }
    }

    func cancel() {
        generation += 1
        finishEarly = false
        events?.finish()  // Ends the stream, so `listen` throws.
        events = nil
        signal.reset()
        onCaptureChange(false)
    }

    func listen(onPartial: @escaping @MainActor (String) -> Void) async throws -> String {
        generation += 1
        let recording = generation
        finishEarly = false

        let recognizer = try await authorizedRecognizer()
        // Permission prompts can take a while; the user may have pressed Stop.
        try Task.checkCancellation()
        guard recording == generation else { throw CancellationError() }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true  // Audio never leaves this Mac.
        request.shouldReportPartialResults = true
        request.addsPunctuation = false
        // Hints help with unusual app names. Apple suggests at most 100.
        let appNames = ApplicationScanner.standard.scan().map(\.name)
        let phrases = ["STARK", "play a song", "next song", "remind me to", "search for", "shortcut"]
        request.contextualStrings = Array((extraPhrases() + phrases + appNames).prefix(100))

        // Claim the microphone before opening it.
        onCaptureChange(true)
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            onCaptureChange(false)
            throw VoiceInputError.noMicrophone
        }

        let (stream, continuation) = AsyncStream.makeStream(of: RecordingEvent.self)
        events = continuation
        var isCapturing = true
        var recognition: SFSpeechRecognitionTask?
        var timers: [Task<Void, Never>] = []

        func stopCapture() {
            guard isCapturing else { return }
            isCapturing = false
            engine.stop()
            node.removeTap(onBus: 0)
            request.endAudio()
        }

        // Runs however this recording ends: result, error or cancellation.
        defer {
            stopCapture()
            recognition?.cancel()
            timers.forEach { $0.cancel() }
            if recording == generation {
                events = nil
                signal.reset()
                onCaptureChange(false)
            }
        }

        RecordingPipeline.installTap(on: node, format: format, feeding: request, events: continuation)
        engine.prepare()
        try engine.start()
        recognition = RecordingPipeline.startRecognition(
            with: recognizer, request: request, events: continuation)
        timers.append(Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                continuation.yield(.tick)
            }
        })
        if finishEarly { continuation.yield(.finishRequested) }

        var detector = SpeechEndpointDetector(start: Self.now)
        var heard = ""

        func endSentence() {
            guard isCapturing else { return }
            stopCapture()
            signal.reset()
            // The recogniser normally returns a final result almost at once.
            timers.append(Task {
                try? await Task.sleep(for: .seconds(2))
                continuation.yield(.deadline)
            })
        }

        for await event in stream {
            guard recording == generation else { break }
            switch event {
            case .level(let level):
                if isCapturing { signal.microphone(level) }
            case .transcript(let text, let isFinal):
                if !text.isEmpty {
                    heard = text
                    detector.heard(text, at: Self.now)
                    onPartial(text)
                }
                if isFinal { return heard }
            case .failure(let error):
                // Ending a silent recording is reported as an error.
                if !heard.isEmpty || !isCapturing { return heard }
                throw error
            case .tick:
                if detector.shouldFinish(at: Self.now) { endSentence() }
            case .finishRequested:
                endSentence()
            case .deadline:
                return heard
            }
        }
        throw CancellationError()
    }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    private func authorizedRecognizer() async throws -> SFSpeechRecognizer {
        guard let recognizer else { throw VoiceInputError.onDeviceUnavailable }
        defer { refreshAvailability() }
        guard await RecordingPipeline.requestSpeechAuthorization() == .authorized else {
            throw VoiceInputError.speechNotAllowed
        }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw VoiceInputError.microphoneNotAllowed
        }
        return recognizer
    }
}
