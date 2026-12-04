import AppKit
@preconcurrency import ApplicationServices
import Observation
import StarkLabCore

/// Chooses a profile on Netflix's "Who's watching?" screen in the front browser.
///
/// It reads the page through the Accessibility interface and presses one item. Browsers expose
/// that item differently (Safari calls even plain text pressable), so if the screen stays up it
/// tries the profile's link, then the nearest pressable item, then a mouse click on the profile.
/// It never types, never reads anything but names on that screen, and never
/// handles passwords or profile PINs.
@MainActor
@Observable
final class NetflixProfilePicker {
    private static let enabledKey = "chooseNetflixProfiles"
    /// Only these are treated as browsers, so nothing else is ever pressed.
    private static let browsers: Set<String> = [
        "com.google.Chrome", "com.apple.Safari", "com.microsoft.edgemac", "com.brave.Browser",
        "company.thebrowser.Browser", "org.mozilla.firefox", "com.operasoftware.Opera",
    ]

    var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }

    private(set) var hasPermission = AXIsProcessTrusted()
    /// What the last attempt saw, as counts only.
    private(set) var lastAttempt: String?

    init() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    func refreshPermission() {
        hasPermission = AXIsProcessTrusted()
    }

    func choose(profile name: String) async throws -> ProfileChoice {
        guard isEnabled else { return .off }
        refreshPermission()
        guard hasPermission else {
            // Shows macOS's own prompt; only the user can grant the permission.
            hasPermission = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            lastAttempt = "Accessibility permission isn't granted."
            return .needsPermission
        }

        var seen = "No browser was in front."
        var sawPicker = false
        var sawNetflix = false
        var looksWithoutPicker = 0
        // Diagnostics: bundle identifiers of the front apps (never their contents).
        var frontApps: [String] = []
        var browserLooks = 0
        func trail() -> String {
            "Front apps: \(frontApps.isEmpty ? "none" : frontApps.joined(separator: ", ")). "
                + "Looked in a browser \(browserLooks) times."
        }
        // The page takes a while to load, so look repeatedly for up to 20 seconds.
        for _ in 1...40 {
            try await Task.sleep(for: .milliseconds(500))
            let front = NSWorkspace.shared.frontmostApplication
            let frontID = front?.bundleIdentifier ?? "unknown"
            if !frontApps.contains(frontID), frontApps.count < 6 { frontApps.append(frontID) }
            guard let browser = front,
                  let id = browser.bundleIdentifier, Self.browsers.contains(id) else { continue }
            browserLooks += 1
            let pid = browser.processIdentifier
            let look = await Task.detached { NetflixScreen.look(for: name, in: pid, method: .look) }.value
            seen = look.summary
            sawPicker = sawPicker || look.pickerShown
            sawNetflix = sawNetflix || look.onNetflix
            // A full Netflix page that doesn't ask, several looks running: it's in a profile.
            looksWithoutPicker = look.onNetflix && !look.pickerShown && look.pageItems > 300
                ? looksWithoutPicker + 1 : 0
            if looksWithoutPicker >= 6 && !sawPicker {
                lastAttempt = "No profile screen. \(seen) \(trail())"
                return .noPicker
            }
            guard look.pickerShown else { continue }

            guard look.matches == 1 else {
                // The screen is here but nothing can safely be pressed: stop looking.
                lastAttempt = "Didn't press. \(seen) \(trail())"
                return .notFound(look.matches > 1
                    ? "More than one item matched that name."
                    : "The screen showed no profile with that name.")
            }
            return try await select(name, in: pid, seen: seen, trail: trail())
        }
        lastAttempt = "Didn't press. \(seen) \(trail())"
        if sawPicker { return .notFound("The profile screen didn't settle.") }
        if sawNetflix { return .noPicker }
        return .notFound("I couldn't see Netflix in a browser.")
    }

    /// Tries each way of choosing the profile until the "Who's watching?" screen goes away.
    private func select(_ name: String, in pid: pid_t, seen: String, trail: String) async throws -> ProfileChoice {
        var tried: [String] = []
        for method in [NetflixScreen.Method.pressLink, .pressNearest, .click] {
            try Task.checkCancellation()
            // Only ever act while that browser is still the app in front.
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { break }
            let look = await Task.detached { NetflixScreen.look(for: name, in: pid, method: method) }.value
            if !look.pickerShown, !tried.isEmpty {
                lastAttempt = "Chosen after trying: \(tried.joined(separator: ", ")). \(seen) \(trail)"
                return .selected
            }
            guard look.performed else { continue }
            tried.append(method.rawValue)

            // Give the page time to change before trying anything else.
            for _ in 1...(method == .click ? 12 : 7) {
                try await Task.sleep(for: .milliseconds(500))
                let after = await Task.detached { NetflixScreen.look(for: name, in: pid, method: .look) }.value
                if !after.pickerShown {
                    lastAttempt = "Chosen after trying: \(tried.joined(separator: ", ")). \(seen) \(trail)"
                    return .selected
                }
            }
        }
        if tried.isEmpty {
            lastAttempt = "Found it but couldn't press or click it. \(seen) \(trail)"
            return .notFound("The browser wouldn't let me press it.")
        }
        lastAttempt = "The profile screen stayed after trying: \(tried.joined(separator: ", ")). \(seen) \(trail)"
        return .unconfirmed
    }
}

