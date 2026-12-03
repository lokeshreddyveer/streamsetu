import Foundation

// The genre registry (Section 1.5): every genre MusicBrainz names, and the parent/subgenre relationships Wikidata records between them (a Wikidata genre item that carries a MusicBrainz genre id and a "subclass of"
// another one that does). Nothing is invented: a genre without a verified relationship simply has none listed. Read once, kept on disk for a week, refreshed in the background.

struct ExploreGenreRegistry: Codable, Sendable, Equatable {
    struct Genre: Codable, Sendable, Hashable { var id: String; var name: String }
    var genres: [Genre]
    /// (child id, parent id), verified by Wikidata.
    var pairs: [[String]]
    var savedAt: Date

    private var byID: [String: Genre] { Dictionary(genres.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }

    func genre(key: String) -> Genre? { genres.first { ExploreCategoryCatalog.key($0.name) == key } }
    func parents(of g: Genre) -> [Genre] { let m = byID; return pairs.filter { $0.count == 2 && $0[0] == g.id }.compactMap { m[$0[1]] }.sorted { $0.name < $1.name } }
    func children(of g: Genre) -> [Genre] { let m = byID; return pairs.filter { $0.count == 2 && $0[1] == g.id }.compactMap { m[$0[0]] }.sorted { $0.name < $1.name } }

    // MARK: parsing (pure)
    static func parseGenres(_ data: Data) -> (genres: [Genre], count: Int) {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return ([], 0) }
        let list = ((o["genres"] as? [[String: Any]]) ?? []).compactMap { d -> Genre? in
            guard let id = d["id"] as? String, let n = d["name"] as? String, !n.isEmpty else { return nil }
            return Genre(id: id, name: n)
        }
        return (list, (o["genre-count"] as? Int) ?? list.count)
    }

    static func parsePairs(_ data: Data) -> [[String]] {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let rows = (o["results"] as? [String: Any])?["bindings"] as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        return rows.compactMap { r in
            guard let c = (r["c"] as? [String: Any])?["value"] as? String, let p = (r["p"] as? [String: Any])?["value"] as? String, c != p, seen.insert(c + p).inserted else { return nil }
            return [c, p]
        }
    }

    static let sparql = "SELECT ?c ?p WHERE { ?cg wdt:P8052 ?c . ?cg wdt:P279 ?pg . ?pg wdt:P8052 ?p }"
    static let maxAge: TimeInterval = 7 * 86_400

    static func cacheFile() -> URL? {
        // Automation runs use a throwaway data folder, so the registry is kept in a temporary folder of its own instead: a repeated launch then reads it from disk, as a person's second launch does, and never touches their data.
        if TestIsolation.isIsolated {
            return FileManager.default.temporaryDirectory.appendingPathComponent("streamsetu-uitest-cache", isDirectory: true).appendingPathComponent("genre-registry.json")
        }
        return MusicStorage.subfolder("Explore").appendingPathComponent("genre-registry.json")
    }

    static func cached(_ file: URL?, now: Date = Date()) -> (registry: ExploreGenreRegistry, fresh: Bool)? {
        guard let file, let d = try? Data(contentsOf: file), let r = try? JSONDecoder().decode(ExploreGenreRegistry.self, from: d), !r.genres.isEmpty else { return nil }
        return (r, now.timeIntervalSince(r.savedAt) < maxAge)
    }

    /// The genres in pages of 100 (MusicBrainz's own pacing through the governed transport), then the Wikidata pairs. A failed Wikidata read leaves the genres without relationships rather than failing.
    static func fetch(transport: any MusicMetadataTransport, now: Date = Date()) async throws -> ExploreGenreRegistry {
        let base = URL(string: "https://musicbrainz.org/ws/2/genre/all")!
        // the Wikidata relationships come from another host, so they are asked while MusicBrainz's paced pages are still coming, not after the last one
        async let relationships: Data? = try? await transport.get(URL(string: "https://query.wikidata.org/sparql")!, query: ["query": sparql, "format": "json"], headers: MusicSourceKit.headers.merging(["Accept": "application/sparql-results+json"]) { _, n in n })
        var all: [Genre] = [], total = Int.max, offset = 0
        while offset < total && offset < 5000 {
            let d = try await transport.get(base, query: ["fmt": "json", "limit": "100", "offset": String(offset)], headers: MusicSourceKit.headers)
            let p = parseGenres(d)
            if p.genres.isEmpty { break }
            all += p.genres; total = p.count; offset += 100
        }
        if all.isEmpty { throw MusicError.notFound }
        var pairs: [[String]] = []
        if let d = await relationships { pairs = parsePairs(d) }
        let ids = Set(all.map(\.id))
        return ExploreGenreRegistry(genres: all, pairs: pairs.filter { ids.contains($0[0]) && ids.contains($0[1]) }, savedAt: now)
    }

    static func save(_ r: ExploreGenreRegistry, to file: URL?) {
        guard let file, let d = try? JSONEncoder().encode(r) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: file, options: .atomic)
    }
}

typealias ExploreGenreRegistryLoader = @Sendable () async throws -> ExploreGenreRegistry
