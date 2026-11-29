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
    var appleCharts: (@Sendable (String) async throws -> [MusicFreshReleases.Release])?
    var itunes: (@Sendable (MusicLanguage) async throws -> [MusicFreshReleases.Release])?
    var spotifyLatest: (@Sendable (MusicLanguage) async throws -> [MusicFreshReleases.Release])?
    /// Where a language's finished release pool is kept and looked for first. Nil for a test's hub; the app's own hubs use `MusicFreshPoolStore.shared`.
    var pools: MusicFreshPoolStore?

    /// A hub as the app's pages use it: with the shared store of release pools.
    static func forApp(provider: (any MusicMetadataProvider)?, lastFM: MusicLastFMTags? = nil, tmdb: MusicFilmTMDBGate.Fetch? = nil, timeout: TimeInterval = 14, sourcesOn: Set<String>? = nil) -> MusicLanguageHub {
        var h = MusicLanguageHub(provider: provider, lastFM: lastFM, tmdb: tmdb, timeout: timeout)
        h.sourcesOn = sourcesOn
        h.pools = .shared
        return h
    }
    var now: @Sendable () -> Date = { Date() }
    /// The ids of the sources the person has switched on, or nil for no limit (tests). A dated feed whose source is off is not asked: switching a source off means the app does not call it.
    var sourcesOn: Set<String>?
    static let jioIDs = ["jiosaavn", "discover-jiosaavn"], listenBrainzIDs = ["listenbrainz", "discover-listenbrainz"], appleIDs = ["itunes", "discover-itunes-charts"], spotifyIDs = ["spotify"]
    /// The key a language's kept release pool is stored under: the music source, the language and the sources that were on (a pool made with other sources on is another pool). "Try again" forgets this key.
    static func poolKey(providerID: String, language l: MusicLanguage, sourcesOn: Set<String>?) -> String {
        // Only the sources that feed a dated feed count: another source (a lyrics source, say) being switched changes nothing about what the pool holds.
        let consulted = Set(jioIDs + listenBrainzIDs + appleIDs + spotifyIDs)
        return providerID + "|" + l.rawValue + "|" + (sourcesOn.map { $0.intersection(consulted).sorted().joined(separator: ",") } ?? "all")
    }
    /// Whether any of a feed's source ids is on (nil means no limit).
    static func isOn(_ ids: [String], in on: Set<String>?) -> Bool { on.map { s in ids.contains { s.contains($0) } } ?? true }
    func allows(_ ids: [String]) -> Bool { sourcesOn.map { on in ids.contains { on.contains($0) } } ?? true }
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
        func round() async -> [(Int, [T])] {
            await withTaskGroup(of: (Int, [T]?).self) { g -> [(Int, [T])] in
                for (i, q) in queries.enumerated() { g.addTask { (i, try? await SearchLimiter.shared.run { try await ask(q) }) } }
                var out: [(Int, [T])] = []
                for await (i, r) in g { if let r { out.append((i, r)) } }
                return out.sorted { $0.0 < $1.0 }
            }
        }
        var results = await round()
        if results.isEmpty, !queries.isEmpty, !Task.isCancelled {          // a source that throttles a burst answers a moment later: one more try before giving up
            do { try await Task.sleep(nanoseconds: 1_200_000_000) } catch { throw CancellationError() }
            results = await round()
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
            let hits = (try? await SearchLimiter.shared.run { try await p.searchAlbums([n.name, n.artist ?? ""].joined(separator: " "), page: nil).items }) ?? []
            return hits.first { Self.same($0.title, n.name) }
        }
    }

    /// Looks each name up, `concurrency` at a time, keeping the order of the names and dropping the ones the source does not have.
    private func resolve<T: Sendable>(_ names: [MusicLastFMTags.Named], into sink: PartialSink<T>? = nil, _ find: @escaping @Sendable (MusicLastFMTags.Named) async -> T?) async -> [T] {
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
            sink?.set(out.sorted { $0.0 < $1.0 }.map(\.1))          // what is found so far, for a caller that has to stop waiting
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
        let poolKey = Self.poolKey(providerID: p.info.id, language: l, sourcesOn: sourcesOn)
        if let pools, let kept = await pools.pool(poolKey) { return kept }
        let jioFeed = jioSaavn ?? { try await self.fresh.jioSaavn($0) }
        let lbFeed = listenBrainz ?? { try await self.fresh.listenBrainz() }
        let chartFeed = appleCharts ?? { try await self.fresh.appleCharts(country: $0) }
        let storeFeed = itunes ?? { try await self.fresh.itunes(language: $0) }
        let spotifyLatestFeed = spotifyLatest ?? { try await self.fresh.spotifyLatest(language: $0) }
        let year = Calendar.current.component(.year, from: now())
        let late = LateSources()
        let slice = min(10, timeout * 0.75)          // the dated sources run together, so the page waits for one slice, not the sum
        async let fromJio: [MusicAlbum] = bounded(slice, late) { sink in
            guard self.allows(Self.jioIDs) else { return [] }
            guard l.jioSaavnCode != nil, let dated = try? await jioFeed(l) else { return [] }
            return await self.resolve(Array(dated.prefix(self.resolveLimit)).enumerated().map { MusicLastFMTags.Named(name: $1.title, artist: $1.artists.first?.name, rank: $0) }, into: sink) { n in
                guard let hit = await self.findAlbum(p, title: n.name, artist: n.artist) else { return nil }
                var out = hit
                if let d = dated.first(where: { Self.same($0.title, n.name) })?.releaseDate { out.releaseDate = d }          // the day JioSaavn gives, not the year the search gave
                return out
            }
        }
        async let fromSearch: [MusicAlbum] = bounded(slice, late) { _ in
            let all = (try? await self.each(plan.newSongs + plan.albums) { try await p.searchAlbums($0, page: nil).items }) ?? []
            // For a language with a script of its own, a search result must show the language (its tag, its script in the title or the artist's name): an unrelated album that the search happened to return is not "new in Telugu".
            let fitting = l.script == .latin ? MusicLanguageFilter.albums(all, language: l) : MusicLanguageFilter.albumsWithEvidence(all, language: l)
            return fitting.filter { a in MusicReleaseDate.parse(a.releaseDate).map { MusicReleaseDate.calendar.component(.year, from: $0.start) >= year - 1 } ?? false }
        }
        async let fromListenBrainz: [MusicAlbum] = bounded(slice, late) { sink in
            guard self.allows(Self.listenBrainzIDs) else { return [] }
            // ListenBrainz does not know a release's language, so only the languages written in a script of their own can be told from the rest.
            guard l.script != .latin, let releases = try? await lbFeed() else { return [] }
            let mine = releases.filter { MusicLanguageFilter.fits($0.title + " " + $0.artist, language: l) && MusicLanguageDetector.language(of: $0.title + " " + $0.artist) != .latin }
            return await self.resolve(Array(mine.prefix(self.resolveLimit)).enumerated().map { MusicLastFMTags.Named(name: $1.title, artist: $1.artist, rank: $0) }, into: sink) { n in
                guard var hit = await self.findAlbum(p, title: n.name, artist: n.artist) else { return nil }
                if let d = mine.first(where: { Self.same($0.title, n.name) })?.date, MusicReleaseDate.isAsExact(d, as: hit.releaseDate) { hit.releaseDate = d }
                return hit
            }
        }
        // The languages written in Latin letters have no feed that knows a release's language: the albums that came out lately and are charting in the countries whose own language this is (France for French) stand in.
        async let fromCharts: [MusicAlbum] = bounded(slice, late) { sink in
            guard self.allows(Self.appleIDs) else { return [] }
            guard l.script == .latin, l.jioSaavnCode == nil else { return [] }
            // The countries' charts are fetched together; their rows are read in the order of the countries.
            let countries = MusicFreshReleases.chartCountries(for: l)
            let got = await withTaskGroup(of: (Int, [MusicFreshReleases.Release]).self) { g -> [(Int, [MusicFreshReleases.Release])] in
                for (i, c) in countries.enumerated() { g.addTask { (i, (try? await chartFeed(c)) ?? []) } }
                var all: [(Int, [MusicFreshReleases.Release])] = []
                for await r in g { all.append(r) }
                return all.sorted { $0.0 < $1.0 }
            }
            // The rows of the countries are mixed, one from each in turn, so the first countries of the list do not take every place.
            var rows: [MusicFreshReleases.Release] = []
            var depth = 0
            while rows.count < 400, got.contains(where: { depth < $0.1.count }) { for (_, list) in got where depth < list.count { rows.append(list[depth]) }; depth += 1 }
            let since = MusicReleaseDate.calendar.startOfDay(for: Date().addingTimeInterval(-90 * 86_400))
            var seen = Set<String>()
            let mine = rows.filter { r in MusicReleaseDate.parse(r.date).map { $0.start >= since } ?? false && seen.insert(MusicText.normalize(r.title) + "|" + MusicText.normalize(r.artist)).inserted }
            return await self.resolve(Array(mine.prefix(16)).enumerated().map { MusicLastFMTags.Named(name: $1.title, artist: $1.artist, rank: $0) }, into: sink) { n in
                guard var hit = await self.findAlbum(p, title: n.name, artist: n.artist) else { return nil }
                if let d = mine.first(where: { Self.same($0.title, n.name) })?.date, MusicReleaseDate.isAsExact(d, as: hit.releaseDate) { hit.releaseDate = d }
                return hit
            }
        }
        // Apple's store: recent albums of the language's own genre, dated to the day. Not for the languages written in Latin letters (no genre names them).
        async let fromStore: [MusicAlbum] = bounded(slice, late) { sink in
            guard self.allows(Self.appleIDs) else { return [] }
            guard l.script != .latin, let rows = try? await storeFeed(l) else { return [] }
            let since = MusicReleaseDate.calendar.startOfDay(for: Date().addingTimeInterval(-90 * 86_400))
            var seen = Set<String>()
            let mine = rows.filter { r in MusicReleaseDate.parse(r.date).map { $0.start >= since } ?? false && seen.insert(MusicText.normalize(r.title) + "|" + MusicText.normalize(r.artist)).inserted }
            return await self.resolve(Array(mine.prefix(20)).enumerated().map { MusicLastFMTags.Named(name: $1.title, artist: $1.artist, rank: $0) }, into: sink) { n in
                guard var hit = await self.findAlbum(p, title: n.name, artist: n.artist) else { return nil }
                if let d = mine.first(where: { Self.same($0.title, n.name) })?.date, MusicReleaseDate.isAsExact(d, as: hit.releaseDate) { hit.releaseDate = d }
                return hit
            }
        }
        // Spotify's own "Latest <language>" playlists (public pages, no key): the newest songs, each dated to the day by its own page, put together as the albums (the film) they belong to and found on the music source.
        async let fromSpotifyLatest: [MusicAlbum] = bounded(slice, late) { sink in
            guard self.allows(Self.spotifyIDs) else { return [] }
            guard let rows = try? await spotifyLatestFeed(l) else { return [] }
            let since = MusicReleaseDate.calendar.startOfDay(for: Date().addingTimeInterval(-90 * 86_400))
            let mine = rows.filter { r in MusicReleaseDate.parse(r.date).map { $0.start >= since } ?? false }
            return await self.resolve(Array(mine.prefix(self.resolveLimit)).enumerated().map { MusicLastFMTags.Named(name: $1.title, artist: $1.artist, rank: $0) }, into: sink) { n in
                guard var hit = await self.findAlbum(p, title: n.name, artist: n.artist) else { return nil }
                if let d = mine.first(where: { Self.same($0.title, n.name) })?.date, MusicReleaseDate.isAsExact(d, as: hit.releaseDate) { hit.releaseDate = d }
                return hit
            }
        }
        // An album listed ahead of its release is not new yet: a date after tomorrow keeps it out of the pool altogether.
        let latest = now().addingTimeInterval(86_400)
        let merged = MusicFreshPool.merge([await fromJio, await fromStore, await fromSpotifyLatest, await fromListenBrainz, await fromCharts, await fromSearch]).filter { a in MusicReleaseDate.parse(a.releaseDate).map { $0.start <= latest } ?? true }
        if merged.isEmpty { throw MusicError.network("no dated releases found") }
        let out = Array(merged.prefix(60))
        // A pool made while a source ran out of time is thin: it is shown now but not kept for hours, so the next visit asks again.
        if let pools, !late.any { await pools.set(out, key: poolKey) }
        return out
    }

    /// One dated source, given its own time: a slow one gives nothing rather than costing the others their answers.
    private func bounded(_ seconds: TimeInterval, _ late: LateSources, _ work: @escaping @Sendable (PartialSink<MusicAlbum>) async -> [MusicAlbum]) async -> [MusicAlbum] {
        let sink = PartialSink<MusicAlbum>()
        // A source that runs out of time still gives what it had found by then, not nothing; the pool then knows it is incomplete.
        if let done = try? await ytmWithTimeout(seconds, { await work(sink) }) { return done }
        late.mark()
        return sink.items
    }

    /// The album on the music source for a title a feed gave. A feed that does not know the artist writes a filler for it, which is never searched for; a title is tried whole, then without its "(From ...)" or "- Telugu" tail.
    private func findAlbum(_ p: any MusicMetadataProvider, title: String, artist: String?) async -> MusicAlbum? {
        let clean = JioSaavnProvider.clean(title)
        let known = artist.flatMap { MusicText.normalize($0).isEmpty || MusicText.normalize($0) == MusicText.normalize(MusicTrackCleaner.unknownArtist) ? nil : $0 }
        let core = Self.coreTitle(clean)
        var queries = [[clean, known ?? ""].joined(separator: " ").trimmingCharacters(in: .whitespaces)]
        if known != nil { queries.append(clean) }
        if !core.isEmpty, core != clean { queries.append(core) }
        for q in queries {
            let hits = (try? await SearchLimiter.shared.run { try await p.searchAlbums(q, page: nil).items }) ?? []
            if let hit = hits.first(where: { Self.same($0.title, clean) }) ?? hits.first(where: { Self.same(Self.coreTitle($0.title), core) && !core.isEmpty }) { return hit }
        }
        return nil
    }

    func findAlbumForTest(title: String, artist: String?) async -> MusicAlbum? {
        guard let p = provider else { return nil }
        return await findAlbum(p, title: title, artist: artist)
    }

    /// A title without the parts a store adds: "(From "X")", "(Original Motion Picture Soundtrack)", "- Telugu".
    static func coreTitle(_ t: String) -> String {
        var s = t
        if let r = s.range(of: " (") { s = String(s[..<r.lowerBound]) }
        if let r = s.range(of: " - ") { s = String(s[..<r.lowerBound]) }
        return s.trimmingCharacters(in: .whitespaces)
    }

    // MARK: TMDB

    private func filmsAndPeople(_ l: MusicLanguage, _ deliver: @escaping @Sendable (MusicLanguageHubPart) async -> Void) async {
        guard let tmdb else { await deliver(.missing("films", "the film service is not available")); return }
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


/// What a source has found so far, kept where the caller can read it when it stops waiting.
/// Whether any dated source ran out of its time while a pool was being made.
final class LateSources: @unchecked Sendable {
    private let lock = NSLock(); private var flag = false
    func mark() { lock.lock(); flag = true; lock.unlock() }
    var any: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}

final class PartialSink<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [T] = []
    func set(_ items: [T]) { lock.lock(); list = items; lock.unlock() }
    func append(_ item: T) { lock.lock(); list.append(item); lock.unlock() }
    func append(contentsOf items: [T]) { lock.lock(); list.append(contentsOf: items); lock.unlock() }
    var items: [T] { lock.lock(); defer { lock.unlock() }; return list }
}


