import Foundation

/// What happened when STARK tried to play a title on Netflix.
public enum NetflixPlayResult: Equatable, Sendable {
    /// Netflix's address shows it is on the player.
    case playing
    /// Play was pressed but the player didn't appear.
    case unconfirmed
    /// No title of that name was in the search results.
    case noTitle
    /// The title opened but there was no Play or Resume button to press.
    case noPlayButton
    case whoIsWatching
    case needsPermission
    /// The browser didn't come forward, or stopped being in front.
    case noBrowser
}

/// "Play The Middle on Netflix", without any AI: open Netflix's search, press the title, press
/// Play or Resume, then check that the player is showing.
///
/// Only a title whose name matches exactly is pressed, and only a Play button in the pop-up that
/// title opened, never the large one on Netflix's front page.
public struct NetflixPlayer: Sendable {
    static let browsers: Set<String> = [
        "com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome", "com.microsoft.edgemac",
        "com.brave.browser", "company.thebrowser.browser", "org.mozilla.firefox", "com.operasoftware.opera",
    ]

    private let screen: any MacOperating
    private let pause: Duration
    /// How many looks to allow for the results, the Play button and the player.
    private let patience: (title: Int, button: Int, player: Int)

    public init(screen: any MacOperating, pause: Duration = .milliseconds(300)) {
        self.screen = screen
        self.pause = pause
        self.patience = (40, 20, 20)
    }

    public static func searchURL(_ title: String) -> URL? {
        WebAddress.link("https://www.netflix.com/search", [("q", title)])
    }

    /// Capitals, accents and punctuation don't matter; extra or missing words do.
    static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "&", with: "and")
            .filter { $0.isLetter || $0.isNumber }
    }

    static func tile(for title: String, in elements: [ScreenElement]) -> ScreenElement? {
        let wanted = key(title)
        guard !wanted.isEmpty else { return nil }
        return elements.first {
            $0.canPress && !$0.canType && ["link", "button"].contains($0.role) && key($0.label) == wanted
        }
    }

    static func playButton(in elements: [ScreenElement]) -> ScreenElement? {
        elements.first { element in
            let name = element.label.lowercased()
            return element.inPopup && element.canPress && ["link", "button"].contains(element.role)
                && (name == "play" || name == "resume")
        }
    }

    static func isPlayer(_ address: String?) -> Bool {
        guard let address, let parts = URLComponents(string: address),
              parts.host?.hasSuffix("netflix.com") == true else { return false }
        return parts.path.hasPrefix("/watch/")
    }

    /// The front window of a browser, or nil if something else is in front.
    private func browserWindow() async throws -> ScreenSnapshot? {
        guard let front = await screen.frontApp(), Self.browsers.contains(front.bundleID.lowercased()) else {
            return nil
        }
        return try? await screen.look()
    }

    public func play(_ title: String) async throws -> NetflixPlayResult {
        guard await screen.isAllowedToControl() else { return .needsPermission }

        var opened = false
        var sawBrowser = false
        for _ in 0..<patience.title {
            try await Task.sleep(for: pause)
            if Self.isPlayer(await screen.pageAddress()) { return .playing }  // Some titles start at once.
            guard let window = try await browserWindow() else { continue }
            sawBrowser = true
            if window.elements.contains(where: { NetflixProfile.isPickerHeading($0.label) || NetflixProfile.isPickerHeading($0.value) }) {
                return .whoIsWatching
            }
            // The page must be Netflix's search, so a same-named button elsewhere isn't pressed.
            guard let address = await screen.pageAddress(), address.contains("netflix.com/search"),
                  let tile = Self.tile(for: title, in: window.elements) else { continue }
            try Task.checkCancellation()
            do {
                try await screen.click(tile)
                opened = true
                break
            } catch {
                try Task.checkCancellation()  // The page moved; look again.
            }
        }
        guard opened else { return sawBrowser ? .noTitle : .noBrowser }

        var pressed = false
        for _ in 0..<patience.button {
            if Self.isPlayer(await screen.pageAddress()) { return .playing }
            guard let window = try await browserWindow() else { return .noBrowser }
            if let button = Self.playButton(in: window.elements) {
                try Task.checkCancellation()
                if (try? await screen.click(button)) != nil {
                    pressed = true
                    break
                }
            }
            try await Task.sleep(for: pause)
        }
        guard pressed else { return .noPlayButton }

        for _ in 0..<patience.player {
            if Self.isPlayer(await screen.pageAddress()) { return .playing }
            try await Task.sleep(for: pause)
        }
        return .unconfirmed
    }
}
