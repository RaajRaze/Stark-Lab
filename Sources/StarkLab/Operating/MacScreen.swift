import AppKit
import ApplicationServices
import StarkLabCore
import os
import ScreenCaptureKit

/// Reads and operates the front window through macOS Accessibility.
///
/// It presses named controls and inserts text into fields. The mouse is moved only to click a spot
/// in a picture of a window that can't be read as text. The only keys it can press are the few in
/// `ControlKey`. What may be done is decided before this is
/// called, by the rules in the core.
actor MacScreen: MacOperating {
    enum Problem: LocalizedError {
        case noWindow
        case changed
        case covered
        case refused(String)

        var errorDescription: String? {
            switch self {
            case .noWindow: "I couldn't read a window there."
            case .changed: "The screen changed, so I didn't touch it."
            case .covered: "Something else is over that spot, so I didn't click."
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
    /// The window in the last picture: whose it was, where, and the picture's size.
    private var pictured: (pid: pid_t, frame: CGRect, width: Int, height: Int)?
    private static let widestPicture: CGFloat = 1_400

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
            inPopup: inPopup,
            url: axRole == "AXLink" ? (value(node, kAXURLAttribute) as? URL)?.absoluteString : nil)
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

    /// The links on the web page at `address`, from whichever Safari window shows it, in the
    /// order they appear. Only the links' addresses are read.
    func safariLinks(onPage address: String) async throws -> [URL] {
        guard AXIsProcessTrusted() else {
            throw ActionError.failed(
                "I searched in Safari, but to open results I need Accessibility permission: System Settings → "
                    + "Privacy & Security → Accessibility → STARK LAB.")
        }
        guard let safari = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first
        else { return [] }
        let application = AXUIElementCreateApplication(safari.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 1)
        // Safari only describes its pages to assistive tools that ask.
        let asked = ["AXManualAccessibility", "AXEnhancedUserInterface"]
        let before = asked.map { Self.value(application, $0) as? Bool ?? false }
        for attribute in asked { AXUIElementSetAttributeValue(application, attribute as CFString, kCFBooleanTrue) }
        // Put back afterwards: while on, Safari describes every page it loads and can be slow to
        // answer, which may be why opening tabs once stalled.
        defer {
            for (attribute, wasOn) in zip(asked, before) where !wasOn {
                AXUIElementSetAttributeValue(application, attribute as CFString, kCFBooleanFalse)
            }
        }

        var links: [URL] = []
        // The description can take a moment to appear after the page has loaded.
        for _ in 0..<8 {
            try Task.checkCancellation()
            let windows = Self.value(application, kAXWindowsAttribute) as? [AXUIElement] ?? []
            for window in windows {
                guard let page = Self.webArea(in: window),
                      let shown = (Self.value(page, kAXURLAttribute) as? URL)?.absoluteString,
                      ResearchPage.isSame(shown, address) else { continue }
                links = Self.links(in: page)
                break
            }
            if links.count > 5 { break }
            try await Task.sleep(for: .milliseconds(500))
        }
        return links
    }

    /// The web page in a window, found breadth first: it is near the top.
    private static func webArea(in window: AXUIElement) -> AXUIElement? {
        var queue = [window]
        var visited = 0
        while !queue.isEmpty, visited < 600 {
            let node = queue.removeFirst()
            visited += 1
            if string(node, kAXRoleAttribute) == "AXWebArea" { return node }
            queue += value(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        return nil
    }

    /// Depth first, so links come out in reading order.
    private static func links(in page: AXUIElement) -> [URL] {
        var found: [URL] = []
        var stack: [(node: AXUIElement, depth: Int)] = [(page, 0)]
        var visited = 0
        while let (node, depth) = stack.popLast(), visited < maximumVisited, found.count < 300 {
            visited += 1
            if string(node, kAXRoleAttribute) == "AXLink", let url = value(node, kAXURLAttribute) as? URL {
                found.append(url)
            }
            guard depth < maximumDepth else { continue }
            let children = value(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
            stack += children.reversed().map { ($0, depth + 1) }
        }
        return found
    }

    func links(containing part: String) async throws -> [ScreenElement] {
        let (app, application) = try frontApplication()
        AXUIElementSetAttributeValue(application, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(application, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        guard let window = Self.element(application, kAXFocusedWindowAttribute)
                ?? Self.element(application, kAXMainWindowAttribute),
              let page = Self.webArea(in: window) else { throw Problem.noWindow }
        found = [:]
        lookedAt = app.processIdentifier
        var wanted: [ScreenElement] = []
        var stack: [(node: AXUIElement, depth: Int)] = [(page, 0)]
        var visited = 0
        // Depth first, so links come out in page order. Only each item's role is read, and the
        // address of links, which is far quicker than describing everything.
        while let (node, depth) = stack.popLast(), visited < Self.maximumVisited, wanted.count < 80 {
            visited += 1
            if Self.string(node, kAXRoleAttribute) == "AXLink",
               (Self.value(node, kAXURLAttribute) as? URL)?.absoluteString.contains(part) == true,
               let element = Self.describe(node, number: wanted.count + 1, inDialog: false) {
                found[element.id] = node
                wanted.append(element)
            }
            guard depth < Self.maximumDepth else { continue }
            let children = Self.value(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
            stack += children.reversed().map { ($0, depth + 1) }
        }
        return wanted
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
        // Why an element was rejected is logged by the name of what differed, never its value.
        func changed(_ what: String) -> Problem {
            Self.log.notice("Element rejected: \(what, privacy: .public)")
            return .changed
        }
        guard let node = found[element.id] else { throw changed("not found") }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == lookedAt else {
            throw changed("another app")
        }
        guard let now = Self.describe(node, number: element.id, inDialog: element.inDialog) else {
            throw changed("gone")
        }
        guard now.label == element.label else { throw changed("label differs") }
        guard now.role == element.role else { throw changed("role differs") }
        guard now.selectedLength == element.selectedLength else { throw changed("selection differs") }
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
        let before = Self.string(node, kAXValueAttribute)
        // Inserted at the cursor, not typed as keys, so nothing in it can act as a shortcut or send.
        let inserted = AXUIElementSetAttributeValue(node, kAXSelectedTextAttribute as CFString, text as CFString)
            == .success
        Self.log.notice("""
            Typing in a \(element.role, privacy: .public), empty: \(before.isEmpty, privacy: .public), \
            insert accepted: \(inserted, privacy: .public)
            """)
        try await Task.sleep(for: .milliseconds(300))
        if Self.string(node, kAXValueAttribute).contains(text) { return typed(by: "inserting") }

        // Some web pages' fields ignore that.
        let line = TypingRules.oneLine(text)
        func untouched() -> Bool {
            TypingRules.mayTryAnotherWay(
                role: element.role, before: before, after: Self.string(node, kAXValueAttribute))
        }
        // Setting the whole contents is only safe where there is nothing to overwrite.
        if untouched(), before.isEmpty {
            try Task.checkCancellation()
            Self.log.notice("Typing: setting the contents")
            AXUIElementSetAttributeValue(node, kAXValueAttribute as CFString, line as CFString)
            try await Task.sleep(for: .milliseconds(300))
            if Self.string(node, kAXValueAttribute).contains(line) { return typed(by: "setting the contents") }
        }
        if untouched() {
            try await pressKeys(for: line, in: node)
            if Self.string(node, kAXValueAttribute).contains(line) { return typed(by: "key presses") }
        }
        Self.log.notice("Typing: no way showed the text")
        guard inserted else { throw Problem.refused("the text") }
        return false
    }

    private func typed(by method: String) -> Bool {
        Self.log.notice("Typing: worked by \(method, privacy: .public)")
        return true
    }

    /// Types as key presses, checking before each piece that the cursor is still in that very
    /// field, so the keys can't act as shortcuts or land anywhere else.
    private func pressKeys(for line: String, in node: AXUIElement) async throws {
        // A private source, so keys the user is holding aren't mixed in.
        let source = CGEventSource(stateID: .privateState)
        let pieces = TypingRules.keyPieces(line)
        Self.log.notice("Typing: key presses, \(pieces.count, privacy: .public) pieces")
        for piece in pieces {
            try Task.checkCancellation()
            guard let (app, application) = try? frontApplication(), app.processIdentifier == lookedAt,
                  let focused = Self.element(application, kAXFocusedUIElementAttribute), CFEqual(focused, node),
                  Self.string(focused, kAXSubroleAttribute) != "AXSecureTextField" else {
                Self.log.notice("Typing: keys stopped, the cursor isn't in that field")
                return
            }
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                event?.flags = []
                if down { event?.keyboardSetUnicodeString(stringLength: piece.count, unicodeString: piece) }
                event?.postToPid(app.processIdentifier)
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        try await Task.sleep(for: .milliseconds(300))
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

    // MARK: - Pictures

    func isAllowedToCapture() async -> Bool {
        // The request shows macOS's own prompt; only the user can grant it.
        CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()
    }

    func capture() async throws -> WindowPicture {
        let (app, application) = try frontApplication()
        guard let window = Self.element(application, kAXFocusedWindowAttribute)
                ?? Self.element(application, kAXMainWindowAttribute),
              let frame = Self.frame(window) else { throw Problem.noWindow }
        pictured = nil
        let taken = try await Self.photograph(pid: app.processIdentifier, near: frame, widest: Self.widestPicture)
        pictured = (app.processIdentifier, taken.frame, taken.width, taken.height)
        return WindowPicture(
            app: FrontApp(name: app.localizedName ?? "that app", bundleID: app.bundleIdentifier ?? ""),
            jpeg: taken.jpeg, width: taken.width, height: taken.height)
    }

    /// That one window, without anything that overlaps it.
    private nonisolated static func photograph(
        pid: pid_t, near frame: CGRect, widest: CGFloat
    ) async throws -> (jpeg: Data, frame: CGRect, width: Int, height: Int) {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        func distance(_ other: CGRect) -> CGFloat {
            abs(other.minX - frame.minX) + abs(other.minY - frame.minY)
                + abs(other.width - frame.width) + abs(other.height - frame.height)
        }
        guard let window = content.windows
            .filter({ $0.owningApplication?.processID == pid && $0.windowLayer == 0 })
            .min(by: { distance($0.frame) < distance($1.frame) }), distance(window.frame) < 60 else {
            throw Problem.noWindow
        }
        let scale = min(1, widest / max(window.frame.width, 1))
        let configuration = SCStreamConfiguration()
        configuration.width = Int(window.frame.width * scale)
        configuration.height = Int(window.frame.height * scale)
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: configuration)
        guard let jpeg = NSBitmapImageRep(cgImage: image)
            .representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else { throw Problem.noWindow }
        return (jpeg, window.frame, image.width, image.height)
    }

    /// The screen point for a spot in the picture, and whatever is there. The window must not have
    /// moved, and what's on top at that point must belong to the same app.
    private func target(x: Int, y: Int) throws -> (point: CGPoint, element: AXUIElement) {
        guard let picture = pictured,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == picture.pid else { throw Problem.changed }
        let application = AXUIElementCreateApplication(picture.pid)
        guard let window = Self.element(application, kAXFocusedWindowAttribute)
                ?? Self.element(application, kAXMainWindowAttribute),
              let now = Self.frame(window),
              abs(now.minX - picture.frame.minX) < 4, abs(now.minY - picture.frame.minY) < 4,
              abs(now.width - picture.frame.width) < 4, abs(now.height - picture.frame.height) < 4
        else { throw Problem.changed }
        let point = CGPoint(
            x: picture.frame.minX + (CGFloat(x) + 0.5) / CGFloat(picture.width) * picture.frame.width,
            y: picture.frame.minY + (CGFloat(y) + 0.5) / CGFloat(picture.height) * picture.frame.height)

        var found: AXUIElement?
        guard picture.frame.contains(point),
              AXUIElementCopyElementAtPosition(
                AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &found) == .success,
              let element = found else { throw Problem.changed }
        // Browsers draw pages in helper processes, so the item's window is checked too.
        var owner: pid_t = 0
        var belongs = AXUIElementGetPid(element, &owner) == .success && owner == picture.pid
        if !belongs, let window = Self.element(element, kAXWindowAttribute) {
            belongs = AXUIElementGetPid(window, &owner) == .success && owner == picture.pid
        }
        guard belongs else { throw Problem.covered }
        return (point, element)
    }

    func spot(x: Int, y: Int) async throws -> (point: CGPoint, element: ScreenElement?) {
        let found = try target(x: x, y: y)
        // The nearest thing that can be pressed, a few levels up from what is exactly there.
        var node: AXUIElement? = found.element
        for _ in 0..<4 {
            guard let current = node else { break }
            if let described = Self.describe(current, number: 0, inDialog: false),
               described.isSecure || described.canPress || described.canType {
                return (found.point, described)
            }
            node = Self.element(current, kAXParentAttribute)
        }
        return (found.point, nil)
    }

    func clickSpot(x: Int, y: Int) async throws {
        try await Task.sleep(for: .milliseconds(150))  // The question and marker must be gone.
        let point = try target(x: x, y: y).point
        let original = CGEvent(source: nil)?.location
        let source = CGEventSource(stateID: .privateState)
        for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(60))
        }
        try? await Task.sleep(for: .milliseconds(200))
        if let original { CGWarpMouseCursorPosition(original) }  // The pointer goes back where it was.
        try await Task.sleep(for: .milliseconds(400))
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
            canType: canType, selectedLength: selectedLength, inDialog: inDialog, inPopup: inPopup, url: url)
    }
}