/// How many searches the music source is asked at the same moment, for every language page, refresh and Listen Now together. A page asks for dozens of lists; asked all at once the source
/// slows or refuses some, and the page then waits longer than if they had gone a few at a time. Waiting here is cancellable and costs no thread.
actor SearchLimiter {
    static let shared = SearchLimiter(limit: 10)
    private let limit: Int
    private var running = 0
    private var waiting: [(id: Int, resume: CheckedContinuation<Bool, Never>)] = []
    private var next = 0

    init(limit: Int) { self.limit = max(1, limit) }

    var inFlight: Int { running }

    func run<T: Sendable>(_ work: @Sendable () async throws -> T) async throws -> T {
        try await acquire()
        defer { release() }
        return try await work()
    }

    private func acquire() async throws {
        if running < limit && waiting.isEmpty { running += 1; return }
        let id = next; next += 1
        let granted = await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                if Task.isCancelled { c.resume(returning: false) } else { waiting.append((id, c)) }
            }
        } onCancel: { Task { await self.cancel(id) } }
        if !granted { throw CancellationError() }
    }

    private func cancel(_ id: Int) {
        guard let i = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: i).resume.resume(returning: false)
    }

    private func release() {
        if !waiting.isEmpty { waiting.removeFirst().resume.resume(returning: true) }          // the place passes straight to the next in line
        else { running -= 1 }
    }
}