/// Reads a browser's front window.
private enum NetflixScreen {
    /// What to do once the profile has been found.
    enum Method: String, Sendable {
        case look = "nothing"
        case pressLink = "pressing its link"
        case pressNearest = "pressing the item"
        case click = "clicking it"
    }

    /// One place the name appears, with what could be pressed around it.
    private struct Match {
        let text: AXUIElement
        let link: AXUIElement?
        let pressable: AXUIElement?
        /// Two texts inside the same link or button are one profile.
        var identity: AXUIElement { link ?? pressable ?? text }
    }

    struct Look: Sendable {
        var pickerShown = false
        var matches = 0
        var performed = false
        var examined = 0
        var target = "none"
        // Diagnostics, all counts or yes/no:
        var windowFound = false
        var manualAccessibility = "n/a"
        var webAreas = 0
        /// The window shows a page on netflix.com.
        var onNetflix = false
        var pageItems = 0
        var watchingMentions = 0
        var hitLimit = false

        var summary: String {
            "Window: \(windowFound ? "found" : "not found"), manual accessibility: \(manualAccessibility), "
                + "items checked: \(examined)\(hitLimit ? " (limit reached)" : ""), "
                + "web areas: \(webAreas), items in page: \(pageItems), "
                + "mentions of \"watching\": \(watchingMentions), "
                + "profile screen: \(pickerShown ? "yes" : "no"), matching profiles: \(matches), "
                + "found as: \(target)."
        }
    }

    private static let maximumItems = 25_000
    private static let maximumDepth = 80

    private struct Walk {
        var look = Look()
        var targets: [Match] = []
    }

