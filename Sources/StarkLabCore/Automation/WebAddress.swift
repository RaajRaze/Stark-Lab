import Foundation

/// Builds web and map links. Text is always percent-encoded, so a search can
/// never change which site is opened.
public enum WebAddress {
    private static let endings: Set<String> = [
        "com", "org", "net", "edu", "gov", "in", "io", "co", "uk", "ai", "app", "dev", "me", "tv",
    ]
    /// Names people say for well-known sites that aren't usually installed apps.
    private static let knownSites = [
        "youtube": "youtube.com", "gmail": "mail.google.com", "google": "google.com",
        "wikipedia": "wikipedia.org", "instagram": "instagram.com", "github": "github.com",
        "netflix": "netflix.com", "prime video": "primevideo.com", "disney plus": "disneyplus.com",
        "spotify": "open.spotify.com",
    ]

    /// A bare domain such as "apple.com". Paths and other schemes are refused,
    /// and so are file names such as "report.pdf".
    static func recognise(_ text: String) -> String? {
        let name = text.lowercased()
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-.")
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }),
              name.unicodeScalars.allSatisfy(allowed.contains),
              endings.contains(String(labels[labels.count - 1])) else { return nil }
        return name
    }

    static func knownSite(_ name: String) -> String? { knownSites[name.lowercased()] }

    /// A domain such as "apple.com", or a well-known site's name such as "netflix".
    static func address(for text: String) -> String? {
        recognise(text) ?? knownSite(text)
    }

    public static func site(_ address: String) -> URL? {
        guard let domain = recognise(address) else { return nil }
        return URL(string: "https://\(domain)")
    }

    public static func search(_ query: String, on site: SearchSite) -> URL? {
        switch site {
        case .web: link("https://www.google.com/search", ["q": query])
        case .youTube: link("https://www.youtube.com/results", ["search_query": query])
        }
    }

    public static func map(_ place: String, directions: Bool) -> URL? {
        link("https://maps.apple.com/", [directions ? "daddr" : "q": place])
    }

    private static func link(_ base: String, _ items: [String: String]) -> URL? {
        link(base, items.map { ($0.key, $0.value) })
    }

    static func link(_ base: String, _ items: [(String, String)]) -> URL? {
        var components = URLComponents(string: base)
        components?.queryItems = items.map { URLQueryItem(name: $0.0, value: $0.1) }
        // A literal + would otherwise be read as a space.
        let encoded = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components?.percentEncodedQuery = encoded
        return components?.url
    }
}
