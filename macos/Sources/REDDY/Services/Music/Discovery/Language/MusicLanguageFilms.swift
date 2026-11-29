import Foundation

/// The films and the people of a language, from TMDB through the app's own client (its key, pacing and the person's TMDB switch): the language's most popular films, and who acts in, directs and scores them.
/// A film language is the film's ORIGINAL language, so a Hindi dub of a Telugu film is a Telugu film.
struct MusicLangPerson: Sendable, Hashable, Identifiable {
    enum Role: String, Sendable { case actor, director, composer }
    var person: MusicFilmPerson
    var role: Role
    /// In how many of the language's top films this person has the role.
    var films: Int
    var id: String { role.rawValue + ":" + person.id }
}

enum MusicLanguageFilms {
    typealias Fetch = MusicFilmTMDBGate.Fetch

    static func discoverQuery(code: String, recentSince year: Int, topRated: Bool) -> [URLQueryItem] {
        var q = [URLQueryItem(name: "with_original_language", value: code), URLQueryItem(name: "include_adult", value: "false"), URLQueryItem(name: "language", value: MusicLanguagePolicy.tmdbText()),
                 URLQueryItem(name: "page", value: "1")]
        if topRated {
            q += [URLQueryItem(name: "sort_by", value: "vote_average.desc"), URLQueryItem(name: "vote_count.gte", value: "150")]
        } else {
            q += [URLQueryItem(name: "sort_by", value: "popularity.desc"), URLQueryItem(name: "primary_release_date.gte", value: "\(year)-01-01"), URLQueryItem(name: "vote_count.gte", value: "10")]
        }
        return q
    }

    /// The language's films: what is popular among the recent ones, then the best loved of all time, each film once.
    static func films(_ fetch: Fetch, language: MusicLanguage, now: Date = Date(), limit: Int = 24) async throws -> [MusicFilmCredit] {
        guard let code = language.code else { return [] }
        let year = Calendar.current.component(.year, from: now) - 12
        async let recent = fetch("/3/discover/movie", discoverQuery(code: code, recentSince: year, topRated: false))
        async let loved = fetch("/3/discover/movie", discoverQuery(code: code, recentSince: year, topRated: true))
        var out: [MusicFilmCredit] = []
        var seen = Set<Int>()
        for data in [try? await recent, try? await loved] {
            guard let data else { continue }
            for f in MusicFilmTMDBParser.credits(from: data) where !f.title.isEmpty && seen.insert(f.tmdbID).inserted { out.append(f) }
        }
        if out.isEmpty { throw MusicError.network("no films were found for this language") }
        return Array(out.prefix(limit))
    }

    /// The address of a picture the film service keeps, from its path and a size.
    static func imageAddress(_ path: String, size: String) -> String { let base = MusicFilmTMDBParser.imageBase; return base + size + path }

    struct Credits: Equatable, Sendable {
        var cast: [MusicFilmPerson] = []
        var directors: [MusicFilmPerson] = []
        var composers: [MusicFilmPerson] = []
    }

    static func parseCredits(_ data: Data, castLimit: Int = 6) -> Credits {
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return Credits() }
        func person(_ d: [String: Any]) -> MusicFilmPerson? {
            guard let name = (d["name"] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
            let id = (d["id"] as? Int) ?? (d["id"] as? NSNumber)?.intValue
            let photo = (d["profile_path"] as? String).flatMap { path -> String? in path.hasPrefix("/") ? Self.imageAddress(path, size: "w185") : nil }
            return MusicFilmPerson(tmdbID: id, wikidataID: nil, imdbID: nil, name: name, character: d["character"] as? String, photoURL: photo)
        }
        var c = Credits()
        let cast = (j["cast"] as? [[String: Any]] ?? []).sorted { (($0["order"] as? Int) ?? 999) < (($1["order"] as? Int) ?? 999) }
        c.cast = cast.prefix(castLimit).compactMap(person)
        for d in j["crew"] as? [[String: Any]] ?? [] {
            let job = (d["job"] as? String)?.lowercased() ?? ""
            guard let p = person(d) else { continue }
            if job == "director" { c.directors.append(p) }
            else if ["original music composer", "music", "composer", "music director", "songs"].contains(job) { c.composers.append(p) }
        }
        return c
    }

    /// The people who appear in the most of the films, by role, best first. A person is counted once a film.
    static func rank(_ credits: [Credits], perRole: Int = 20) -> [MusicLangPerson] {
        var counts: [String: (MusicLangPerson, Int)] = [:]
        var order: [String] = []
        for c in credits {
            for (role, people) in [(MusicLangPerson.Role.actor, c.cast), (.director, c.directors), (.composer, c.composers)] {
                var inThisFilm = Set<String>()
                for p in people {
                    let key = role.rawValue + ":" + p.id
                    guard inThisFilm.insert(key).inserted else { continue }
                    if let have = counts[key] { counts[key] = (have.0, have.1 + 1) } else { counts[key] = (MusicLangPerson(person: p, role: role, films: 1), 1); order.append(key) }
                }
            }
        }
        let all = order.compactMap { counts[$0] }.map { var x = $0.0; x.films = $0.1; return x }
        var out: [MusicLangPerson] = []
        for role in [MusicLangPerson.Role.actor, .composer, .director] {
            out += all.filter { $0.role == role }.sorted { $0.films != $1.films ? $0.films > $1.films : $0.person.name < $1.person.name }.prefix(perRole)
        }
        return out
    }

    /// The credits of the top films, a few at a time. A film whose credits fail is left out; the others still count.
    static func people(_ fetch: @escaping Fetch, films: [MusicFilmCredit], top: Int = 14, concurrency: Int = 4) async -> [MusicLangPerson] {
        var credits: [Credits] = []
        let chosen = Array(films.prefix(top))
        var i = 0
        while i < chosen.count {
            let batch = chosen[i..<min(i + concurrency, chosen.count)]
            let got = await withTaskGroup(of: Credits?.self) { g -> [Credits] in
                for f in batch { g.addTask { (try? await fetch("/3/movie/\(f.tmdbID)/credits", [URLQueryItem(name: "language", value: MusicLanguagePolicy.tmdbText())])).map { parseCredits($0) } } }
                var out: [Credits] = []
                for await c in g { if let c { out.append(c) } }
                return out
            }
            credits += got
            i += concurrency
        }
        return rank(credits)
    }
}
