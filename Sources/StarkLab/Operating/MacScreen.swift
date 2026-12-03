import AppKit
import ApplicationServices
import StarkLabCore
import os

/// Reads and operates the front window through macOS Accessibility.
///
/// It presses named controls and inserts text into fields. It never moves the mouse, and the only
/// keys it can press are the few in `ControlKey`. What may be done is decided before this is
/// called, by the rules in the core.
actor MacScreen: MacOperating {
    enum Problem: LocalizedError {
        case noWindow
        case changed
        case refused(String)

        var errorDescription: String? {
            switch self {
            case .noWindow: "I couldn't read a window there."
            case .changed: "The screen changed, so I didn't touch it."
            case .refused(let what): "The app didn't accept \(what)."
            }
        }
    }

    private static let maximumElements = 180
    private static let maximumVisited = 6_000
    private static let maximumDepth = 70  // Web pages nest deeply.
    private static let log = Logger(subsystem: "com.starklab.assistant", category: "control")

    private let opener: any ApplicationOpening
    /// What the last look found, by the number it was given.
    private var found: [Int: AXUIElement] = [:]
    private var lookedAt: pid_t = 0

    init(opener: any ApplicationOpening) {
        self.opener = opener
    }

    func isAllowedToControl() async -> Bool {
        if AXIsProcessTrusted() { return true }
        // Shows macOS's own prompt; only the user can grant the permission.
        return AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    func frontApp() async -> FrontApp? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return FrontApp(name: app.localizedName ?? "that app", bundleID: app.bundleIdentifier ?? "")
    }

    private func frontApplication() throws -> (NSRunningApplication, AXUIElement) {
        guard let app = NSWorkspace.shared.frontmostApplication else { throw Problem.noWindow }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 1)
        return (app, element)
    }

    // MARK: - Reading

    func look() async throws -> ScreenSnapshot {
        let (app, application) = try frontApplication()
        // Browsers and Electron apps only describe their pages to assistive tools that ask.
        AXUIElementSetAttributeValue(application, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(application, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        guard let window = Self.element(application, kAXFocusedWindowAttribute)
                ?? Self.element(application, kAXMainWindowAttribute) else { throw Problem.noWindow }

        found = [:]
        lookedAt = app.processIdentifier
        let began = ContinuousClock.now
        let windowFrame = Self.frame(window)
        var candidates: [(node: AXUIElement, element: ScreenElement, popup: Bool, visible: Bool)] = []
        var visited = 0
        var cutShort = false

        // Everything is gathered first, so that what matters isn't lost for being late in the page.
        func visit(_ node: AXUIElement, depth: Int, inDialog: Bool, inPopup: Bool) {
            guard depth < Self.maximumDepth, visited < Self.maximumVisited else {
                cutShort = true
                return
            }
            visited += 1
            let role = Self.string(node, kAXRoleAttribute)
            let subrole = Self.string(node, kAXSubroleAttribute)
            // Alerts need a yes before their buttons are pressed. A web page's ordinary
            // pop-up (a preview, a menu) is only listed first.
            let inDialog = inDialog || role == "AXSheet" || subrole == "AXDialog"
                || subrole == "AXSystemDialog" || subrole == "AXApplicationAlertDialog"
            let inPopup = inPopup || (depth > 0 && (inDialog || subrole == "AXApplicationDialog"))
            if let described = Self.describe(node, number: 0, inDialog: inDialog, inPopup: inPopup) {
                var visible = true
                if let windowFrame, let area = Self.frame(node) {
                    visible = area.width > 1 && area.height > 1 && area.intersects(windowFrame)
                }
                candidates.append((node, described, inPopup, visible))
            }
            for child in Self.value(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                visit(child, depth: depth + 1, inDialog: inDialog, inPopup: inPopup)
            }
        }
        visit(window, depth: 0, inDialog: false, inPopup: false)

        let kept = ScreenOrder.arrange(
            candidates.map { (popup: $0.popup, visible: $0.visible) }, limit: Self.maximumElements)
        var elements: [ScreenElement] = []
        for (offset, index) in kept.enumerated() {
            let item = candidates[index]
            elements.append(item.element.numbered(offset + 1))
            found[offset + 1] = item.node
        }
        Self.log.notice("""
            Read the window in \(String(describing: ContinuousClock.now - began), privacy: .public): \
            \(visited, privacy: .public) visited, \(candidates.count, privacy: .public) of interest, \
            \(candidates.filter(\.popup).count, privacy: .public) in a pop-up
            """)

        return ScreenSnapshot(
            app: FrontApp(name: app.localizedName ?? "that app", bundleID: app.bundleIdentifier ?? ""),
            windowTitle: Self.string(window, kAXTitleAttribute), elements: elements,
            isCutShort: cutShort || candidates.count > elements.count)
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

    /// The first few pieces of text inside an element, a few levels down.
    private static func innerText(_ node: AXUIElement, depth: Int = 0) -> [String] {
        guard depth < 4 else { return [] }
        var texts: [String] = []
        for child in (value(node, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(8) {
            let own = string(child, kAXValueAttribute)
            let name = own.isEmpty ? string(child, kAXDescriptionAttribute) : own
            texts += name.isEmpty ? innerText(child, depth: depth + 1) : [name]
            if texts.count >= 3 { break }
        }
        return Array(texts.prefix(3))
    }

    private static let roles = [
        "AXButton": "button", "AXTextField": "text field", "AXTextArea": "text area", "AXCheckBox": "checkbox",
        "AXRadioButton": "option", "AXPopUpButton": "pop-up menu", "AXMenuButton": "menu button",
        "AXMenuItem": "menu item", "AXLink": "link", "AXComboBox": "combo box", "AXStaticText": "text",
        "AXHeading": "heading", "AXCell": "cell", "AXDisclosureTriangle": "disclosure",
    ]

    /// Nil for the containers and decorations that aren't worth listing.
    private static func describe(
        _ node: AXUIElement, number: Int, inDialog: Bool, inPopup: Bool = false
    ) -> ScreenElement? {
        let axRole = string(node, kAXRoleAttribute)
        guard var role = roles[axRole] else { return nil }
        let isSecure = string(node, kAXSubroleAttribute) == "AXSecureTextField"
        let canType = ["AXTextField", "AXTextArea", "AXComboBox"].contains(axRole) && !isSecure
        var actions: CFArray?
        let canPress = AXUIElementCopyActionNames(node, &actions) == .success
            && ((actions as? [String])?.contains(kAXPressAction) ?? false)

        var label = ""
        for attribute in [kAXTitleAttribute, kAXDescriptionAttribute] {
            label = string(node, attribute)
            if !label.isEmpty { break }
        }
        if label.isEmpty, let title = element(node, kAXTitleUIElementAttribute) {
            label = string(title, kAXValueAttribute)
        }
        if label.isEmpty { label = string(node, kAXPlaceholderValueAttribute) }
        if label.isEmpty { label = string(node, kAXHelpAttribute) }
        // A button's or link's name is sometimes only the text inside it.
        if label.isEmpty, canPress, !canType { label = innerText(node).joined(separator: " ") }

        // A password field's contents are never read.
        let contents = isSecure ? "" : string(node, kAXValueAttribute)
        if isSecure { role = "password field" }
        if ["AXStaticText", "AXHeading", "AXCell"].contains(axRole), label.isEmpty, contents.isEmpty { return nil }

        var selected = 0
        if canType, let range = value(node, kAXSelectedTextRangeAttribute), CFGetTypeID(range) == AXValueGetTypeID() {
            var chosen = CFRange()
            if AXValueGetValue(range as! AXValue, .cfRange, &chosen) { selected = chosen.length }
        }
        return ScreenElement(
            id: number, role: role, label: String(label.prefix(200)), value: String(contents.prefix(1_000)),
            isSecure: isSecure, canPress: canPress, canType: canType, selectedLength: selected, inDialog: inDialog,
            inPopup: inPopup)
    }

    func focusedElement() async -> ScreenElement? {
        guard let (_, application) = try? frontApplication(),
              let focused = Self.element(application, kAXFocusedUIElementAttribute) else { return nil }
        return Self.describe(focused, number: 0, inDialog: false)
    }

    func pageAddress() async -> String? {
        guard let (_, application) = try? frontApplication(),
              let window = Self.element(application, kAXFocusedWindowAttribute) else { return nil }
        // The web area is found breadth first: it is near the top, above the page's thousands of items.
        var queue = [window]
        var visited = 0
        while !queue.isEmpty, visited < 600 {
            let node = queue.removeFirst()
            visited += 1
            if Self.string(node, kAXRoleAttribute) == "AXWebArea" {
                return (Self.value(node, kAXURLAttribute) as? URL)?.absoluteString
            }
            queue += Self.value(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        return nil
    }

    // MARK: - Acting

    func open(_ application: InstalledApplication) async throws {
        try await opener.open(application)
        try await Task.sleep(for: .milliseconds(1_200))  // Time for its window to appear.
    }

    func openWebsite(_ url: URL) async throws {
        guard url.scheme == "https" else { throw Problem.refused("that address") }
        _ = await MainActor.run { NSWorkspace.shared.open(url) }
        try await Task.sleep(for: .milliseconds(1_500))
    }

    /// The element from the last look, provided it is still what the rules were asked about.
    private func current(_ element: ScreenElement) throws -> AXUIElement {
        guard let node = found[element.id], NSWorkspace.shared.frontmostApplication?.processIdentifier == lookedAt,
              let now = Self.describe(node, number: element.id, inDialog: element.inDialog),
              now.label == element.label, now.role == element.role,
              now.selectedLength == element.selectedLength else { throw Problem.changed }
        return node
    }

    func click(_ element: ScreenElement) async throws {
        let node = try current(element)
        if element.canPress {
            guard AXUIElementPerformAction(node, kAXPressAction as CFString) == .success else {
                throw Problem.refused("the click")
            }
        } else {
            guard AXUIElementSetAttributeValue(node, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
            else { throw Problem.refused("the cursor") }
        }
        try await Task.sleep(for: .milliseconds(600))
    }

    func type(_ text: String, into element: ScreenElement) async throws -> Bool {
        let node = try current(element)
        AXUIElementSetAttributeValue(node, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        // Inserted at the cursor, not typed as keys, so nothing in it can act as a shortcut or send.
        guard AXUIElementSetAttributeValue(node, kAXSelectedTextAttribute as CFString, text as CFString) == .success
        else { throw Problem.refused("the text") }
        try await Task.sleep(for: .milliseconds(300))
        return Self.string(node, kAXValueAttribute).contains(text)
    }

    func press(_ key: ControlKey) async throws {
        guard let app = NSWorkspace.shared.frontmostApplication else { throw Problem.noWindow }
        let (code, flags): (CGKeyCode, CGEventFlags) = switch key {
        case .returnKey: (36, [])
        case .tab: (48, [])
        case .escape: (53, [])
        case .left: (123, [])
        case .right: (124, [])
        case .down: (125, [])
        case .up: (126, [])
        case .pageUp: (116, [])
        case .pageDown: (121, [])
        case .new: (45, .maskCommand)
        case .save: (1, .maskCommand)
        }
        // A private source, so keys the user is holding aren't mixed in.
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = flags
            event?.postToPid(app.processIdentifier)
        }
        try await Task.sleep(for: .milliseconds(600))
    }

    // MARK: - Accessibility values

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String {
        value(element, attribute) as? String ?? ""
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let result = value(element, attribute), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return (result as! AXUIElement)
    }
}

private extension ScreenElement {
    func numbered(_ number: Int) -> ScreenElement {
        ScreenElement(
            id: number, role: role, label: label, value: value, isSecure: isSecure, canPress: canPress,
            canType: canType, selectedLength: selectedLength, inDialog: inDialog, inPopup: inPopup)
    }
}
