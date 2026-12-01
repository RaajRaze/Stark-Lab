import AppKit
@preconcurrency import ApplicationServices
import Observation
import StarkLabCore

/// Starts a song by double-clicking its title in the Music app.
///
/// macOS's Accessibility permission would let an app control any app. This code
/// only ever reads Music's windows, and only clicks a point that macOS confirms
/// belongs to Music. Off until the user switches it on.
@MainActor
@Observable
final class MusicAutoPlayer {
    private static let enabledKey = "musicAutoPlay"
    static let musicBundleID = "com.apple.Music"

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            if isEnabled && !oldValue { requestPermission() }
        }
    }

    private(set) var hasPermission = AXIsProcessTrusted()
    /// What the last attempt found, to help when it doesn't work. Counts only.
    private(set) var lastAttempt: String?

    init() {
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    func refreshPermission() {
        hasPermission = AXIsProcessTrusted()
    }

    /// Shows macOS's own prompt. Only the user can grant the permission.
    private func requestPermission() {
        // The value of kAXTrustedCheckOptionPrompt.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        hasPermission = AXIsProcessTrustedWithOptions(options)
    }

    func play(songTitled title: String) async throws -> AutoPlayAttempt {
        guard isEnabled else { return .off }
        refreshPermission()
        guard hasPermission else {
            lastAttempt = "Accessibility permission isn't granted."
            return .needsPermission
        }

        var summary = "Music wasn't running."
        // The page takes a moment to load, so look repeatedly for a while.
        for attempt in 1...16 {
            try await Task.sleep(for: .milliseconds(500))
            guard let music = NSRunningApplication.runningApplications(
                withBundleIdentifier: Self.musicBundleID).first else { continue }
            let pid = music.processIdentifier
            let search = await Task.detached { MusicScreen.find(title: title, in: pid) }.value
            summary = search.summary

            // Give the page time to finish loading before accepting a lone match
            // that isn't in a list or highlighted.
            guard let index = AutoPlay.choose(among: search.matches.map(\.kind)),
                  attempt >= 4,
                  attempt >= 10 || search.matches[index].kind.isInRow
                    || search.matches[index].kind.isSelected
            else { continue }

            try Task.checkCancellation()
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.musicBundleID else {
                summary += " Music wasn't in front."
                continue
            }
            let point = search.matches[index].point
            guard MusicScreen.belongs(point, to: pid) else {
                summary += " The title was covered by something else."
                continue
            }
            MusicScreen.doubleClick(at: point)
            lastAttempt = "Double-clicked the title. \(summary)"
            return .clicked
        }
        lastAttempt = "Didn't click. \(summary)"
        return .notClicked("I couldn't pick out the song on Music's screen.")
    }
}

/// Reads Music's windows through the Accessibility interface.
private enum MusicScreen {
    struct Match: Sendable {
        let kind: TitleOnScreen
        /// The middle of the text, in screen coordinates.
        let point: CGPoint
    }

    struct Search: Sendable {
        var matches: [Match] = []
        var windows = 0
        var examined = 0

        var summary: String {
            "Windows: \(windows), items checked: \(examined), title matches: \(matches.count), "
                + "in a list: \(matches.count { $0.kind.isInRow }), "
                + "highlighted: \(matches.count { $0.kind.isSelected })."
        }
    }

    private static let maximumItems = 6000
    private static let maximumDepth = 40

    static func find(title: String, in pid: pid_t) -> Search {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 1)
        var search = Search()
        // Only the front window: the one the link opened in.
        let focused = value(application, kAXFocusedWindowAttribute) ?? value(application, kAXMainWindowAttribute)
        guard let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return search }
        let window = focused as! AXUIElement
        search.windows = 1
        let bounds = frame(window)
        walk(window, title: title, window: bounds, depth: 0, inRow: false, selected: false, into: &search)
        return search
    }

    private static func walk(
        _ element: AXUIElement, title: String, window: CGRect?, depth: Int,
        inRow: Bool, selected: Bool, into search: inout Search
    ) {
        guard depth < maximumDepth, search.examined < maximumItems else { return }
        search.examined += 1

        let role = value(element, kAXRoleAttribute) as? String ?? ""
        // Not song lists: the toolbar holds the "now playing" title.
        if role == kAXToolbarRole || role == kAXMenuBarRole { return }
        let inRow = inRow || role == kAXRowRole || role == kAXCellRole
        let selected = selected || (value(element, kAXSelectedAttribute) as? Bool ?? false)

        let texts = [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute]
            .compactMap { value(element, $0) as? String }
        let children = value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []

        // Only text itself, not a container that merely repeats its label.
        if children.isEmpty, texts.contains(where: { AutoPlay.isTitle($0, of: title) }),
           let area = frame(element), area.width > 1, area.height > 1,
           window?.contains(CGPoint(x: area.midX, y: area.midY)) ?? true {
            search.matches.append(Match(
                kind: TitleOnScreen(isInRow: inRow, isSelected: selected),
                point: CGPoint(x: area.midX, y: area.midY)))
        }
        for child in children {
            walk(child, title: title, window: window, depth: depth + 1,
                 inRow: inRow, selected: selected, into: &search)
        }
    }

    /// True if what's at this point on screen is part of Music.
    static func belongs(_ point: CGPoint, to pid: pid_t) -> Bool {
        var element: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(
            AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element)
        guard result == .success, let element else { return false }
        var owner: pid_t = 0
        return AXUIElementGetPid(element, &owner) == .success && owner == pid
    }

    /// Double-clicks, then puts the pointer back where it was.
    static func doubleClick(at point: CGPoint) {
        let original = CGEvent(source: nil)?.location
        let source = CGEventSource(stateID: .combinedSessionState)
        for click in 1...2 {
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                let event = CGEvent(mouseEventSource: source, mouseType: type,
                                    mouseCursorPosition: point, mouseButton: .left)
                event?.setIntegerValueField(.mouseEventClickState, value: Int64(click))
                event?.post(tap: .cghidEventTap)
            }
        }
        if let original {
            usleep(150_000)
            CGWarpMouseCursorPosition(original)
        }
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success
            ? result : nil
    }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = value(element, kAXPositionAttribute),
              let size = value(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(),
              CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: origin, size: dimensions)
    }
}
