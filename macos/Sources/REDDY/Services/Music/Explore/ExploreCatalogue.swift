import Foundation

// Catalogue discovery (Section 1.5): what MusicBrainz knows, searched by date, genre tag, release type or release language, so a decade, a year, a genre or a language has albums, recordings and artists whether or not anyone has
// ranked them. MusicBrainz orders these by how well they match the query, not by popularity, and the page says so. Pure query building and parsing; the network goes through the app's governed transport (one request a
// second to MusicBrainz, the Cover Art Archive on its own lane).

struct ExploreCatalogueQuery: Hashable, Sendable {
    var fromYear: Int?
    var toYear: Int?
    /// A MusicBrainz genre tag ("rock").
    var genre: String?
    /// "album", "single" or "ep".
    var type: String?
    /// ISO 639-3 release language ("hin"), for a release search.
    var language: String?
    var offset = 0
    /// New releases: official releases of the last this-many days (dates are ignored when this is set).
    var recentDays: Int?
    /// True: only what is tagged instrumental; false: what is not; nil: both (a tag users gave, not an analysis of the audio).
    var instrumental: Bool?
    /// Several tags, any of which counts (a specialty's tags); an artist role tag; a MusicBrainz id (a composer or a work); free text (an instrument's name).
    var tags: [String] = []
    var role: String?
    var groupsOnly = false
    var mbid: String?
    var text: String?
    var key: String { [recentDays.map { "r\($0)" } ?? "", instrumental.map { $0 ? "i" : "v" } ?? "", tags.joined(separator: ","), role ?? "", groupsOnly ? "g" : "", mbid ?? "", text ?? "", fromYear.map(String.init) ?? "", toYear.map(String.init) ?? "", genre ?? "", type ?? "", language ?? "", String(offset)].joined(separator: "|") }
}

struct ExploreCataloguePage: Sendable {
    var albums: [MusicAlbum]
    var songs: [MusicTrack]
    /// The artists credited on what was found, each once (derived from the results, not a ranking).
    var artists: [MusicArtist]
    /// The genre tags of the results with how many results carry them: the genres to filter by here, read from the results.
    var tags: [(name: String, count: Int)]
    /// How many MusicBrainz says match in all.
    var total: Int
    /// Things that are not albums, songs or artists: musical works and instruments.
    var entities: [ExploreEntity] = []
}

/// A musical work or an instrument, an entity of its own (never a recording or a release).
struct ExploreEntity: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var detail: String?
}

typealias ExploreCatalogueLoader = @Sendable (ExploreCatalogueQuery, ExploreCatalogueKind) async throws -> ExploreCataloguePage
enum ExploreCatalogueKind: String, Sendable { case albums, songs, newReleases, artists, works, workRecordings, movements, instruments }

enum ExploreCatalogue {
    static let pageSize = 24

    /// The Lucene query: a date range (`firstreleasedate` for release groups and recordings, `date` for releases), a tag, a primary type and a language, joined with AND.
    static func lucene(_ q: ExploreCatalogueQuery, kind: ExploreCatalogueKind, now: Date = Date()) -> String {
        var parts: [String] = []
        if kind == .artists {
            var a: [String] = []
            if let g = tagGroup(q.tags) { a.append(g) }
            if let r = q.role { a.append("tag:\"\(sanitised(r))\"") }
            a.append(q.groupsOnly ? "type:group" : "type:person")
            return a.joined(separator: " AND ")
        }
        if kind == .instruments {
            var a: [String] = []
            if let t = q.text, !t.isEmpty { a.append(sanitisedText(t)) }
            if let r = q.role { a.append("type:\"\(sanitised(r))\"") }
            return a.isEmpty ? "type:*" : a.joined(separator: " AND ")
        }
        if kind == .works || kind == .workRecordings || kind == .movements { return "*:*" }
        if kind == .newReleases {
            // official releases of the last days (negative: the coming days), searched by release date; a genre is a tag and a language is the release language
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
            let days = q.recentDays ?? 90
            let from = days >= 0 ? now.addingTimeInterval(-Double(days) * 86_400) : now, to = days >= 0 ? now : now.addingTimeInterval(Double(-days) * 86_400)
            parts.append("date:[\(f.string(from: from)) TO \(f.string(from: to))]")
            parts.append("status:official")
            if let l = q.language { parts.append("lang:" + l) }
            if let g = q.genre { parts.append("tag:\"\(sanitised(g))\"") }
            if let t = q.type, let c = typeClause(t) { parts.append(c) }
        } else if q.language != nil {
            // a release search (language is a property of the release)
            if let f = q.fromYear { parts.append("date:[\(f) TO \(q.toYear ?? f)]") }
            if let l = q.language { parts.append("lang:" + l) }
            parts.append("status:official")
            if let g = q.genre { parts.append("tag:\"\(sanitised(g))\"") }
            if let t = q.type, let c = typeClause(t) { parts.append(c) }
        } else {
            if let f = q.fromYear { parts.append("firstreleasedate:[\(f) TO \(q.toYear ?? f)]") }
            if let g = q.genre { parts.append("tag:\"\(sanitised(g))\"") }
            if kind == .albums {
                if let t = q.type, let c = typeClause(t) { parts.append(c) }
                if q.type == nil || !secondaryTypes.contains(q.type!) { parts.append("NOT secondarytype:*") }
            }
        }
        if let g = tagGroup(q.tags) { parts.append(g) }
        if let i = q.instrumental { parts.append(i ? "tag:\"instrumental\"" : "NOT tag:\"instrumental\"") }
        return parts.isEmpty ? "*:*" : parts.joined(separator: " AND ")
    }

