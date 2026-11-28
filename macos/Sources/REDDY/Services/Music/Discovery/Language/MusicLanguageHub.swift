import Foundation

/// One piece of a language's page as it arrives. Each source answers on its own and a failing one only leaves its part out.
enum MusicLanguageHubPart: Sendable {
    case songs([MusicTrack]), newSongs([MusicTrack]), albums([MusicAlbum]), playlists([MusicPlaylist]), singers([MusicArtist]), fresh([MusicAlbum])
    case films([MusicFilmCredit]), people([MusicLangPerson])
    /// A source that gave nothing: (what it was, why). For the log and the page's quiet note, never an error screen.
    case missing(String, String)
}

/// Everything a language's page shows, built up part by part. Pure.
struct MusicLanguageHubData: Sendable, Equatable {
    var songs: [MusicTrack] = []
    var newSongs: [MusicTrack] = []
    var albums: [MusicAlbum] = []
    var playlists: [MusicPlaylist] = []
    var singers: [MusicArtist] = []
    /// Every dated release found, newest first; `fresh(in:)` is what a window shows.
    var fresh: [MusicAlbum] = []
    var films: [MusicFilmCredit] = []
    var people: [MusicLangPerson] = []
    var missing: [String: String] = [:]

    var actors: [MusicLangPerson] { people.filter { $0.role == .actor } }
    var composers: [MusicLangPerson] { people.filter { $0.role == .composer } }
    var directors: [MusicLangPerson] { people.filter { $0.role == .director } }
    func fresh(in w: MusicNewWindow, now: Date = Date()) -> [MusicAlbum] { MusicFreshPool.releases(fresh, in: w, now: now) }
    /// "New songs" shows only songs the top list does not already hold.
    var newSongsNotInTop: [MusicTrack] { let top = Set(songs.map(\.uid)); return newSongs.filter { !top.contains($0.uid) } }
    var isEmpty: Bool { songs.isEmpty && newSongs.isEmpty && albums.isEmpty && playlists.isEmpty && singers.isEmpty && fresh.isEmpty && films.isEmpty && people.isEmpty }
    /// Songs to play from the page: the top songs, then the new ones, each once.
    var playable: [MusicTrack] { var seen = Set<String>(); return (songs + newSongs).filter { seen.insert($0.uid).inserted } }

    mutating func apply(_ part: MusicLanguageHubPart) {
        switch part {
        case .songs(let t): songs = t
        case .newSongs(let t): newSongs = t
        case .albums(let a): albums = a
        case .playlists(let p): playlists = p
        case .singers(let a): singers = a
        case .fresh(let a): fresh = a
        case .films(let f): films = f
        case .people(let p): people = p
        case .missing(let source, let why): missing[source] = why
        }
    }

    static func == (a: Self, b: Self) -> Bool {
        a.songs.map(\.uid) == b.songs.map(\.uid) && a.newSongs.map(\.uid) == b.newSongs.map(\.uid) && a.albums.map(\.uid) == b.albums.map(\.uid) && a.playlists.map(\.uid) == b.playlists.map(\.uid)
            && a.singers.map(\.uid) == b.singers.map(\.uid) && a.fresh.map(\.uid) == b.fresh.map(\.uid) && a.films.map(\.id) == b.films.map(\.id) && a.people.map(\.id) == b.people.map(\.id) && a.missing == b.missing
    }
}

/// Fills a language's page from every source there is, all at once: the music source's own searches, Last.fm's tags for the language, and TMDB's films. The same code for every language.
struct MusicLanguageHub: Sendable {
    var provider: (any MusicMetadataProvider)?
    var lastFM: MusicLastFMTags?
    var tmdb: MusicFilmTMDBGate.Fetch?
    /// The dated sources of new releases; tests put their own here.
    var fresh = MusicFreshReleases()
    var jioSaavn: (@Sendable (MusicLanguage) async throws -> [MusicAlbum])?
    var listenBrainz: (@Sendable () async throws -> [MusicFreshReleases.Release])?
    var now: @Sendable () -> Date = { Date() }
    /// How long one source may take before it is let go.
    var timeout: TimeInterval = 14
    /// Names found on Last.fm that are looked up on the music source, and how many lookups run at once.
    var resolveLimit = 24
    var concurrency = 5
    var listLimit = 40

