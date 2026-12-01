@preconcurrency import AVFoundation
import SoundAnalysis

/// Asks Apple's built-in sound classifier what a short clip sounds like.
/// It runs on this Mac.
enum SoundClassifier {
    /// The classifier's shortest window, which suits brief sounds best.
    private static let window = 0.5

    private final class Collector: NSObject, SNResultsObserving, @unchecked Sendable {
        /// The best score seen for each sound, over all windows of the clip.
        var best: [String: Double] = [:]
        var failed = false

        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let result = result as? SNClassificationResult else { return }
            for item in result.classifications {
                best[item.identifier] = max(best[item.identifier] ?? 0, item.confidence)
            }
        }

        func request(_ request: SNRequest, didFailWithError error: any Error) {
            failed = true
        }
    }

    /// Returns nil if the clip couldn't be analysed.
    static func scores(samples: [Float], sampleRate: Double) -> [String: Double]? {
        guard !samples.isEmpty,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0],
              let request = try? SNClassifySoundRequest(classifierIdentifier: .version1)
        else { return nil }

        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { channel.update(from: base, count: source.count) }
        }
        request.windowDuration = CMTime(seconds: window, preferredTimescale: 48_000)
        request.overlapFactor = 0.75

        let analyzer = SNAudioStreamAnalyzer(format: format)
        let collector = Collector()
        guard (try? analyzer.add(request, withObserver: collector)) != nil else { return nil }
        analyzer.analyze(buffer, atAudioFramePosition: 0)
        analyzer.completeAnalysis()  // Results have all arrived when this returns.
        return collector.failed || collector.best.isEmpty ? nil : collector.best
    }
}