    /// Release types that MusicBrainz records as a secondary type (live, compilation, soundtrack); the rest are primary types.
    static let secondaryTypes: Set<String> = ["live", "compilation", "soundtrack"]
    private static func typeClause(_ t: String) -> String? { secondaryTypes.contains(t) ? "secondarytype:" + t : "primarytype:" + t }

    private static func tagGroup(_ tags: [String]) -> String? {
        let t = tags.map { "tag:\"\(sanitised($0))\"" }
        return t.isEmpty ? nil : (t.count == 1 ? t[0] : "(" + t.joined(separator: " OR ") + ")")
    }
    static func sanitisedText(_ s: String) -> String { sanitised(s) }

    /// A quote or a backslash in a name would end the query's phrase early.
    static func sanitised(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: " ").replacingOccurrences(of: "\"", with: " ").trimmingCharacters(in: .whitespaces) }

    static func coverURL(group: String) -> String { "https://coverartarchive.org/release-group/\(group)/front-500" }

    private static func credits(_ d: [String: Any]) -> [MusicArtistRef] {
        ((d["artist-credit"] as? [[String: Any]]) ?? []).compactMap { c in
            guard let name = (c["name"] as? String) ?? ((c["artist"] as? [String: Any])?["name"] as? String), !name.isEmpty else { return nil }
            return MusicArtistRef(id: ((c["artist"] as? [String: Any])?["id"] as? String) ?? "", name: name)
        }
    }

    struct Group: Sendable { var groupID: String; var releaseID: String?; var album: MusicAlbum; var tags: [String] }

    /// Release groups of a search answer. An album's id is the id of one of its releases (the album page reads a release), and its cover is the release group's front cover.
    static func parseGroups(_ data: Data) -> (groups: [Group], total: Int) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return ([], 0) }
        let rows = (obj["release-groups"] as? [[String: Any]]) ?? []
        let groups: [Group] = rows.compactMap { d in
            guard let gid = d["id"] as? String, let title = (d["title"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty else { return nil }
            let release = ((d["releases"] as? [[String: Any]])?.first?["id"] as? String)
            let a = MusicAlbum(id: release ?? gid, providerID: ListenBrainzDiscoveryProvider.id, title: title, artists: credits(d), thumbnails: [MusicThumbnail(url: coverURL(group: gid), width: 500, height: 500)],
                               releaseDate: d["first-release-date"] as? String, albumType: d["primary-type"] as? String)
            return Group(groupID: gid, releaseID: release, album: a, tags: ((d["tags"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String })
        }
        return (groups, (obj["count"] as? Int) ?? 0)
    }

    /// Releases of a release-language search (the same answer shape as the release feed's): one per release group.
    static func parseReleases(_ data: Data) -> (groups: [Group], total: Int) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return ([], 0) }
        var seen = Set<String>()
        let groups: [Group] = ((obj["releases"] as? [[String: Any]]) ?? []).compactMap { d in
            guard let id = d["id"] as? String, let title = (d["title"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty else { return nil }
            let gid = ((d["release-group"] as? [String: Any])?["id"] as? String) ?? id
            guard seen.insert(gid).inserted else { return nil }
            let a = MusicAlbum(id: id, providerID: ListenBrainzDiscoveryProvider.id, title: title, artists: credits(d), thumbnails: [MusicThumbnail(url: coverURL(group: gid), width: 500, height: 500)],
                               releaseDate: d["date"] as? String, albumType: (d["release-group"] as? [String: Any])?["primary-type"] as? String)
            return Group(groupID: gid, releaseID: id, album: a, tags: [])
        }
        return (groups, (obj["count"] as? Int) ?? 0)
    }

    static func parseRecordings(_ data: Data) -> (songs: [MusicTrack], total: Int) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return ([], 0) }
        let songs: [MusicTrack] = ((obj["recordings"] as? [[String: Any]]) ?? []).compactMap { d in
            guard let id = d["id"] as? String, let title = (d["title"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty else { return nil }
            let artists = credits(d)
            let rel = (d["releases"] as? [[String: Any]])?.first
            let rid = rel?["id"] as? String, gid = (rel?["release-group"] as? [String: Any])?["id"] as? String
            let album = (rel?["title"] as? String).map { MusicAlbumRef(id: rid ?? "", title: $0, thumbnails: gid.map { [MusicThumbnail(url: coverURL(group: $0), width: 500, height: 500)] } ?? []) }
            return MusicTrack(id: id, providerID: ListenBrainzDiscoveryProvider.id, title: title, durationMs: Int64((d["length"] as? Int) ?? 0), artists: artists, album: album, thumbnails: album?.thumbnails ?? [])
        }
        return (songs, (obj["count"] as? Int) ?? 0)
    }

    static func parseArtists(_ data: Data) -> (artists: [MusicArtist], total: Int) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return ([], 0) }
        let artists: [MusicArtist] = ((obj["artists"] as? [[String: Any]]) ?? []).compactMap { d in
            guard let id = d["id"] as? String, let name = d["name"] as? String, !name.isEmpty else { return nil }
            return MusicArtist(id: id, providerID: ListenBrainzDiscoveryProvider.id, name: name)
        }
        return (artists, (obj["count"] as? Int) ?? 0)
    }

    /// Musical works browsed by composer: the title, the kind of work MusicBrainz records (when it does) and nothing else.
    static func parseWorks(_ data: Data) -> (works: [ExploreEntity], total: Int) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return ([], 0) }
        var seen = Set<String>()
        let works: [ExploreEntity] = ((obj["works"] as? [[String: Any]]) ?? []).compactMap { d in
            guard let id = d["id"] as? String, let title = (d["title"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty, seen.insert(title.lowercased()).inserted else { return nil }
            let dis = (d["disambiguation"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return ExploreEntity(id: id, name: title, detail: (d["type"] as? String) ?? dis)
        }
        return (works, (obj["work-count"] as? Int) ?? ((obj["count"] as? Int) ?? 0))
    }

    /// The movements and sections of a work: the works it is made of (MusicBrainz "parts"), in the order the relationship gives them. A movement is a work of its own, with its own recordings.
    static func parseMovements(_ data: Data) -> [ExploreEntity] {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        return ((obj["relations"] as? [[String: Any]]) ?? []).compactMap { r in
            guard (r["type"] as? String) == "parts", (r["direction"] as? String) == "forward", let w = r["work"] as? [String: Any], let id = w["id"] as? String, let t = w["title"] as? String else { return nil }
            return ExploreEntity(id: id, name: t, detail: nil)
        }
    }

    static func parseInstruments(_ data: Data) -> (instruments: [ExploreEntity], total: Int) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return ([], 0) }
        let list: [ExploreEntity] = ((obj["instruments"] as? [[String: Any]]) ?? []).compactMap { d in
            guard let id = d["id"] as? String, let name = (d["name"] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
            return ExploreEntity(id: id, name: name, detail: d["type"] as? String)
        }
        return (list, (obj["count"] as? Int) ?? 0)
    }

    /// Everything a page of the catalogue needs from the groups: albums, the credited artists once each, and the tags counted.
    static func page(groups: [Group], total: Int) -> ExploreCataloguePage {
        var seen = Set<String>(), artists: [MusicArtist] = [], counts: [String: Int] = [:]
        for g in groups {
            for a in g.album.artists where seen.insert(a.id.isEmpty ? a.name : a.id).inserted { artists.append(MusicArtist(id: a.id, providerID: a.id.isEmpty ? "" : ListenBrainzDiscoveryProvider.id, name: a.name)) }
            for t in Set(g.tags.map { $0.lowercased() }) { counts[t, default: 0] += 1 }
        }
        let tags = counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(16).map { (name: $0.key, count: $0.value) }
        return ExploreCataloguePage(albums: groups.map(\.album), songs: [], artists: artists, tags: tags, total: total)
    }

    /// The live loader: MusicBrainz through the governed transport; albums whose cover the Cover Art Archive does not have are left out (a blank square is never shown).
    static func live(transport: any MusicMetadataTransport) -> ExploreCatalogueLoader {
        return { q, kind in
            let base = URL(string: "https://musicbrainz.org/ws/2/")!
            let query = lucene(q, kind: kind)
            switch kind {
            case .artists:
                let data = try await transport.get(base.appendingPathComponent("artist"), query: ["query": query, "limit": String(pageSize), "offset": String(q.offset), "fmt": "json"], headers: MusicSourceKit.headers)
                let r = parseArtists(data)
                if r.artists.isEmpty { throw MusicError.notFound }
                return ExploreCataloguePage(albums: [], songs: [], artists: r.artists, tags: [], total: r.total)
            case .works:
                guard let id = q.mbid else { throw MusicError.notFound }
                let data = try await transport.get(base.appendingPathComponent("work"), query: ["artist": id, "limit": "100", "offset": String(q.offset), "fmt": "json"], headers: MusicSourceKit.headers)
                let r = parseWorks(data)
                if r.works.isEmpty { throw MusicError.notFound }
                return ExploreCataloguePage(albums: [], songs: [], artists: [], tags: [], total: r.total, entities: r.works)
            case .movements:
                guard let id = q.mbid else { throw MusicError.notFound }
                let data = try await transport.get(base.appendingPathComponent("work/" + id), query: ["inc": "work-rels", "fmt": "json"], headers: MusicSourceKit.headers)
                let parts = parseMovements(data)
                if parts.isEmpty { throw MusicError.notFound }
                return ExploreCataloguePage(albums: [], songs: [], artists: [], tags: [], total: parts.count, entities: parts)
            case .workRecordings:
                guard let id = q.mbid else { throw MusicError.notFound }
                let data = try await transport.get(base.appendingPathComponent("recording"), query: ["work": id, "inc": "artist-credits", "limit": String(pageSize), "offset": String(q.offset), "fmt": "json"], headers: MusicSourceKit.headers)
                let r = parseRecordings(data)
                if r.songs.isEmpty { throw MusicError.notFound }
                return ExploreCataloguePage(albums: [], songs: r.songs, artists: [], tags: [], total: r.total)
            case .instruments:
                let data = try await transport.get(base.appendingPathComponent("instrument"), query: ["query": query, "limit": "100", "offset": String(q.offset), "fmt": "json"], headers: MusicSourceKit.headers)
                let r = parseInstruments(data)
                if r.instruments.isEmpty { throw MusicError.notFound }
                return ExploreCataloguePage(albums: [], songs: [], artists: [], tags: [], total: r.total, entities: r.instruments)
            case .songs:
                let data = try await transport.get(base.appendingPathComponent("recording"), query: ["query": query, "limit": String(pageSize), "offset": String(q.offset), "fmt": "json"], headers: MusicSourceKit.headers)
                let r = parseRecordings(data)
                if r.songs.isEmpty { throw MusicError.notFound }
                return ExploreCataloguePage(albums: [], songs: r.songs, artists: [], tags: [], total: r.total)
            case .newReleases:
                let data = try await transport.get(base.appendingPathComponent("release"), query: ["query": query, "limit": "100", "fmt": "json"], headers: MusicSourceKit.headers)
                let parsed = parseReleases(data)
                if parsed.groups.isEmpty { throw MusicError.notFound }
                // newest first (the search orders by match); a page is a slice of the sorted list
                let sorted = parsed.groups.sorted { ($0.album.releaseDate ?? "") > ($1.album.releaseDate ?? "") }
                let slice = Array(sorted.dropFirst(q.offset).prefix(pageSize))
                if slice.isEmpty { throw MusicError.notFound }
                return page(groups: slice, total: sorted.count)
            case .albums:
                let wantsRelease = q.language != nil
                let data = try await transport.get(base.appendingPathComponent(wantsRelease ? "release" : "release-group"), query: ["query": query, "limit": String(pageSize), "offset": String(q.offset), "fmt": "json"], headers: MusicSourceKit.headers)
                let parsed = wantsRelease ? parseReleases(data) : parseGroups(data)
                if parsed.groups.isEmpty { throw MusicError.notFound }
                // content first: the cover of each album is its release group's front cover, loaded by the card when it is on screen (and cached by the image pipeline); nothing waits for artwork
                return page(groups: Array(parsed.groups.prefix(pageSize)), total: parsed.total)
            }
        }
    }

    /// The first decade the catalogue has real content for: asked upward from the 1800s until a decade has at least `minimum` release groups (a few stray early dates do not count). Nil when MusicBrainz cannot be asked.
    static func earliestDecade(transport: any MusicMetadataTransport, minimum: Int = 20, now: Int = ExploreCategoryCatalog.currentYear) async -> Int? {
        let url = URL(string: "https://musicbrainz.org/ws/2/release-group")!
        var d = 1800
        while d <= now {
            guard let data = try? await transport.get(url, query: ["query": "firstreleasedate:[\(d) TO \(d + 9)]", "limit": "1", "fmt": "json"], headers: MusicSourceKit.headers) else { return nil }
            if parseGroups(data).total >= minimum { return d }
            d += 10
        }
        return nil
    }
}