    func load(_ l: MusicLanguage, deliver: @escaping @Sendable (MusicLanguageHubPart) async -> Void) async {
        let plan = MusicLanguageQueries.plan(for: l)
        await withTaskGroup(of: Void.self) { g in
            g.addTask { await self.guarded("songs", deliver) { .songs(try await self.tracks(plan.songs, l)) } }
            g.addTask { await self.guarded("new songs", deliver) { .newSongs(try await self.tracks(plan.newSongs, l)) } }
            g.addTask { await self.guarded("albums", deliver) { .albums(try await self.albums(plan.albums, l)) } }
            g.addTask { await self.guarded("playlists", deliver) { .playlists(try await self.playlists(plan.playlists, l)) } }
            g.addTask { await self.guarded("singers", deliver) { .singers(try await self.singers(plan.artists, l)) } }
            g.addTask { await self.guarded("new releases", deliver) { .fresh(try await self.freshAlbums(plan, l)) } }
            g.addTask { await self.filmsAndPeople(l, deliver) }
        }
    }

    // MARK: one source, isolated

    private func guarded(_ source: String, _ deliver: @escaping @Sendable (MusicLanguageHubPart) async -> Void, _ work: @escaping @Sendable () async throws -> MusicLanguageHubPart) async {
        do {
            let part = try await ytmWithTimeout(timeout) { try await work() }
            await deliver(part)
        } catch is CancellationError { return
        } catch { await deliver(.missing(source, (error as? MusicError)?.localizedDescription ?? "\(error)")) }
    }

    // MARK: searches on the music source

    private func requireProvider() throws -> any MusicMetadataProvider {
        guard let provider else { throw MusicError.unsupported("no music source is switched on") }
        return provider
    }

    /// Runs the queries together; one that fails is skipped, and none answering is an error. Results keep the order of the queries.
    private func each<T: Sendable>(_ queries: [String], _ ask: @escaping @Sendable (String) async throws -> [T]) async throws -> [T] {
        let results = await withTaskGroup(of: (Int, [T]?).self) { g -> [(Int, [T])] in
            for (i, q) in queries.enumerated() { g.addTask { (i, try? await ask(q)) } }
            var out: [(Int, [T])] = []
            for await (i, r) in g { if let r { out.append((i, r)) } }
            return out.sorted { $0.0 < $1.0 }
        }
        if results.isEmpty { throw MusicError.network("the source did not answer") }
        return results.flatMap(\.1)
    }

    private func tracks(_ queries: [String], _ l: MusicLanguage) async throws -> [MusicTrack] {
        let p = try requireProvider()
        let all = try await each(queries) { try await p.searchTracks($0, page: nil).items }
        return Self.unique(MusicLanguageFilter.tracks(all, language: l), key: \.uid, limit: listLimit)
    }

    private func playlists(_ queries: [String], _ l: MusicLanguage) async throws -> [MusicPlaylist] {
        let p = try requireProvider()
        let all = try await each(queries) { try await p.searchPlaylists($0, page: nil).items }
        return Self.unique(MusicLanguageFilter.playlists(all, language: l), key: { MusicText.normalize($0.name) }, limit: 24)
    }

    private func albums(_ queries: [String], _ l: MusicLanguage) async throws -> [MusicAlbum] {
        let p = try requireProvider()
        async let searched = try? each(queries) { try await p.searchAlbums($0, page: nil).items }
        async let named = lastFMAlbums(l, p)
        let merged = (await named) + ((await searched) ?? [])          // what the community tags for the language first, then what the search found
        if merged.isEmpty { throw MusicError.network("no albums found") }
        return Self.unique(MusicLanguageFilter.albums(merged, language: l), key: \.uid, limit: listLimit)
    }

