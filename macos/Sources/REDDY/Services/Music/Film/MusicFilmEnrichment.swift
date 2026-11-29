import Foundation

// IMDb's own search box, asked without a key (the page behind it has no contract, so nothing here depends on it staying: when it fails, nothing is lost). It gives a film's IMDb id, its year, its top
// cast and a poster, and it is the way to tell two films with the same name in the same year apart (there are two "Jailer" films of 2023, one Tamil and one Malayalam): the id TMDB reports for its film is
// looked for among IMDb's candidates, and when TMDB has none the candidate whose cast matches TMDB's cast is taken. It adds to a film TMDB (or another source) found; it is never the film's source, so
// nothing from IMDb is written to the graph and no IMDb text is shown beyond the id and a poster address.

struct MusicIMDbHit: Sendable, Equatable {
    var id: String
    var title: String
    var year: Int?
    var cast: [String]
    var poster: String?
}

enum MusicIMDbSuggestion {
    /// The query as the search box wants it: lower case, no accents, words joined by underscores, nothing but letters and digits. A title with none (written in another script) gives "".
    static func slug(_ title: String) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        var words: [String] = [], current = ""
        for ch in folded.unicodeScalars {
            let letter = (ch.value >= 97 && ch.value <= 122) || (ch.value >= 48 && ch.value <= 57)
            if letter { current.unicodeScalars.append(ch) }
            else if ch == " " || ch == "-" || ch == "_" { if !current.isEmpty { words.append(current); current = "" } }
            // anything else (punctuation, another script) is dropped
        }
        if !current.isEmpty { words.append(current) }
        return words.joined(separator: "_")
    }

    static func url(for title: String) -> URL? {
        let s = slug(title)
        return s.isEmpty || s.count > 120 ? nil : URL(string: "https://v3.sg.media-imdb.com/suggestion/x/\(s).json")
    }

    /// The films in an answer (people, series, videos and the rest are left out), in IMDb's order.
    static func parse(_ data: Data) -> [MusicIMDbHit] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let rows = root["d"] as? [[String: Any]] else { return [] }
        return rows.compactMap { r in
            guard let id = r["id"] as? String, id.hasPrefix("tt"), id.count <= 14, (r["qid"] as? String) == "movie",
                  let title = (r["l"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty, title.count <= 200 else { return nil }
            let cast = ((r["s"] as? String) ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let poster = ((r["i"] as? [String: Any])?["imageUrl"] as? String).flatMap { $0.hasPrefix("https://") ? $0 : nil }
            return MusicIMDbHit(id: id, title: title, year: (r["y"] as? Int) ?? (r["y"] as? Double).map(Int.init), cast: cast, poster: poster)
        }
    }

    /// The poster at a width of `width` points. IMDb's picture addresses carry their size before the extension (`..._V1_.jpg` is the original); only such an address is changed.
    static func sizedPoster(_ url: String, width: Int = 500) -> String {
        guard url.contains("media-amazon.com/images/"), let r = url.range(of: #"\._V1_[^/]*\.(jpg|png)$"#, options: .regularExpression) else { return url }
        let ext = url.hasSuffix(".png") ? "png" : "jpg"
        return String(url[..<r.lowerBound]) + "._V1_SX\(max(100, min(width, 1500))).\(ext)"
    }

    /// Whether IMDb's candidate could be the film asked for: the title as a film is matched everywhere (a year within one, else an exact title), or the year is the same and most of the words are.
    static func plausible(_ hit: MusicIMDbHit, for identity: MusicFilmIdentity) -> Bool {
        if MusicFilmMatch.score(identity: identity, titles: [hit.title], year: hit.year, language: nil) != nil { return true }
        guard let want = identity.year, want == hit.year else { return false }
        func words(_ s: String) -> Set<String> { Set(MusicText.normalize(s).split(separator: " ").map(String.init).filter { $0.count > 1 || $0.allSatisfy(\.isNumber) }) }
        let a = words(identity.title), b = words(hit.title)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return Double(a.intersection(b).count) / Double(a.union(b).count) >= 0.5
    }
}

struct MusicIMDbEnricher: Sendable {
    var http: MusicHTTP = MusicHTTP()

    /// The plausible films for an identity, at most four. Nothing (not an error) for a title with no letters in it.
    func candidates(for identity: MusicFilmIdentity) async throws -> [MusicIMDbHit] {
        guard let url = MusicIMDbSuggestion.url(for: identity.title) else { return [] }
        let data = try await http.get(url, headers: ["User-Agent": "Mozilla/5.0", "Accept": "application/json"])
        return Array(MusicIMDbSuggestion.parse(data).filter { MusicIMDbSuggestion.plausible($0, for: identity) }.prefix(4))
    }
}

enum MusicFilmEnrichment {
    struct Outcome: Equatable, Sendable {
        var filled: [String] = []
        /// IMDb had a candidate for the same film year and name but not the id the source reported: the two disagree about which film this is.
        var conflict = false
    }

    /// Adds what IMDb knows to a film another source found. Nothing the source already has is replaced.
    @discardableResult
    static func apply(_ hits: [MusicIMDbHit], to info: inout MusicFilmInfo) -> Outcome {
        guard !hits.isEmpty else { return Outcome() }
        var out = Outcome()
        let chosen: MusicIMDbHit?
        if let id = info.imdbID {
            chosen = hits.first { $0.id == id }
            if chosen == nil, hits.contains(where: { $0.year == info.year && MusicTransliterationKey.similarity(info.title, $0.title) >= 0.95 }) { out.conflict = true }
        } else {
            let sameYear = hits.filter { info.year == nil || $0.year == nil || abs(($0.year ?? 0) - (info.year ?? 0)) <= 1 }
            func overlap(_ h: MusicIMDbHit) -> Int { h.cast.filter { c in info.cast.contains { MusicTransliterationKey.similarity($0.name, c) >= 0.9 } }.count }
            if sameYear.count == 1 { chosen = sameYear[0] }
            else if !info.cast.isEmpty, let best = sameYear.max(by: { overlap($0) < overlap($1) }), overlap(best) >= 1 { chosen = best }
            else { chosen = nil }            // two films of the same name and year and nothing to tell them apart: none is taken
        }
        guard let hit = chosen else { return out }
        if info.imdbID == nil { info.imdbID = hit.id; out.filled.append("imdb id") }
        if info.poster == nil, let p = hit.poster { info.poster = MusicIMDbSuggestion.sizedPoster(p); out.filled.append("poster") }
        if info.cast.isEmpty, !hit.cast.isEmpty { info.cast = hit.cast.prefix(6).map { MusicFilmPerson(name: $0) }; out.filled.append("cast") }
        if info.year == nil, let y = hit.year { info.year = y; out.filled.append("year") }
        return out
    }
}
