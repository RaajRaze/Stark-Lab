import Foundation
import os

/// What happened when STARK tried to play a video on YouTube.
public enum YouTubePlayResult: Equatable, Sendable {
    /// The video's page is showing and its player offers Pause.
    case playing(title: String)
    /// The video's page is showing, but STARK couldn't see that it is playing.
    case opened(title: String)
    /// No video was found on the search page.
    case noVideo
    case needsPermission
    /// The browser didn't come forward, or stopped being in front.
    case noBrowser
}

/// "Play <anything> on YouTube", without any AI: open YouTube's search, press the first video
/// it lists, then check that the player is going.
///
/// YouTube's own ranking chooses the video, except that among its first few a title with more
/// of the words asked for wins. STARK says which one it was. Only links that carry
/// YouTube's mark for a search result are pressed, so adverts (including their "Watch" button),
/// Shorts, playlists and channels are passed over.
public struct YouTubePlayer: Sendable {
    /// Counts only: never what was searched for or what any video is called.
    private static let log = Logger(subsystem: "com.starklab.assistant", category: "youtube")

    private let screen: any MacOperating
    private let pause: Duration
    /// How many looks to allow for the results, the video's page and its player.
    private let patience: (results: Int, page: Int, player: Int) = (80, 40, 20)

    public init(screen: any MacOperating, pause: Duration = .milliseconds(150)) {
        self.screen = screen
        self.pause = pause
    }

    private static func parts(_ address: String?) -> URLComponents? {
        guard let address, let parts = URLComponents(string: address), let host = parts.host?.lowercased(),
              host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }
        return parts
    }

    static func isResults(_ address: String?) -> Bool { parts(address)?.path == "/results" }
    static func isVideoPage(_ address: String?) -> Bool { parts(address)?.path == "/watch" }

    /// YouTube adds `pp=ygU…` (the search, encoded) to the links of real results. An advert's
    /// video link on the same page has none. Seen on the live site on 4 December 2026.
    private static func isSearchResult(_ parts: URLComponents) -> Bool {
        let items = parts.queryItems ?? []
        guard parts.path == "/watch", items.first(where: { $0.name == "pp" })?.value?.hasPrefix("ygU") == true
        else { return false }
        // A "list" starting RD is the station YouTube builds from one video; others are playlists.
        guard let list = items.first(where: { $0.name == "list" })?.value else { return true }
        return list.hasPrefix("RD")
    }

    /// Not a title: the picture's link (a length, or "Now playing"), a station card or a button.
    private static func isTitle(_ label: String) -> Bool {
        let name = label.trimmingCharacters(in: .whitespaces).lowercased()
        return name.filter(\.isLetter).count >= 3
            && name.range(of: #"^\d+(:\d\d)+"#, options: .regularExpression) == nil
            && !["now playing", "watch", "start now", "learn more", "shop now", "mix"].contains(name)
            && !name.hasPrefix("mix –") && !name.hasPrefix("mix -")
    }

    /// How many of YouTube's first results are compared by their titles.
    static let compared = 5
    /// Words that say what kind of thing is wanted rather than which one.
    private static let fillers: Set<String> = [
        "the", "a", "an", "of", "by", "on", "in", "to", "and", "for", "video", "videos", "song", "songs",
    ]

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// The best of the first search results: the one whose title has the most of the words asked
    /// for. YouTube's order decides between equals.
    static func bestVideo(for query: String, in elements: [ScreenElement]) -> ScreenElement? {
        var seen: Set<String> = []
        var results: [ScreenElement] = []
        for element in elements {
            guard element.canPress, element.role == "link", let parts = parts(element.url),
                  isSearchResult(parts), isTitle(element.label),
                  let video = parts.queryItems?.first(where: { $0.name == "v" })?.value,
                  seen.insert(video).inserted else { continue }
            results.append(element)
            if results.count == compared { break }
        }
        let wanted = Set(words(query)).subtracting(fillers)
        func score(_ element: ScreenElement) -> Int { wanted.intersection(words(element.label)).count }
        // `max` would take the last of equals, so keep the first unless one is strictly better.
        return results.reduce(nil) { best, next in
            guard let best else { return next }
            return score(next) > score(best) ? next : best
        }
    }

    /// The title without the length YouTube reads out after it ("… 3 minutes, 46 seconds").
    static func spokenTitle(_ label: String) -> String {
        let length = #"\s+\d+ (hour|minute|second)s?(, \d+ (minute|second)s?)*\s*$"#
        let name = label.replacingOccurrences(of: length, with: "", options: .regularExpression)
        return String(name.prefix(100))
    }

    /// The player's own button, which YouTube names with its keyboard shortcut.
    static func playerButton(_ name: String, in elements: [ScreenElement]) -> ScreenElement? {
        elements.first { element in
            let label = element.label.lowercased()
            return element.canPress && element.role == "button" && label.hasPrefix(name)
                && (label.hasSuffix("(k)") || label.hasSuffix("keyboard shortcut k"))
        }
    }

    private func isBrowserInFront() async -> Bool {
        guard let front = await screen.frontApp() else { return false }
        return NetflixPlayer.browsers.contains(front.bundleID.lowercased())
    }

    /// The front window of a browser, or nil if something else is in front.
    private func browserWindow() async throws -> ScreenSnapshot? {
        guard let front = await screen.frontApp(),
              NetflixPlayer.browsers.contains(front.bundleID.lowercased()) else { return nil }
        return try? await screen.look()
    }

    public func play(_ query: String) async throws -> YouTubePlayResult {
        guard await screen.isAllowedToControl() else { return .needsPermission }

        let clock = ContinuousClock()
        let started = clock.now
        func seconds() -> String {
            let spent = (clock.now - started).components
            return String(format: "%.1f", Double(spent.seconds) + Double(spent.attoseconds) / 1e18)
        }
        var title: String?
        var sawBrowser = false
        for _ in 0..<patience.results {
            try await Task.sleep(for: pause)
            guard await isBrowserInFront() else { continue }
            sawBrowser = true
            // Only on the search page, so a video suggested elsewhere isn't pressed.
            guard Self.isResults(await screen.pageAddress()),
                  let links = try? await screen.links(containing: "/watch"),
                  let video = Self.bestVideo(for: query, in: links) else { continue }
            Self.log.notice("""
                Result chosen from \(links.count, privacy: .public) video links after \(seconds(), privacy: .public) s
                """)
            try Task.checkCancellation()
            do {
                try await screen.click(video)
                title = Self.spokenTitle(video.label)
                break
            } catch {
                try Task.checkCancellation()  // The page moved; look again.
            }
        }
        guard let title else {
            Self.log.notice("No search result found to press")
            return sawBrowser ? .noVideo : .noBrowser
        }

        var arrived = false
        for _ in 0..<patience.page {
            if Self.isVideoPage(await screen.pageAddress()) {
                arrived = true
                break
            }
            try await Task.sleep(for: pause)
        }
        guard arrived else { return .noVideo }

        var pressedPlay = false
        for _ in 0..<patience.player {
            try await Task.sleep(for: pause)
            guard let window = try await browserWindow() else { return .opened(title: title) }
            if Self.playerButton("pause", in: window.elements) != nil {
                Self.log.notice("Playing after \(seconds(), privacy: .public) s")
                return .playing(title: title)
            }
            // The browser held it back from starting by itself.
            if !pressedPlay, let button = Self.playerButton("play", in: window.elements) {
                try Task.checkCancellation()
                pressedPlay = (try? await screen.click(button)) != nil
            }
        }
        return .opened(title: title)
    }
}
