import AppKit
import Observation
import StarkLabCore
import SwiftUI

/// Owns the stage and control windows and keeps them on the right screens,
/// including when monitors are plugged in or removed.
@MainActor
@Observable
final class DisplayCoordinator: NSObject, NSWindowDelegate {
    private(set) var displays: [DisplayDescriptor] = []
    private(set) var plan: DisplayPlan?
    private(set) var isStageFullScreen = false

    @ObservationIgnored let stageActivity = WindowActivity()
    @ObservationIgnored let controlActivity = WindowActivity()

    @ObservationIgnored private var stageWindow: NSWindow?
    @ObservationIgnored private var controlWindow: NSWindow?
    @ObservationIgnored private var preferredStageID: UInt32?
    /// True while macOS is animating into or out of full screen.
    @ObservationIgnored private var isTransitioning = false
    /// Set when windows must be re-placed once the stage is able to move.
    @ObservationIgnored private var needsPlacement = false
    @ObservationIgnored private var screenChange: Task<Void, Never>?
    /// Told whether the main window has the keyboard, which only the window in use has. Setting
    /// this reports the current answer at once.
    @ObservationIgnored var onStageFocusChange: (Bool) -> Void = { _ in } {
        didSet { onStageFocusChange(stageWindow?.isKeyWindow ?? false) }
    }

