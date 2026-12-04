import Foundation

/// One thing in the front window, as STARK read it.
public struct ScreenElement: Equatable, Sendable {
    public let id: Int
    /// "button", "text field", "text" and so on.
    public let role: String
    public let label: String
    public let value: String
    /// A password field. Its contents are never read.
    public let isSecure: Bool
    public let canPress: Bool
    public let canType: Bool
    /// Characters currently selected, which typing would replace.
    public let selectedLength: Int
    public let inDialog: Bool
    /// Part of a pop-up over the window, including a web page's own.
    public let inPopup: Bool
    /// Where a link goes. Used by fixed commands; it isn't part of what a model is shown.
    public let url: String?

    public init(
        id: Int, role: String, label: String = "", value: String = "", isSecure: Bool = false,
        canPress: Bool = false, canType: Bool = false, selectedLength: Int = 0, inDialog: Bool = false,
        inPopup: Bool = false, url: String? = nil
    ) {
        self.id = id
        self.role = role
        self.label = label
        self.value = value
        self.isSecure = isSecure
        self.canPress = canPress
        self.canType = canType
        self.selectedLength = selectedLength
        self.inDialog = inDialog
        self.inPopup = inPopup
        self.url = url
    }
}

public struct FrontApp: Equatable, Sendable {
    public let name: String
    public let bundleID: String

    public init(name: String, bundleID: String) {
        self.name = name
        self.bundleID = bundleID
    }
}

public struct ScreenSnapshot: Equatable, Sendable {
    public let app: FrontApp
    public let windowTitle: String
    public let elements: [ScreenElement]
    public let isCutShort: Bool

    public init(app: FrontApp, windowTitle: String, elements: [ScreenElement], isCutShort: Bool = false) {
        self.app = app
        self.windowTitle = windowTitle
        self.elements = elements
        self.isCutShort = isCutShort
    }
}

/// A picture of the front window, and nothing else on the screen.
public struct WindowPicture: Equatable, Sendable {
    public let app: FrontApp
    public let jpeg: Data
    /// In pixels; `click_at` uses these coordinates.
    public let width: Int
    public let height: Int

    public init(app: FrontApp, jpeg: Data, width: Int, height: Int) {
        self.app = app
        self.jpeg = jpeg
        self.width = width
        self.height = height
    }
}

/// Chooses what to list when a window holds more than fits: a pop-up first, since it is what
/// the user is looking at, then what is on screen, then what would need scrolling to.
public enum ScreenOrder {
    /// Positions of the items to keep, in the order to list them. Each group keeps its own order.
    public static func arrange(_ items: [(popup: Bool, visible: Bool)], limit: Int) -> [Int] {
        let ranked = items.indices.sorted { first, second in
            func rank(_ index: Int) -> Int { items[index].popup ? 0 : (items[index].visible ? 1 : 2) }
            return (rank(first), first) < (rank(second), second)
        }
        return Array(ranked.prefix(limit))
    }
}

/// The only keys STARK will press. There is deliberately no delete, quit or close.
public enum ControlKey: String, CaseIterable, Sendable {
    case returnKey = "return"
    case tab, escape, up, down, left, right
    case pageUp = "page_up"
    case pageDown = "page_down"
    case new
    case save
}

enum ControlVerdict: Equatable {
    case allow
    /// Ask the user, with this question.
    case ask(String)
    case refuse(String)
}

