import FoundationModels
import Observation

/// Whether the on-device model can be used, for display in the interface.
enum IntelligenceStatus: Equatable {
    case ready
    case needsNewerSystem
    case unsupportedMac
    case turnedOff
    case preparing
    case unavailable

    static func current() -> IntelligenceStatus {
        guard #available(macOS 26.0, *) else { return .needsNewerSystem }
        return switch SystemLanguageModel.default.availability {
        case .available: .ready
        case .unavailable(.deviceNotEligible): .unsupportedMac
        case .unavailable(.appleIntelligenceNotEnabled): .turnedOff
        case .unavailable(.modelNotReady): .preparing
        case .unavailable: .unavailable
        }
    }

    /// Short wording for the modules list.
    var label: String {
        switch self {
        case .ready: "ON-DEVICE"
        case .needsNewerSystem: "NEEDS MACOS 26"
        case .unsupportedMac: "NOT SUPPORTED"
        case .turnedOff: "TURNED OFF"
        case .preparing: "PREPARING"
        case .unavailable: "UNAVAILABLE"
        }
    }

    var explanation: String {
        switch self {
        case .ready: "Questions are answered by Apple's model on this Mac."
        case .needsNewerSystem: "The on-device model needs macOS 26 or later."
        case .unsupportedMac: "This Mac doesn't support Apple Intelligence."
        case .turnedOff: "Turn on Apple Intelligence in System Settings."
        case .preparing: "The model is still downloading or preparing. Try again later."
        case .unavailable: "The on-device model is unavailable."
        }
    }
}

/// Observable wrapper so the interface updates when availability changes.
@MainActor
@Observable
final class IntelligenceMonitor {
    private(set) var status = IntelligenceStatus.current()

    func refresh() {
        status = IntelligenceStatus.current()
    }
}
