import Foundation

// Tables a source publishes about itself, learned by asking and kept for a while: which countries Deezer has a national chart for, which genres Deezer cuts its charts to, which countries YouTube Music charts.
// Explore has no genre list of Apple's: a genre is one the MusicBrainz registry names (or a source's own, where the registry has none), and a source's genres are mapped to it by name (`ExploreGenreCharts`).
// The app does not write these lists; it reads them from the services and keeps the last good copy when a service is down.

/// One genre of a provider's own taxonomy. The id is namespaced by the provider ("deezer:132") so a genre is never taken for another provider's.
struct ExploreGenre: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    /// The id of the parent genre, nil for a top-level genre.
    var parent: String?
}

struct ExploreLearnedTables: Codable, Equatable, Sendable {
    /// Region code to the id of Deezer's national chart playlist.
    var deezerCharts: [String: String] = [:]
    /// Region codes YouTube Music's own service lists as having charts (lower case).
    var youTubeCountries: Set<String> = []
    /// Deezer's genres ("deezer:132"), flat: its worldwide charts can be cut to each of them.
    var deezerGenres: [ExploreGenre] = []
    var updated: Date = .distantPast

    static let empty = ExploreLearnedTables()
    var isEmpty: Bool { deezerCharts.isEmpty && youTubeCountries.isEmpty && deezerGenres.isEmpty }

    init(deezerCharts: [String: String] = [:], youTubeCountries: Set<String> = [], deezerGenres: [ExploreGenre] = [], updated: Date = .distantPast) {
        self.deezerCharts = deezerCharts; self.youTubeCountries = youTubeCountries; self.deezerGenres = deezerGenres; self.updated = updated
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        deezerCharts = try c.decodeIfPresent([String: String].self, forKey: .deezerCharts) ?? [:]
        youTubeCountries = try c.decodeIfPresent(Set<String>.self, forKey: .youTubeCountries) ?? []
        deezerGenres = try c.decodeIfPresent([ExploreGenre].self, forKey: .deezerGenres) ?? []   // a copy learned before these existed has none
        updated = try c.decodeIfPresent(Date.self, forKey: .updated) ?? .distantPast
    }
    private enum Keys: String, CodingKey { case deezerCharts, youTubeCountries, deezerGenres, updated }

    /// Every genre of a source's own that a chart can be cut to (Deezer's; the registry and the other sources' tables map onto these by name).
    var allGenres: [ExploreGenre] { deezerGenres }
}

struct ExploreLearnedStore: @unchecked Sendable {
    var file: URL? = {
        guard !TestIsolation.isIsolated else { return nil }
        return MusicStorage.subfolder("Explore").appendingPathComponent("learned.json")
    }()

    func load() -> ExploreLearnedTables {
        guard let file, let data = try? Data(contentsOf: file), let t = try? JSONDecoder().decode(ExploreLearnedTables.self, from: data) else { return .empty }
        return t
    }

    func save(_ t: ExploreLearnedTables) {
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(t) { try? data.write(to: file, options: .atomic) }
    }
}

/// Region names as a service writes them. A service's "Top <name>" is matched to a region by the system's English name for it (nothing is listed here for a country), plus the few short forms services
/// use that no region table carries (data, below).
enum ExploreRegionNames {
    static func normalize(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en"))
        let spaced = folded.replacingOccurrences(of: "&", with: " and ").replacingOccurrences(of: "’", with: "").replacingOccurrences(of: "'", with: "")
        let letters = spaced.map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(letters).split(separator: " ").filter { $0 != "the" }.joined(separator: " ")
    }

    /// Normalised English name to region code, for every region the app lists.
    static let byEnglishName: [String: String] = {
        let en = Locale(identifier: "en")
        var out: [String: String] = [:]
        for r in MusicDiscoveryRegion.supported {
            if let name = en.localizedString(forRegionCode: r.code) { out[normalize(name)] = r.code }
        }
        for (alias, code) in ExploreRegionAliases.shortForms where out.values.contains(code) { out[normalize(alias)] = code }
        return out
    }()

    static func region(forName name: String) -> String? { byEnglishName[normalize(name)] }
}

enum ExploreLearning {
    /// The account whose public playlists are Deezer's own national charts ("Top <country>").
    static let deezerChartsAccount = "637006841"

    /// "Top <name>" playlists that name a region and carry no year or audience word: a national chart. Anything else (a year, "Women", "Songcatcher") is not a place's chart and is left out.
    static func deezerNationalCharts(from playlists: [(id: String, title: String)]) -> [String: String] {
        var out: [String: String] = [:]
        for p in playlists {
            guard p.title.hasPrefix("Top "), !p.title.contains(where: \.isNumber) else { continue }
            let name = String(p.title.dropFirst(4))
            guard let region = ExploreRegionNames.region(forName: name) else { continue }
            if out[region] == nil { out[region] = p.id }
        }
        return out
    }

    static func parseDeezerPlaylists(_ data: Data) -> [(id: String, title: String)] {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let rows = obj["data"] as? [[String: Any]] else { return [] }
        return rows.compactMap { d in
            guard let title = d["title"] as? String else { return nil }
            let id = (d["id"] as? Int).map(String.init) ?? (d["id"] as? String)
            return id.map { ($0, title) }
        }
    }

    /// Deezer's genres from its genre list (the "All" entry is the plain chart and is not a genre).
    static func parseDeezerGenres(_ data: Data) -> [ExploreGenre] {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let rows = obj["data"] as? [[String: Any]] else { return [] }
        return rows.compactMap { d in
            guard let name = d["name"] as? String, let id = (d["id"] as? Int) ?? (d["id"] as? String).flatMap(Int.init), id != 0 else { return nil }
            return ExploreGenre(id: "deezer:\(id)", name: name, parent: nil)
        }
    }

    /// The tables, learned now; a part that cannot be learned keeps its old copy. `youTubeCountries` is asked of the app's own provider.
    static func refresh(old: ExploreLearnedTables, http: MusicHTTP = MusicHTTP(), youTubeCountries: (@Sendable () async -> Set<String>)?) async -> ExploreLearnedTables {
        var t = old
        if let url = URL(string: "https://api.deezer.com/user/\(deezerChartsAccount)/playlists"), let data = try? await http.get(url, query: ["limit": "200"]) {
            let charts = deezerNationalCharts(from: parseDeezerPlaylists(data))
            if !charts.isEmpty { t.deezerCharts = charts }
        }
        if let url = URL(string: "https://api.deezer.com/genre"), let data = try? await http.get(url) {
            let genres = parseDeezerGenres(data)
            if !genres.isEmpty { t.deezerGenres = genres }
        }
        if let youTubeCountries { let c = await youTubeCountries(); if !c.isEmpty { t.youTubeCountries = c } }
        // Fresh only when the tables that matter were learned: after a failed attempt (offline, a service blocked) the next launch tries again instead of waiting a week.
        let complete = !t.deezerCharts.isEmpty && !t.deezerGenres.isEmpty && (youTubeCountries == nil || !t.youTubeCountries.isEmpty)
        t.updated = complete ? Date() : old.updated
        return t
    }

    /// Learned tables stay good this long before they are learned again.
    static let lifetime: TimeInterval = 7 * 86_400
}
