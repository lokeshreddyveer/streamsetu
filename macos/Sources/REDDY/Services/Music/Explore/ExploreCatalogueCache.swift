import Foundation

// The catalogue's memory (Section 1.5): what MusicBrainz answered is kept on disk, so a category opened before opens at once, even in a new session. An answer inside its window is used as it is; an older one is shown at once
// and asked again in the background (stale while revalidate); two asks for the same page share one request. Failures are never stored. Nothing here names a country, a language or a genre.

actor ExploreCatalogueCache {
    struct Tag: Codable, Sendable { var name: String; var count: Int }
    struct Entry: Codable, Sendable {
        var albums: [MusicAlbum]; var songs: [MusicTrack]; var artists: [MusicArtist]; var tags: [Tag]; var total: Int; var fetchedAt: Date; var entities: [ExploreEntity]?
        var page: ExploreCataloguePage { ExploreCataloguePage(albums: albums, songs: songs, artists: artists, tags: tags.map { (name: $0.name, count: $0.count) }, total: total, entities: entities ?? []) }
    }

    private var entriesStore: [String: Entry] = [:]
    private var loaded = false
    /// Read from the file the first time it is needed, on the actor's own thread (creating the cache never touches the disk).
    private var entries: [String: Entry] {
        get { loadIfNeeded(); return entriesStore }
        set { loaded = true; entriesStore = newValue }
    }
    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let file, let data = try? Data(contentsOf: file), let stored = try? JSONDecoder().decode([String: Entry].self, from: data) { entriesStore = stored }
    }
    private var inflight: [String: Task<ExploreCataloguePage, Error>] = [:]
    private let file: URL?
    private let now: @Sendable () -> Date
    private let limit: Int
    /// Requests actually sent to the source (for tests and measurement).
    private(set) var sourceCalls = 0

    init(file: URL? = ExploreCatalogueCache.defaultFile, limit: Int = 160, now: @escaping @Sendable () -> Date = { Date() }) {
        self.file = file; self.limit = limit; self.now = now
    }

    static var defaultFile: URL? {
        guard !TestIsolation.isIsolated else { return nil }
        return MusicStorage.subfolder("Explore").appendingPathComponent("catalogue.json")
    }

    static func key(_ q: ExploreCatalogueQuery, _ kind: ExploreCatalogueKind) -> String { kind.rawValue + "|" + q.key }

    private func isFresh(_ e: Entry, _ k: ExploreCatalogueKind, _ key: String) -> Bool {
        ExploreCachePolicy.isFresh(fetchedAt: e.fetchedAt, now: now(), kind: k == .newReleases ? .newReleases : .catalogue, key: key)
    }

    /// The loader that answers from memory first and asks `underlying` only when it must.
    nonisolated func loader(over underlying: @escaping ExploreCatalogueLoader) -> ExploreCatalogueLoader {
        return { q, k in try await self.page(q, k, underlying) }
    }

    func page(_ q: ExploreCatalogueQuery, _ k: ExploreCatalogueKind, _ underlying: @escaping ExploreCatalogueLoader) async throws -> ExploreCataloguePage {
        let key = Self.key(q, k)
        if let e = entries[key] {
            if !isFresh(e, k, key) { Task { _ = try? await self.fetch(key, q, k, underlying) } }
            return e.page
        }
        return try await fetch(key, q, k, underlying)
    }

    private func fetch(_ key: String, _ q: ExploreCatalogueQuery, _ k: ExploreCatalogueKind, _ underlying: @escaping ExploreCatalogueLoader) async throws -> ExploreCataloguePage {
        if let t = inflight[key] { return try await t.value }
        sourceCalls += 1
        let t = Task { try await underlying(q, k) }
        inflight[key] = t
        do {
            let p = try await t.value
            inflight[key] = nil
            entries[key] = Entry(albums: p.albums, songs: p.songs, artists: p.artists, tags: p.tags.map { Tag(name: $0.name, count: $0.count) }, total: p.total, fetchedAt: now(), entities: p.entities.isEmpty ? nil : p.entities)
            trimAndSave()
            return p
        } catch { inflight[key] = nil; throw error }
    }

    var count: Int { entries.count }

    private func trimAndSave() {
        if entries.count > limit { for (k, _) in entries.sorted(by: { $0.value.fetchedAt < $1.value.fetchedAt }).prefix(entries.count - limit) { entries[k] = nil } }
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(entries) { try? data.write(to: file, options: .atomic) }
    }
}
