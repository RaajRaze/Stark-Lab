import CoreGraphics
import Foundation

/// Responsive sizing rules for the stage. The design reference is 1920 × 1080
/// points, a typical 22–24 inch monitor.
public struct StageLayout: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        /// Telemetry, centred reactor, conversation.
        case wide
        /// Reactor beside conversation; telemetry is hidden.
        case compact
        /// Reactor above conversation.
        case stacked
    }

    public let mode: Mode
    /// Multiplier for type and spacing.
    public let scale: CGFloat
    /// Width of each side column. In wide mode both sides match, which keeps the
    /// reactor in the true centre of the screen.
    public let sidebarWidth: CGFloat
    public let margin: CGFloat

    public init(size: CGSize) {
        let fit = min(size.width / 1920, size.height / 1080)
        scale = min(max(fit, 0.78), 1.4)
        margin = (28 * scale).rounded()

        if size.width >= 1180 && size.height >= 640 {
            mode = .wide
            sidebarWidth = min(max(size.width * 0.23, 290), 520).rounded()
        } else if size.width >= 760 {
            mode = .compact
            sidebarWidth = min(max(size.width * 0.40, 300), 440).rounded()
        } else {
            mode = .stacked
            sidebarWidth = max(size.width - margin * 2, 0).rounded()
        }
    }
}