    /// With `showWindows` false the windows are made but kept out of sight (a quiet start at login).
    /// They are arranged and shown the first time anything asks for them.
    func start(stage: some View, control: some View, showWindows: Bool = true) {
        stageWindow = makeStageWindow(content: stage)
        controlWindow = makeControlWindow(content: control)
        hasBeenShown = showWindows

        NotificationCenter.default.addObserver(
            self, selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        refreshDisplays()
        if showWindows { arrange() }
    }

    // MARK: - Commands

    /// False after a quiet start, until the windows are first shown.
    @ObservationIgnored private var hasBeenShown = true

    /// Places and shows the windows if they have never been shown.
    private func revealIfNeeded() {
        guard !hasBeenShown else { return }
        arrange()
    }

    /// Moves both windows to where the current plan says they belong.
    func arrange() {
        guard let stageWindow, plan != nil else { return }
        hasBeenShown = true
        needsPlacement = true
        stageWindow.makeKeyAndOrderFront(nil)
        showControlPanel()

        if isTransitioning { return }  // Resumes when the transition ends.
        if isStageFullScreen {
            stageWindow.toggleFullScreen(nil)  // Resumes in windowDidExitFullScreen.
        } else {
            place()
        }
    }

    func moveStageToNextDisplay() {
        guard let plan, displays.count > 1,
              let index = displays.firstIndex(where: { $0.id == plan.stage.id }) else { return }
        moveStage(to: displays[(index + 1) % displays.count].id)
    }

    func moveStage(to displayID: UInt32) {
        preferredStageID = displayID
        refreshDisplays()
        arrange()
    }

    func toggleStageFullScreen() {
        guard !isTransitioning else { return }
        revealIfNeeded()
        stageWindow?.makeKeyAndOrderFront(nil)
        stageWindow?.toggleFullScreen(nil)
    }

    func showStage() {
        revealIfNeeded()
        stageWindow?.makeKeyAndOrderFront(nil)
    }

    /// Brings STARK LAB in front of whichever app is being used.
    func bringForward() {
        revealIfNeeded()
        NSApp.unhide(nil)
        if stageWindow?.isMiniaturized == true { stageWindow?.deminiaturize(nil) }
        stageWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        // macOS can refuse when a background app activates itself. Asking it to
        // open this app, as clicking the Dock icon does, also brings it forward.
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(
            at: Bundle.main.bundleURL, configuration: configuration, completionHandler: nil)
    }

    func showControlPanel() {
        revealIfNeeded()
        controlWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Placement

    private func place() {
        guard needsPlacement, let plan, let stageWindow, let controlWindow else { return }
        needsPlacement = false

        stageWindow.setFrame(plan.stage.visibleFrame, display: true)
        placeControlWindow(controlWindow, plan: plan)

        // Full screen on a second monitor only leaves the other screen usable when
        // "Displays have separate Spaces" is on (the macOS default).
        if plan.isMultiDisplay && NSScreen.screensHaveSeparateSpaces {
            stageWindow.toggleFullScreen(nil)
        }
        controlWindow.makeKeyAndOrderFront(nil)
    }

    private func placeControlWindow(_ window: NSWindow, plan: DisplayPlan) {
        let area = plan.control.visibleFrame
        let width = min(window.frame.width, area.width)
        let height = min(window.frame.height, area.height)
        let origin: CGPoint
        if plan.isMultiDisplay {
            origin = CGPoint(x: area.midX - width / 2, y: area.midY - height / 2)
        } else {
            // One screen: tuck it into the lower left, clear of the conversation.
            origin = CGPoint(x: area.minX + 24, y: area.minY + 24)
        }
        window.setFrame(CGRect(origin: origin, size: CGSize(width: width, height: height)),
                        display: true)
    }

    // MARK: - Screens

    private func refreshDisplays() {
        displays = NSScreen.screens.compactMap(DisplayDescriptor.init(screen:))
        plan = DisplayPlan.make(displays: displays, preferredStageID: preferredStageID)
    }

    @objc private func screenParametersChanged() {
        // macOS posts several of these while a monitor settles.
        screenChange?.cancel()
        screenChange = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self else { return }
            let previous = self.plan
            self.refreshDisplays()
            // Ignore changes such as the Dock resizing; only move for real ones.
            if !Self.samePlacement(previous, self.plan) { self.arrange() }
        }
    }

    private static func samePlacement(_ a: DisplayPlan?, _ b: DisplayPlan?) -> Bool {
        a?.stage.id == b?.stage.id && a?.stage.frame == b?.stage.frame
            && a?.control.id == b?.control.id && a?.control.frame == b?.control.frame
    }

    // MARK: - Window construction

    private func makeStageWindow(content: some View) -> NSWindow {
        let window = makeWindow(
            title: "STARK LAB", size: CGSize(width: 1280, height: 800),
            minSize: CGSize(width: 720, height: 560), content: content)
        window.titleVisibility = .hidden
        window.collectionBehavior = [.fullScreenPrimary]
        return window
    }

    private func makeControlWindow(content: some View) -> NSWindow {
        let window = makeWindow(
            title: "STARK LAB Control", size: CGSize(width: 400, height: 720),
            minSize: CGSize(width: 360, height: 520), content: content)
        window.collectionBehavior = [.fullScreenAuxiliary]
        return window
    }

    private func makeWindow(
        title: String, size: CGSize, minSize: CGSize, content: some View
    ) -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = title
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(Theme.background)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed

        let hosting = NSHostingView(rootView: content)
        hosting.sizingOptions = []  // The window decides its size, not the content.
        window.contentView = hosting
        window.contentMinSize = minSize
        window.delegate = self
        return window
    }

    // MARK: - NSWindowDelegate

    func windowDidBecomeKey(_ notification: Notification) {
        if notification.object as? NSWindow === stageWindow { onStageFocusChange(true) }
    }

    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === stageWindow { onStageFocusChange(false) }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        let activity = window === stageWindow ? stageActivity : controlActivity
        activity.isVisible = window.occlusionState.contains(.visible)
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        isTransitioning = true
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        isTransitioning = false
        isStageFullScreen = true
        if needsPlacement {
            stageWindow?.toggleFullScreen(nil)
        } else if plan?.isMultiDisplay == true {
            controlWindow?.makeKeyAndOrderFront(nil)  // Keep typing on the MacBook.
        }
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        isTransitioning = true
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        isTransitioning = false
        isStageFullScreen = false
        place()
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        isTransitioning = false
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        isTransitioning = false
    }
}

private extension DisplayDescriptor {
    init?(screen: NSScreen) {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let number = screen.deviceDescription[key] as? NSNumber else { return nil }
        let id = number.uint32Value
        self.init(
            id: id, name: screen.localizedName, frame: screen.frame,
            visibleFrame: screen.visibleFrame, isBuiltIn: CGDisplayIsBuiltin(id) != 0)
    }
}
