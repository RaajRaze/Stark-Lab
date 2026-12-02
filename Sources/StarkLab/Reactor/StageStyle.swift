import Foundation
import Observation

/// Whether the main window shows the 3D reactor or the flat one.
@MainActor
@Observable
final class StageStyle {
    private static let key = "use3DReactor"

    /// The user's choice. On by default; the flat reactor is always one switch away.
    var use3D: Bool {
        didSet { UserDefaults.standard.set(use3D, forKey: Self.key) }
    }

    /// Set when the 3D page can't run here (no graphics support, or its files are missing), so the
    /// flat reactor is used instead without changing the user's choice.
    private(set) var unavailableReason: String?

    var isShowing3D: Bool { use3D && unavailableReason == nil }

    init() {
        use3D = UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true
    }

    func markUnavailable(_ reason: String) { unavailableReason = reason }
    func markAvailable() { unavailableReason = nil }
}
