import Foundation

/// Spotify's own "Top 50" chart lists, one per country and one for the world, read from its public embed pages with no key. Which list is which country is DATA, not code: a short table of
/// lists that were found and opened (the owner of each page is Spotify), and a file in the Music folder (`spotify-charts.json`, `{"in": "<list id>"}`, with "" for the world) that adds
/// to it or replaces an entry. A country with no list here has no Spotify chart, and the page says so; nothing is guessed from another country.
enum ExploreSpotifyCharts {
    /// Found on open.spotify.com in November 2026 and read: "Top 50 - Global", "Top 50 - USA", "Top 50 - India", "Top 50 - Nigeria", "Top 50 - Vietnam", "Top 50 - Egypt". Keys are lower-case country codes.
    static let seeds: [String: String] = [
        "": "37i9dQZEVXbMDoHDwVN2tF", "us": "37i9dQZEVXbLRQDuF5jeBp", "in": "37i9dQZEVXbLZ52XmnySJg", "ng": "37i9dQZEVXbKY7jLzlJ11V", "vn": "37i9dQZEVXbLdGSmz6xilI", "eg": "37i9dQZEVXbLn7RQmT5Xv2"]

    static var overrideFile: URL { MusicStorage.root.appendingPathComponent("spotify-charts.json") }

    static func overrides(from url: URL = overrideFile) -> [String: String] {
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