    static func look(for name: String, in pid: pid_t, method: Method) -> Look {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 1)
        // Chrome only builds its page tree for assistive tools that ask for it. Electron-style
        // apps listen for AXManualAccessibility; Chrome itself listens for AXEnhancedUserInterface
        // (what VoiceOver sets). Ask with both, and record how each was answered.
        let manual = AXUIElementSetAttributeValue(application, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let enhanced = AXUIElementSetAttributeValue(application, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)

        var walk = Walk()
        func answer(_ error: AXError) -> String { error == .success ? "set" : "refused (code \(error.rawValue))" }
        walk.look.manualAccessibility = "manual \(answer(manual)), enhanced \(answer(enhanced))"
        guard let window = value(application, kAXFocusedWindowAttribute)
                ?? value(application, kAXMainWindowAttribute),
              CFGetTypeID(window) == AXUIElementGetTypeID() else { return walk.look }
        walk.look.windowFound = true
        visit(window as! AXUIElement, name: name, depth: 0, inPage: false, link: nil, pressable: nil, walk: &walk)
        walk.look.matches = walk.targets.count

        // Act only on exactly one profile, on a screen with the right heading.
        guard walk.look.pickerShown, walk.targets.count == 1, let match = walk.targets.first else { return walk.look }
        let role = { (element: AXUIElement) in value(element, kAXRoleAttribute) as? String ?? "?" }
        walk.look.target = role(match.text) + (match.link.map { " inside \(role($0))" } ?? ", no link around it")

        switch method {
        case .look:
            break
        case .pressLink:
            if let link = match.link { walk.look.performed = press(link) }
        case .pressNearest:
            if let nearest = match.pressable, match.link.map({ !CFEqual($0, nearest) }) ?? true {
                walk.look.performed = press(nearest)
            }
        case .click:
            // The middle of the profile's link, or of its name, and only if that spot is the browser's.
            if let area = frame(match.link ?? match.text), area.width > 1, area.height > 1 {
                let point = CGPoint(x: area.midX, y: area.midY)
                if belongs(point, to: pid) {
                    click(at: point)
                    walk.look.performed = true
                }
            }
        }
        return walk.look
    }

    private static func visit(
        _ element: AXUIElement, name: String, depth: Int, inPage: Bool,
        link: AXUIElement?, pressable: AXUIElement?, walk: inout Walk
    ) {
        guard depth < maximumDepth, walk.look.examined < maximumItems else {
            walk.look.hitLimit = true
            return
        }
        walk.look.examined += 1

        let role = value(element, kAXRoleAttribute) as? String ?? ""
        // The browser's own buttons, such as its profile button, are not the page.
        if role == "AXWebArea" {
            walk.look.webAreas += 1
            if let host = (value(element, kAXURLAttribute) as? URL)?.host(),
               host == "netflix.com" || host.hasSuffix(".netflix.com") { walk.look.onNetflix = true }
        }
        let inPage = inPage || role == "AXWebArea"
        let closest = canPress(element) ? element : pressable
        let closestLink = inPage && (role == "AXLink" || role == "AXButton") ? element : link

        if inPage {
            walk.look.pageItems += 1
            let texts = [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute]
                .compactMap { value(element, $0) as? String }
            if texts.contains(where: { $0.localizedCaseInsensitiveContains("watching") }) {
                walk.look.watchingMentions += 1
            }
            if texts.contains(where: NetflixProfile.isPickerHeading) { walk.look.pickerShown = true }
            if texts.contains(where: { NetflixProfile.isProfile($0, named: name) }) {
                let match = Match(text: element, link: closestLink, pressable: closest)
                if !walk.targets.contains(where: { CFEqual($0.identity, match.identity) }) {
                    walk.targets.append(match)
                }
            }
        }
        for child in value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            visit(child, name: name, depth: depth + 1, inPage: inPage, link: closestLink, pressable: closest, walk: &walk)
        }
    }

    private static func press(_ element: AXUIElement) -> Bool {
        AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    private static func canPress(_ element: AXUIElement) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success,
              let actions = names as? [String] else { return false }
        return actions.contains(kAXPressAction)
    }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = value(element, kAXPositionAttribute), let size = value(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: origin, size: dimensions)
    }

    /// True if what's at this point on screen is part of that browser. A browser draws web pages in
    /// helper processes, so the item's window is checked, not only the item's own process.
    private static func belongs(_ point: CGPoint, to pid: pid_t) -> Bool {
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(
            AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element) == .success,
              let element else { return false }
        var owner: pid_t = 0
        if AXUIElementGetPid(element, &owner) == .success, owner == pid { return true }
        guard let window = value(element, kAXWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID() else {
            return false
        }
        return AXUIElementGetPid(window as! AXUIElement, &owner) == .success && owner == pid
    }

    /// One click, then the pointer goes back where it was.
    private static func click(at point: CGPoint) {
        let original = CGEvent(source: nil)?.location
        let source = CGEventSource(stateID: .combinedSessionState)
        for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            event?.post(tap: .cghidEventTap)
            usleep(60_000)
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
}
