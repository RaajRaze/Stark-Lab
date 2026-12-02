import AppKit
@preconcurrency import ApplicationServices
import Observation
import StarkLabCore

/// Chooses a profile on Netflix's "Who's watching?" screen in the front browser.
///
/// It reads the page through the Accessibility interface and presses one item.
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
            let look = await Task.detached { NetflixScreen.look(for: name, in: pid, press: true) }.value
            seen = look.summary
            sawPicker = sawPicker || look.pickerShown
            guard look.pickerShown else { continue }

            if look.pressed {
                try Task.checkCancellation()
                for _ in 1...12 {
                    try await Task.sleep(for: .milliseconds(500))
                    let after = await Task.detached { NetflixScreen.look(for: name, in: pid, press: false) }.value
                    if !after.pickerShown {
                        lastAttempt = "Pressed it and the profile screen went away. \(seen) \(trail())"
                        return .selected
                    }
                }
                lastAttempt = "Pressed it, but the profile screen stayed. \(seen) \(trail())"
                return .unconfirmed
            }
            // The screen is here but nothing could be pressed: stop looking.
            lastAttempt = "Didn't press. \(seen) \(trail())"
            return .notFound(look.matches > 1
                ? "More than one item matched that name."
                : "The screen showed no profile with that name.")
        }
        lastAttempt = "Didn't press. \(seen) \(trail())"
        return .notFound(sawPicker
            ? "The profile screen didn't settle."
            : "I didn't see Netflix's “Who's watching?” screen. Netflix may be asking you to "
                + "sign in, or may already be in a profile.")
    }
}

/// Reads a browser's front window.
private enum NetflixScreen {
    struct Look: Sendable {
        var pickerShown = false
        var matches = 0
        var pressed = false
        var examined = 0
        // Diagnostics, all counts or yes/no:
        var windowFound = false
        var manualAccessibility = "n/a"
        var webAreas = 0
        var pageItems = 0
        var watchingMentions = 0
        var hitLimit = false

        var summary: String {
            "Window: \(windowFound ? "found" : "not found"), manual accessibility: \(manualAccessibility), "
                + "items checked: \(examined)\(hitLimit ? " (limit reached)" : ""), "
                + "web areas: \(webAreas), items in page: \(pageItems), "
                + "mentions of \"watching\": \(watchingMentions), "
                + "profile screen: \(pickerShown ? "yes" : "no"), matching profiles: \(matches)."
        }
    }

    private static let maximumItems = 25_000
    private static let maximumDepth = 80

    private struct Walk {
        var look = Look()
        var targets: [AXUIElement] = []
    }

    static func look(for name: String, in pid: pid_t, press: Bool) -> Look {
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
        visit(window as! AXUIElement, name: name, depth: 0, inPage: false, pressable: nil, walk: &walk)

        // Exactly one profile, on a screen with the right heading.
        if press, walk.look.pickerShown, walk.targets.count == 1 {
            walk.look.pressed = AXUIElementPerformAction(walk.targets[0], kAXPressAction as CFString) == .success
        }
        walk.look.matches = walk.targets.count
        return walk.look
    }

    private static func visit(
        _ element: AXUIElement, name: String, depth: Int, inPage: Bool,
        pressable: AXUIElement?, walk: inout Walk
    ) {
        guard depth < maximumDepth, walk.look.examined < maximumItems else {
            walk.look.hitLimit = true
            return
        }
        walk.look.examined += 1

        let role = value(element, kAXRoleAttribute) as? String ?? ""
        // The browser's own buttons, such as its profile button, are not the page.
        if role == "AXWebArea" { walk.look.webAreas += 1 }
        let inPage = inPage || role == "AXWebArea"
        let closest = canPress(element) ? element : pressable

        if inPage {
            walk.look.pageItems += 1
            let texts = [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute]
                .compactMap { value(element, $0) as? String }
            if texts.contains(where: { $0.localizedCaseInsensitiveContains("watching") }) {
                walk.look.watchingMentions += 1
            }
            if texts.contains(where: NetflixProfile.isPickerHeading) { walk.look.pickerShown = true }
            if texts.contains(where: { NetflixProfile.isProfile($0, named: name) }), let target = closest,
               !walk.targets.contains(where: { CFEqual($0, target) }) {
                walk.targets.append(target)
            }
        }
        for child in value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            visit(child, name: name, depth: depth + 1, inPage: inPage, pressable: closest, walk: &walk)
        }
    }

    private static func canPress(_ element: AXUIElement) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success,
              let actions = names as? [String] else { return false }
        return actions.contains(kAXPressAction)
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success
            ? result : nil
    }
}
