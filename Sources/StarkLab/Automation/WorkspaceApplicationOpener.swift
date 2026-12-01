import AppKit
import StarkLabCore

/// Opens apps through macOS. Launching an app needs no special permission.
struct WorkspaceApplicationOpener: ApplicationOpening {
    @MainActor
    func open(_ application: InstalledApplication) async throws {
        // The location comes from the scan, never from what was typed or said.
        guard FileManager.default.fileExists(atPath: application.url.path) else {
            throw ApplicationOpenError.notInstalled(application.name)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true  // Bring it forward, even if already running.
        _ = try await NSWorkspace.shared.openApplication(
            at: application.url, configuration: configuration)
    }
}
