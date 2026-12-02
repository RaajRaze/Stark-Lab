import AppKit
import Observation
import ServiceManagement

/// Whether macOS opens STARK LAB when you log in. This is the same list as
/// System Settings > General > Login Items, where it can also be switched off.
@MainActor
@Observable
final class LoginItem {
    enum Status: Equatable {
        case on
        case off
        /// macOS wants the user to approve it in System Settings.
        case needsApproval
        case unavailable
    }

    private(set) var status: Status = .off
    private(set) var problem: String?

    init() { refresh() }

    var isOn: Bool { status == .on || status == .needsApproval }

    func refresh() {
        switch SMAppService.mainApp.status {
        case .enabled: status = .on
        case .notRegistered: status = .off
        case .requiresApproval: status = .needsApproval
        case .notFound: status = .unavailable
        @unknown default: status = .unavailable
        }
    }

    func set(_ on: Bool) {
        problem = nil
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            problem = "macOS wouldn't change that: \(error.localizedDescription)"
        }
        refresh()
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// True when macOS launched the app because the user logged in, or when it was started
    /// with `--background` (so the quiet start can be tried without logging out).
    static var launchedAtLogin: Bool {
        if CommandLine.arguments.contains("--background") { return true }
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
                == OSType(keyAELaunchedAsLogInItem)
    }
}