/// What STARK may do while controlling the Mac.
///
/// These are checked by the app itself before every step. The model is told them too, but
/// nothing here depends on it obeying: text on screen can try to mislead it.
enum ControlRules {
    /// Apps STARK won't read, click or type in. Typing in a terminal or editor is running
    /// commands, and the rest hold passwords, change security or approve other tools.
    private static let closedApps: [String] = [
        // STARK itself, so it can't flip its own switches or approve its own requests.
        "com.starklab.assistant",
        // Terminals, script editors and coding tools with terminals.
        "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable", "net.kovidgoyal.kitty",
        "org.alacritty", "com.github.wez.wezterm", "com.mitchellh.ghostty", "com.apple.scripteditor2",
        "com.apple.automator", "com.apple.shortcuts", "com.microsoft.vscode", "com.apple.dt.xcode",
        "com.todesktop.230313mzl4w4u92", "dev.zed.zed",
        // Assistants that can run commands or hold approvals.
        "com.anthropic.", "com.openai.", "com.roamies", "app.roamies",
        // Passwords, security and the system.
        "com.apple.passwords", "com.apple.keychainaccess", "com.1password.", "com.agilebits.",
        "com.bitwarden.", "com.lastpass.", "com.dashlane.", "com.apple.systempreferences",
        "com.apple.diskutility", "com.apple.activitymonitor", "com.apple.installer",
        "com.apple.securityagent", "com.apple.loginwindow", "com.apple.usernotificationcenter",
        "com.apple.coreservices.uiagent",
    ]

    static func refusal(for app: FrontApp) -> String? {
        let id = app.bundleID.lowercased()
        let closed = closedApps.contains { id == $0 || ($0.hasSuffix(".") && id.hasPrefix($0)) }
        guard closed || id.isEmpty else { return nil }
        if id == "com.starklab.assistant" {
            return "STARK LAB itself is in front, and I don't control it. Open the app you need."
        }
        return "I'm not allowed to read or use \(app.name)."
    }

    private static let riskyWords = [
        "send", "delete", "remove", "trash", "bin", "erase", "discard", "empty", "clear", "pay", "buy",
        "purchase", "order", "checkout", "check out", "subscribe", "post", "publish", "share", "submit",
        "reply", "forward", "call", "replace", "overwrite", "sign out", "log out", "logout", "sign in",
        "quit", "uninstall", "reset", "format", "confirm", "accept", "agree", "allow", "install",
        "download", "upload", "transfer", "don't save", "revert", "unsubscribe", "book", "apply",
        "ok", "yes", "continue", "move to",
    ]

    static let secretWords = [
        "password", "passcode", "passphrase", "pin", "otp", "one-time", "verification code", "security code",
        "cvv", "cvc", "card number", "credit card", "debit card", "expiry", "expiration", "iban",
        "account number", "routing number", "sort code", "aadhaar", "social security", "api key", "token",
        "secret",
    ]

    /// A long run of digits, spaced or not, could be a card number.
    static let cardNumber = #"(?<!\d)(\d[ -]?){13,19}(?!\d)"#

    /// Whole words only, so "Combine" doesn't count as "bin".
    static func mentions(_ text: String, _ words: [String]) -> Bool {
        let plain = text.lowercased().replacingOccurrences(of: "’", with: "'")
        return words.contains { word in
            plain.range(of: "(?<![a-z])\(NSRegularExpression.escapedPattern(for: word))(?![a-z])",
                        options: .regularExpression) != nil
        }
    }

    static func click(_ element: ScreenElement, in app: FrontApp) -> ControlVerdict {
        if let reason = refusal(for: app) { return .refuse(reason) }
        if element.isSecure { return .refuse("That's a password field, which I don't touch.") }
        guard element.canPress || element.canType else { return .refuse("That can't be clicked.") }
        if element.canType && !element.canPress { return .allow }  // Only puts the cursor there.
        let name = "\(element.label) \(element.role == "button" || element.role == "menu item" ? element.value : "")"
            .trimmingCharacters(in: .whitespaces)
        if name.isEmpty {
            return .ask("Click an unnamed \(element.role) in \(app.name)?")
        }
        if mentions(name, riskyWords) || element.inDialog && !mentions(name, ["cancel", "close"]) {
            return .ask("Click “\(name.prefix(60))” in \(app.name)?")
        }
        return .allow
    }

    /// A click at a spot, for apps that can't be read as text. It goes ahead without asking only
    /// if macOS reports a button or the like there, with a name that isn't risky.
    static func clickSpot(_ element: ScreenElement?, in app: FrontApp) -> ControlVerdict {
        if let reason = refusal(for: app) { return .refuse(reason) }
        let ask = ControlVerdict.ask("Click the marked spot in \(app.name)?")
        guard let element else { return ask }
        if element.isSecure { return .refuse("That's a password field, which I don't touch.") }
        let named = !element.label.trimmingCharacters(in: .whitespaces).isEmpty
        let isControl = ["button", "link", "checkbox", "option", "menu item", "pop-up menu", "menu button", "disclosure"]
            .contains(element.role)
        guard element.canPress, isControl, named else { return ask }
        return click(element, in: app)
    }

