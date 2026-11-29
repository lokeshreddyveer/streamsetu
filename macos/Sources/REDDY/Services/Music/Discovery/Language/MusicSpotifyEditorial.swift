import Foundation

/// Spotify's own lists of the newest songs of a language, found without a key on its public pages. Which list belongs to which language is DATA, not code: a short table of lists that were found and checked
/// by hand, and a file the person (or a later version of the app) can add to, `spotify-editorial.json` in the Music folder, mapping a language to list ids. Whatever the data says, a list is used only when its
/// page says Spotify publishes it, so a wrong or stale entry costs nothing. A language with no list simply has no Spotify source and relies on the others.
enum MusicSpotifyEditorial {
    /// Lists found on open.spotify.com in November 2026, each opened on its embed page and read: the owner line says Spotify, and the name is its language's list of new songs ("Latest Telugu", "Latest Tamil",
    /// "Latest Kannada", "Latest Marathi Hits", "Latest Malayalam", "Latest Haryanvi", "Latest Bhojpuri", "New Music Hindi", and Punjabi's "Hot Hits Punjabi", the one list Spotify keeps for it). Keys are language values (`MusicLanguage.rawValue`).
    /// A language with no list here has no Spotify source and relies on the others; a list for it is added to the override file below, or here once it has been found on Spotify and read the same way.
    static let seeds: [String: [String]] = [
        "telugu": ["37i9dQZF1DWWwrjLPC16W7"], "tamil": ["37i9dQZF1DWVo4cdnikh7Z"], "kannada": ["37i9dQZF1DWZqTcNLmb3sH"], "marathi": ["37i9dQZF1DWZBIyOatufxH"],
        "hindi": ["37i9dQZF1DXd8cOUiye1o2"], "bho": ["37i9dQZF1DX1w6dPRcGVZq"], "punjabi": ["37i9dQZF1DWXVJK4aT7pmk"], "malayalam": ["37i9dQZF1DWSxEc2RjBCQv"], "bgc": ["37i9dQZF1DX5TbkaD997Cn"]]

    static var overrideFile: URL { MusicStorage.root.appendingPathComponent("spotify-editorial.json") }

    /// The file's map, or nothing when there is none or it cannot be read.
    static func overrides(from url: URL = overrideFile) -> [String: [String]] {
        guard let data = try? Data(contentsOf: url), data.count < 200_000, let map = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return map
    }

    /// A list id as Spotify writes it: 22 letters and digits.
    static func isListID(_ id: String) -> Bool { id.count == 22 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }

    /// The ids for a language: the file's first, then the table's, each once, at most three, only well-formed ids.
    static func playlistIDs(for l: MusicLanguage, seeds: [String: [String]] = seeds, overrides: [String: [String]]? = nil) -> [String] {
        let extra = overrides ?? Self.overrides()
        var seen = Set<String>(), out: [String] = []
        for id in (extra[l.rawValue] ?? []) + (seeds[l.rawValue] ?? []) where isListID(id) && seen.insert(id).inserted { out.append(id) }
        return Array(out.prefix(3))
    }

    /// Whether a playlist page's owner line says Spotify publishes it ("Spotify", in any case).
    static func isEditorial(owner: String?) -> Bool {
        (owner ?? "").trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Spotify") == .orderedSame
    }
}
