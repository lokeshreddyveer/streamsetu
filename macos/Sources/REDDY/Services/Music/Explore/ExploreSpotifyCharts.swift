import Foundation

/// Spotify's own "Top 50" chart lists, one per country and one for the world, read from its public embed pages with no key. Which list is which country is DATA, not code: a short table of
/// lists that were found and opened (the owner of each page is Spotify), and a file in the Music folder (`spotify-charts.json`, `{"in": "<list id>"}`, with "" for the world) that adds
/// to it or replaces an entry. A country with no list here has no Spotify chart, and the page says so; nothing is guessed from another country.
enum ExploreSpotifyCharts {
    /// Found on open.spotify.com in November 2026 and read; each page named itself "Top 50 - <country>" (the page's own title is what tied an id to its country, never a guess). Keys are lower-case country
    /// codes, "" is the world.
    static let seeds: [String: String] = [
        "": "37i9dQZEVXbMDoHDwVN2tF", "us": "37i9dQZEVXbLRQDuF5jeBp", "in": "37i9dQZEVXbLZ52XmnySJg", "ng": "37i9dQZEVXbKY7jLzlJ11V", "vn": "37i9dQZEVXbLdGSmz6xilI", "eg": "37i9dQZEVXbLn7RQmT5Xv2",
        "jp": "37i9dQZEVXbKXQ4mDTEBXq", "kr": "37i9dQZEVXbNxXF4SkHj9F", "br": "37i9dQZEVXbMXbN3EUUhlg", "mx": "37i9dQZEVXbO3qyFxbkOE1", "es": "37i9dQZEVXbNFJfN1Vw8d9", "de": "37i9dQZEVXbJiZcmkrIHGU",
        "fr": "37i9dQZEVXbIPWwFssbupI", "it": "37i9dQZEVXbIQnj7RRhdSX", "gb": "37i9dQZEVXbLnolsZ8PSNw", "tr": "37i9dQZEVXbIVYVBNw9D5K", "id": "37i9dQZEVXbObFQZ3JLcXt", "sa": "37i9dQZEVXbLrQBcXqUtaC",
        "th": "37i9dQZEVXbMnz8KIWsvf9", "au": "37i9dQZEVXbJPcfkRz0wJ0", "ca": "37i9dQZEVXbKj23U1GF4IR", "pe": "37i9dQZEVXbJfdy5b0KP7W", "my": "37i9dQZEVXbJlfUljuZExa", "ar": "37i9dQZEVXbMMy2roB9myp",
        "cl": "37i9dQZEVXbL0GavIqMTeb", "tw": "37i9dQZEVXbMnZEatlMSiu"]

    static var overrideFile: URL { MusicStorage.root.appendingPathComponent("spotify-charts.json") }

    /// Read again only when the file changes: every Explore render asks, many times over.
    private static let overrideMemo = OverrideMemo()
    private final class OverrideMemo: @unchecked Sendable {
        private let lock = NSLock()
        private var held: (path: String, stamp: Date?, map: [String: String])?
        func map(for url: URL, read: (URL) -> [String: String]) -> [String: String] {
            let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            return lock.withLock {
                if let h = held, h.path == url.path, h.stamp == stamp { return h.map }
                let m = stamp == nil ? [:] : read(url)
                held = (url.path, stamp, m)
                return m
            }
        }
    }

    static func overrides(from url: URL = overrideFile) -> [String: String] { overrideMemo.map(for: url, read: readOverrides) }

    private static func readOverrides(from url: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: url), data.count < 100_000, let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return map
    }

    /// The list for a country ("" is the world): the file's first, then the table's; nil when neither has a well-formed id for it.
    static func playlistID(region: String, seeds: [String: String] = seeds, overrides: [String: String]? = nil) -> String? {
        let r = region.lowercased()
        let extra = overrides ?? Self.overrides()
        for id in [extra[r], seeds[r]] { if let id, MusicSpotifyEditorial.isListID(id) { return id } }
        return nil
    }

    /// The countries that have a list (not the world).
    static func countries(seeds: [String: String] = seeds, overrides: [String: String]? = nil) -> Set<String> {
        let extra = overrides ?? Self.overrides()
        return Set(Set(seeds.keys).union(extra.keys).filter { !$0.isEmpty && playlistID(region: $0, seeds: seeds, overrides: extra) != nil })
    }
}