    private func singers(_ queries: [String], _ l: MusicLanguage) async throws -> [MusicArtist] {
        let p = try requireProvider()
        async let searched = try? each(queries) { try await p.searchArtists($0, page: nil).items }
        async let named = lastFMArtists(l, p)
        let merged = (await named) + ((await searched) ?? [])
        if merged.isEmpty { throw MusicError.network("no artists found") }
        return Self.unique(MusicLanguageFilter.artists(merged, language: l), key: { MusicText.normalize($0.name) }, limit: listLimit)
    }

    // MARK: Last.fm names, found on the music source

    private func lastFMArtists(_ l: MusicLanguage, _ p: any MusicMetadataProvider) async -> [MusicArtist] {
        guard let lastFM else { return [] }
        var names: [MusicLastFMTags.Named] = []
        for tag in l.lastFMTags.prefix(2) { names += (try? await lastFM.artists(tag: tag, limit: 40)) ?? [] }
        let top = Self.unique(names, key: { MusicText.normalize($0.name) }, limit: resolveLimit)
        return await resolve(top) { n in
            let hits = (try? await p.searchArtists(n.name, page: nil).items) ?? []
            return hits.first { Self.same($0.name, n.name) }
        }
    }

    private func lastFMAlbums(_ l: MusicLanguage, _ p: any MusicMetadataProvider) async -> [MusicAlbum] {
        guard let lastFM else { return [] }
        var names: [MusicLastFMTags.Named] = []
        for tag in l.lastFMTags.prefix(2) { names += (try? await lastFM.albums(tag: tag, limit: 40)) ?? [] }
        let top = Self.unique(names, key: { MusicText.normalize($0.name + "|" + ($0.artist ?? "")) }, limit: resolveLimit)
        return await resolve(top) { n in
            let hits = (try? await p.searchAlbums([n.name, n.artist ?? ""].joined(separator: " "), page: nil).items) ?? []
            return hits.first { Self.same($0.title, n.name) }
        }
    }

    /// Looks each name up, `concurrency` at a time, keeping the order of the names and dropping the ones the source does not have.
    private func resolve<T: Sendable>(_ names: [MusicLastFMTags.Named], _ find: @escaping @Sendable (MusicLastFMTags.Named) async -> T?) async -> [T] {
        var out: [(Int, T)] = []
        var i = 0
        while i < names.count {
            let base = i
            let batch = Array(names[base..<min(base + concurrency, names.count)].enumerated())
            let got = await withTaskGroup(of: (Int, T?).self) { g -> [(Int, T)] in
                for (k, n) in batch { g.addTask { (base + k, await find(n)) } }
                var r: [(Int, T)] = []
                for await (idx, v) in g { if let v { r.append((idx, v)) } }
                return r
            }
            out += got
            i += concurrency
            if Task.isCancelled { break }
        }
        return out.sorted { $0.0 < $1.0 }.map(\.1)
    }

    // MARK: new releases (dated)

    /// A language's dated new releases for a page that is not the language's own (Recently Added): the same sources, the same merging, nothing when no source answers.
    func freshReleases(for l: MusicLanguage) async -> [MusicAlbum] {
        (try? await ytmWithTimeout(timeout) { try await self.freshAlbums(MusicLanguageQueries.plan(for: l), l) }) ?? []
    }

