import Foundation

// The words a person types into Search, read the same way every time: plain words stay plain words, and a few optional fields (artist:, album:, track:, genre:, year:) narrow them. Nothing here talks to
// a service, names an artist or a country, or guesses what the person meant: a word that is not one of the fields is simply a word. A field with nothing after it is ignored, not an error.

struct MusicSearchQuery: Equatable, Sendable {
    /// The words left once the fields are taken out: what the sources are asked for.
    var text: String
    var artist: String?
    var album: String?
    var track: String?
    var genre: String?
    /// A single year (2019...2019) or a range (2015...2020).
    var years: ClosedRange<Int>?

    var hasFields: Bool { artist != nil || album != nil || track != nil || genre != nil || years != nil }

    /// The words the sources are asked for: the plain words and the artist, album and track words together, so a source's own search can match them.
    var remoteText: String {
        [text, track, artist, album].compactMap { $0 }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    static let fieldNames = ["artist", "album", "track", "genre", "year"]

    static func parse(_ raw: String) -> MusicSearchQuery {
        var q = MusicSearchQuery(text: "")
        var plain: [String] = []
        let chars = Array(raw)
        var i = 0
        while i < chars.count {
            if chars[i].isWhitespace { i += 1; continue }
            // A word runs to the next space; a quoted value after "field:" runs to the closing quote.
            var j = i
            while j < chars.count, !chars[j].isWhitespace { j += 1 }
            let word = String(chars[i..<j])
            if let colon = word.firstIndex(of: ":"), colon != word.startIndex {
                let key = word[..<colon].lowercased()
                if fieldNames.contains(key) {
                    var value = String(word[word.index(after: colon)...])
                    var end = j
                    if value.hasPrefix("\"") {
                        // Quoted: take everything up to the closing quote (or the end of the text).
                        var k = i + key.count + 2
                        var buf = ""
                        while k < chars.count, chars[k] != "\"" { buf.append(chars[k]); k += 1 }
                        value = buf; end = min(k + 1, chars.count)
                    }
                    let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !v.isEmpty { q.set(key, v) }
                    i = end
                    continue
                }
            }
            plain.append(word)
            i = j
        }
        q.text = plain.joined(separator: " ")
        return q
    }

    private mutating func set(_ key: String, _ value: String) {
        switch key {
        case "artist": artist = value
        case "album": album = value
        case "track": track = value
        case "genre": genre = value
        case "year": years = Self.yearRange(value) ?? years
        default: break
        }
    }

    /// "2019" or "2015-2020" (either order); nil for anything else, so a bad year narrows nothing.
    static func yearRange(_ s: String) -> ClosedRange<Int>? {
        let parts = s.split(whereSeparator: { "-–—".contains($0) }).map { Int($0.trimmingCharacters(in: .whitespaces)) }
        func ok(_ y: Int) -> Bool { (1000...3000).contains(y) }
        if parts.count == 1, let a = parts[0], ok(a) { return a...a }
        if parts.count == 2, let a = parts[0], let b = parts[1], ok(a), ok(b) { return min(a, b)...max(a, b) }
        return nil
    }

    // MARK: matching what came back

    /// Whether a song satisfies the fields. Plain words are the sources' job and the ranker's; only the fields are checked here, on folded text, so accents and case never decide.
    func accepts(_ t: MusicTrack, genres: [String] = []) -> Bool {
        if let a = artist, !Self.has(t.artists.map(\.name).joined(separator: " "), a) { return false }
        if let a = album, !Self.has(t.album?.title ?? "", a) { return false }
        if let tr = track, !Self.has(t.title, tr) { return false }
        if let g = genre, !genres.contains(where: { Self.has($0, g) }) { return false }
        if let y = years { guard let yr = MusicSearchYear.of(t.album?.releaseDate), y.contains(yr) else { return false } }
        return true
    }

    func accepts(_ a: MusicAlbum) -> Bool {
        if let n = artist, !Self.has(a.artists.map(\.name).joined(separator: " "), n) { return false }
        if let n = album, !Self.has(a.title, n) { return false }
        if let y = years { guard let yr = MusicSearchYear.of(a.releaseDate), y.contains(yr) else { return false } }
        return true
    }

    func accepts(_ a: MusicArtist) -> Bool {
        if let n = artist, !Self.has(a.name, n) { return false }
        if let g = genre, !a.genres.contains(where: { Self.has($0, g) }) { return false }
        return true
    }

    private static func has(_ hay: String, _ needle: String) -> Bool {
        let h = MusicSearchRanker.normalise(hay), n = MusicSearchRanker.normalise(needle)
        return n.isEmpty || h.contains(n)
    }
}

enum MusicSearchYear {
    /// The year in a release date ("2019", "2019-05", "2019-05-17"); nil when it has none.
    static func of(_ date: String?) -> Int? {
        guard let d = date, d.count >= 4, let y = Int(d.prefix(4)), (1000...3000).contains(y) else { return nil }
        return y
    }
}
