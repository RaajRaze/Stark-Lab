@preconcurrency import AVFoundation
@preconcurrency import Speech

/// Everything that happens during a recording, delivered as one ordered stream.
enum RecordingEvent: Sendable {
    case level(Double)
    case transcript(String, isFinal: Bool)
    case failure(any Error)
    /// Time to check whether the speaker has paused.
    case tick
    case finishRequested
    /// The recogniser took too long to return its final result.
    case deadline
}

/// The audio and recognition callbacks run on background threads.
///
/// They are built here, outside any actor. A closure written inside
/// main-actor code would be assumed to run on the main thread, and Swift 6
/// stops the app when it doesn't.
enum RecordingPipeline {
    static func installTap(
        on node: AVAudioInputNode, format: AVAudioFormat,
        feeding request: SFSpeechAudioBufferRecognitionRequest,
        events: AsyncStream<RecordingEvent>.Continuation
    ) {
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
            events.yield(.level(level(of: buffer)))
        }
    }

    static func startRecognition(
        with recognizer: SFSpeechRecognizer, request: SFSpeechAudioBufferRecognitionRequest,
        events: AsyncStream<RecordingEvent>.Continuation
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            if let result {
                events.yield(.transcript(result.bestTranscription.formattedString,
                                         isFinal: result.isFinal))
            }
            if let error { events.yield(.failure(error)) }
        }
    }

    static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
    }

    /// Loudness from 0 (quiet room) to 1 (loud speech).
    private static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
        let rms = (sum / Float(buffer.frameLength)).squareRoot()
        let decibels = 20 * log10(Double(max(rms, 0.000_001)))
        return min(max((decibels + 55) / 40, 0), 1)
    }
}