    /// One list of dated releases from every source that dates them, each found on the music source so it plays and has a picture, newest first.
    private func freshAlbums(_ plan: MusicLanguageQueries.Plan, _ l: MusicLanguage) async throws -> [MusicAlbum] {
        let p = try requireProvider()
        let jioFeed = jioSaavn ?? { try await self.fresh.jioSaavn($0) }
        let lbFeed = listenBrainz ?? { try await self.fresh.listenBrainz() }
        let year = Calendar.current.component(.year, from: now())
        let slice = min(8, timeout * 0.6)
        async let fromJio: [MusicAlbum] = bounded(slice) {
            guard l.jioSaavnCode != nil, let dated = try? await jioFeed(l) else { return [] }
            return await self.resolve(Array(dated.prefix(self.resolveLimit)).enumerated().map { MusicLastFMTags.Named(name: $1.title, artist: $1.artists.first?.name, rank: $0) }) { n in
                guard let hit = await self.findAlbum(p, title: n.name, artist: n.artist) else { return nil }
                var out = hit
                if let d = dated.first(where: { Self.same($0.title, n.name) })?.releaseDate { out.releaseDate = d }          // the day JioSaavn gives, not the year the search gave
                return out
            }
        }
        async let fromSearch: [MusicAlbum] = bounded(slice) {
            let all = (try? await self.each(plan.newSongs + plan.albums) { try await p.searchAlbums($0, page: nil).items }) ?? []
            return MusicLanguageFilter.albums(all, language: l).filter { a in MusicReleaseDate.parse(a.releaseDate).map { MusicReleaseDate.calendar.component(.year, from: $0.start) >= year - 1 } ?? false }
        }
        async let fromListenBrainz: [MusicAlbum] = bounded(slice) {
            // ListenBrainz does not know a release's language, so only the languages written in a script of their own can be told from the rest.
            guard l.script != .latin, let releases = try? await lbFeed() else { return [] }
            let mine = releases.filter { MusicLanguageFilter.fits($0.title + " " + $0.artist, language: l) && MusicLanguageDetector.language(of: $0.title + " " + $0.artist) != .latin }
            return await self.resolve(Array(mine.prefix(self.resolveLimit)).enumerated().map { MusicLastFMTags.Named(name: $1.title, artist: $1.artist, rank: $0) }) { n in
                guard var hit = await self.findAlbum(p, title: n.name, artist: n.artist) else { return nil }
                if let d = mine.first(where: { Self.same($0.title, n.name) })?.date { hit.releaseDate = d }
                return hit
            }
        }
        let merged = MusicFreshPool.merge([await fromJio, await fromListenBrainz, await fromSearch])
        if merged.isEmpty { throw MusicError.network("no dated releases found") }
        return Array(merged.prefix(60))
    }

    /// One dated source, given its own time: a slow one gives nothing rather than costing the others their answers.
    private func bounded(_ seconds: TimeInterval, _ work: @escaping @Sendable () async -> [MusicAlbum]) async -> [MusicAlbum] {
        (try? await ytmWithTimeout(seconds) { await work() }) ?? []
    }

    private func findAlbum(_ p: any MusicMetadataProvider, title: String, artist: String?) async -> MusicAlbum? {
        let clean = JioSaavnProvider.clean(title)
        let hits = (try? await p.searchAlbums([clean, artist ?? ""].joined(separator: " "), page: nil).items) ?? []
        return hits.first { Self.same($0.title, clean) } ?? hits.first { MusicText.normalize($0.title).contains(MusicText.normalize(MusicCandidateRules.cleanTitle(clean))) && !MusicText.normalize(clean).isEmpty }
    }

    // MARK: TMDB

    private func filmsAndPeople(_ l: MusicLanguage, _ deliver: @escaping @Sendable (MusicLanguageHubPart) async -> Void) async {
        guard let tmdb else { await deliver(.missing("films", "TMDB is not available")); return }
        do {
            let films = try await ytmWithTimeout(timeout) { try await MusicLanguageFilms.films(tmdb, language: l) }
            await deliver(.films(films))
            let people = await MusicLanguageFilms.people(tmdb, films: films)
            if people.isEmpty { await deliver(.missing("people", "no credits")) } else { await deliver(.people(people)) }
        } catch is CancellationError { return
        } catch { await deliver(.missing("films", (error as? MusicError)?.localizedDescription ?? "\(error)")) }
    }

    // MARK: pure helpers

    static func same(_ a: String, _ b: String) -> Bool {
        let x = MusicText.normalize(a), y = MusicText.normalize(b)
        return !x.isEmpty && x == y
    }

    static func unique<T, K: Hashable>(_ items: [T], key: (T) -> K, limit: Int) -> [T] {
        var seen = Set<K>()
        return Array(items.filter { seen.insert(key($0)).inserted }.prefix(limit))
    }
}
