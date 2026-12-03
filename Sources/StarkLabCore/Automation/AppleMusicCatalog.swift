import Foundation

/// A song found by Apple's free song search.
public struct CatalogSong: Equatable, Sendable {
    public let title: String
    public let artist: String
    /// Opens the song's page in the Music app.
    public let link: URL
}

/// Looks songs up in Apple's catalogue, to get a link to open in the Music app.
///
/// One of the two places STARK itself sends anything online: here, the song and artist
/// being looked for, and the country. The other is the weather (`OpenMeteo`).
public enum AppleMusicCatalog {
    public static let searchHost = "itunes.apple.com"
    private static let resultLimit = 50

    public static func searchURL(
        term: String, region: String? = Locale.current.region?.identifier
    ) -> URL? {
        // A two-letter country code; Apple's own default is the US.
        let country = region.flatMap { code in
            code.count == 2 && code.allSatisfy { $0.isASCII && $0.isLetter } ? code.uppercased() : nil
        } ?? "US"
        return WebAddress.link("https://\(searchHost)/search", [
            ("term", term), ("country", country), ("media", "music"), ("entity", "song"),
            ("limit", String(resultLimit)),
        ])
    }

    /// Searches to try in turn, most specific first. What was said may not be
    /// how Apple spells it ("Central C"), and extra words can empty a search.
    static func searchTerms(title: String, artist: String?) -> [String] {
        guard let artist else { return [title] }
        let names = SongMatcher.artistNames(in: artist)
        var terms = [([title] + names).joined(separator: " ")]
        if let first = names.first { terms.append("\(title) \(first)") }
        terms.append(title)
        var seen = Set<String>()
        return terms.filter { seen.insert($0).inserted }
    }

    private struct Response: Decodable {
        struct Item: Decodable {
            let trackName: String?
            let artistName: String?
            let trackViewUrl: String?
        }
        let results: [Item]
    }

    /// Songs with a usable link, in Apple's order.
    static func songs(from data: Data) throws -> [CatalogSong] {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw ActionError.failed("Apple's song search sent a reply I couldn't read.")
        }
        return response.results.compactMap { item in
            guard let title = item.trackName, let artist = item.artistName,
                  let page = item.trackViewUrl, let link = appLink(from: page) else { return nil }
            return CatalogSong(title: title, artist: artist, link: link)
        }
    }

    /// Turns a web song page into a Music app link. The address arrives from the
    /// internet, so only an Apple Music song is accepted, and the link is rebuilt
    /// from the parts that were checked.
    static func appLink(from page: String) -> URL? {
        guard let parts = URLComponents(string: page),
              parts.scheme == "https", parts.host == "music.apple.com",
              parts.user == nil, parts.password == nil, parts.port == nil else { return nil }
        let path = parts.path.split(separator: "/").map(String.init)
        guard path.count >= 3, path[0].count == 2, ["album", "song"].contains(path[1]),
              !path.contains(".."), isNumber(path[path.count - 1]) else { return nil }
        let track = parts.queryItems?.first { $0.name == "i" }?.value
        if path[1] == "album" {
            // "i" picks the song on an album's page.
            guard let track, isNumber(track) else { return nil }
        }

        var link = URLComponents()
        link.scheme = "music"
        link.host = "music.apple.com"
        link.percentEncodedPath = parts.percentEncodedPath
        if path[1] == "album", let track { link.queryItems = [URLQueryItem(name: "i", value: track)] }
        return link.url
    }

    private static func isNumber(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber }
    }
}