    static func type(_ text: String, into element: ScreenElement, in app: FrontApp) -> ControlVerdict {
        if let reason = refusal(for: app) { return .refuse(reason) }
        if element.isSecure || mentions(element.label, secretWords) {
            return .refuse("I don't type passwords, codes or payment details.")
        }
        if text.range(of: cardNumber, options: .regularExpression) != nil {
            return .refuse("That looks like a card or account number, which I don't type.")
        }
        guard element.canType else { return .refuse("Text can't be typed there.") }
        if element.selectedLength > 0 {
            return .ask("Replace the \(element.selectedLength) selected characters in \(app.name)?")
        }
        return .allow
    }

    /// Apps where Return only starts a new line.
    private static let editors = ["com.apple.textedit", "com.apple.notes"]

    static func press(_ key: ControlKey, in app: FrontApp, focused: ScreenElement?) -> ControlVerdict {
        if let reason = refusal(for: app) { return .refuse(reason) }
        if focused?.isSecure == true { return .refuse("A password field has the cursor, so I won't press keys.") }
        switch key {
        case .returnKey:
            if editors.contains(app.bundleID.lowercased()), focused?.role == "text area" { return .allow }
            // Show what would go, such as an address about to be visited.
            let holds = focused.map { $0.value.replacingOccurrences(of: "\n", with: " ") } ?? ""
            let shown = holds.isEmpty ? "" : " The field says: “\(holds.count > 120 ? String(holds.prefix(120)) + "…" : holds)”."
            return .ask("Press Return in \(app.name)? It may send or confirm something.\(shown)")
        case .save:
            return .ask("Save in \(app.name)? It may replace a file.")
        case .tab, .escape, .up, .down, .left, .right, .pageUp, .pageDown, .new:
            return .allow
        }
    }

    /// A site the user didn't name needs a yes: an address can carry information out.
    static func website(_ address: String, request: String) -> ControlVerdict {
        guard WebAddress.recognise(address) != nil else {
            return .refuse("I can only open a plain website address, such as example.com.")
        }
        let parts = address.lowercased().split(separator: ".").map(String.init)
        let main = parts.count >= 2 ? parts[parts.count - 2] : parts.first ?? ""
        let said = request.lowercased().replacingOccurrences(of: " ", with: "")
        if parts.first != "www" && parts.count > 2 || main.count < 3 || !said.contains(main) {
            return .ask("Open the website \(address)?")
        }
        return .allow
    }
}

/// For fields that ignore inserted text, as some web pages' do: when another way may be
/// tried, and what it may put in.
public enum TypingRules {
    /// Only a one-line field that is exactly as it was. A bigger box may hold a message that
    /// keys could send, and a field that changed may already have the text.
    public static func mayTryAnotherWay(role: String, before: String, after: String) -> Bool {
        ["text field", "combo box"].contains(role) && before == after
    }

    /// With no line breaks, tabs or other control characters, nothing can send or move on.
    public static func oneLine(_ text: String) -> String {
        let breaks = CharacterSet.controlCharacters.union(.newlines)
        return String(String.UnicodeScalarView(text.unicodeScalars.map { breaks.contains($0) ? " " : $0 }))
    }

    /// The text in the small pieces a key event can carry, never splitting a character.
    public static func keyPieces(_ text: String, limit: Int = 20) -> [[UInt16]] {
        var pieces: [[UInt16]] = []
        var piece: [UInt16] = []
        for scalar in oneLine(text).unicodeScalars {
            let units = Array(String(scalar).utf16)
            if piece.count + units.count > limit {
                pieces.append(piece)
                piece = []
            }
            piece += units
        }
        if !piece.isEmpty { pieces.append(piece) }
        return pieces
    }
}
