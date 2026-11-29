import Testing
import Foundation
@testable import REDDY

/// REAL services, no stand-ins: Last.fm's tags, TMDB's films and YouTube Music's own search, put through the language page's loader. Off unless STREAMSETU_LIVE_LANG=1, because they need the network, a Last.fm key
/// (STREAMSETU_LIVE_LASTFM_KEY) and a TMDB read token (STREAMSETU_LIVE_TMDB_TOKEN), and take a few minutes. They are in three tiers: the languages with the most data, the sparse and mixed ones, and the worst
/// situations (almost no data, a bad key, hostile timeouts, many pages at once, a cancelled page).
private enum Live {
    static let on = ProcessInfo.processInfo.environment["STREAMSETU_LIVE_LANG"] != nil
    static var lastFMKey: String? { ProcessInfo.processInfo.environment["STREAMSETU_LIVE_LASTFM_KEY"] }
    static var tmdbToken: String? { ProcessInfo.processInfo.environment["STREAMSETU_LIVE_TMDB_TOKEN"] }

    static func lastFM(key: String? = lastFMKey) -> MusicLastFMTags { MusicLastFMTags(apiKey: { key }) }

    static func tmdb(token: String? = tmdbToken) -> MusicFilmTMDBGate.Fetch? {
        guard let token, !token.isEmpty else { return nil }
        return { path, query in
            var c = URLComponents(string: "https://api.themoviedb.org" + path)!
            c.queryItems = query
            var r = URLRequest(url: c.url!); r.timeoutInterval = 20; r.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData          // a cached answer to the same address would hide a wrong key
            r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            let (d, resp) = try await URLSession.shared.data(for: r)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw MusicError.network("TMDB \((resp as? HTTPURLResponse)?.statusCode ?? 0)") }
            return d
        }
    }

    static func hub(lastFM: MusicLastFMTags? = lastFM(), tmdb: MusicFilmTMDBGate.Fetch? = tmdb(), timeout: TimeInterval = 25) -> MusicLanguageHub {
        MusicLanguageHub(provider: YouTubeMusicFullProvider(), lastFM: lastFM, tmdb: tmdb, timeout: timeout)
    }

    static func run(_ hub: MusicLanguageHub, _ l: MusicLanguage) async -> (data: MusicLanguageHubData, seconds: TimeInterval) {
        let sink = Collector(); let t = Date()
        await hub.load(l) { await sink.take($0) }
        return (await sink.snapshot(), Date().timeIntervalSince(t))
    }

    /// What every page must satisfy whatever it holds: nothing twice, nothing off-language that the filter can see, no empty names.
    static func invariants(_ d: MusicLanguageHubData, _ l: MusicLanguage) {
        #expect(Set(d.songs.map(\.uid)).count == d.songs.count, "\(l.rawValue): a song twice")
        #expect(Set(d.albums.map(\.uid)).count == d.albums.count, "\(l.rawValue): an album twice")
        #expect(Set(d.singers.map { MusicText.normalize($0.name) }).count == d.singers.count, "\(l.rawValue): an artist twice")
        #expect(Set(d.films.map(\.id)).count == d.films.count, "\(l.rawValue): a film twice")
        #expect(Set(d.people.map(\.id)).count == d.people.count, "\(l.rawValue): a person twice")
        #expect(d.songs.allSatisfy { MusicLanguageFilter.fits($0.title, album: $0.album?.title, stated: $0.hints?.language, language: l) }, "\(l.rawValue): an off-language song got through")
        #expect(d.songs.allSatisfy { !$0.title.isEmpty } && d.singers.allSatisfy { !$0.name.isEmpty } && d.people.allSatisfy { !$0.person.name.isEmpty })
        #expect(d.songs.count <= 40 && d.albums.count <= 40 && d.singers.count <= 40)
    }
}

private actor Collector {
    var data = MusicLanguageHubData()
    func take(_ p: MusicLanguageHubPart) { data.apply(p) }
    func snapshot() -> MusicLanguageHubData { data }
}

@Suite("Language pages, live", .serialized, .enabled(if: Live.on))
struct MusicLanguageLiveTests {

    // MARK: tier 1: the languages with the most data

    @Test(arguments: ["telugu", "hindi", "tamil", "korean", "spanish"])
    func theRichLanguagesFillTheWholePage(_ raw: String) async throws {
        let l = try #require(MusicLanguage(rawValue: raw))
        try #require(Live.lastFMKey != nil && Live.tmdbToken != nil, "set STREAMSETU_LIVE_LASTFM_KEY and STREAMSETU_LIVE_TMDB_TOKEN")
        let (d, seconds) = await Live.run(Live.hub(), l)
        print("LIVE \(raw): songs \(d.songs.count) new \(d.newSongs.count) albums \(d.albums.count) singers \(d.singers.count) films \(d.films.count) actors \(d.actors.count) composers \(d.composers.count) directors \(d.directors.count) playlists \(d.playlists.count) missing \(d.missing) in \(Int(seconds)) s")
        #expect(d.songs.count >= 10, "songs")
        #expect(d.albums.count >= 5, "albums")
        #expect(d.singers.count >= 8, "singers")
        #expect(d.films.count >= 8, "films")
        #expect(d.actors.count >= 3 && d.composers.count >= 1, "people")
        #expect(seconds < 60, "the page filled in \(Int(seconds)) s")
        Live.invariants(d, l)
    }

    /// Not a pass or fail: prints what the page actually holds, so a person can look at it and judge the quality, not only the counts.
    @Test(arguments: ["telugu", "kannada"])
    func showWhatAPageHolds(_ raw: String) async throws {
        let l = try #require(MusicLanguage(rawValue: raw))
        let (d, _) = await Live.run(Live.hub(), l)
        func line(_ title: String, _ items: [String]) { print("SAMPLE \(raw) \(title): " + items.prefix(8).joined(separator: " | ")) }
        line("songs", d.songs.map { "\($0.title) - \($0.artists.first?.name ?? "?")" })
        line("new songs", d.newSongs.map(\.title))
        line("albums", d.albums.map { "\($0.title) - \($0.artists.first?.name ?? "?")" })
        line("singers", d.singers.map(\.name))
        line("films", d.films.map { "\($0.title) (\($0.year ?? 0))" })
        line("actors", d.actors.map { "\($0.person.name) x\($0.films)" })
        line("composers", d.composers.map { "\($0.person.name) x\($0.films)" })
        line("playlists", d.playlists.map(\.name))
    }

    /// Prints which dates the music source gives for new releases, to know what a time frame can really be built on.
    @Test func showWhichDatesNewReleasesCarry() async throws {
        let p = YouTubeMusicFullProvider()
        for q in ["new telugu songs", "telugu songs 2026", "latest telugu songs", "telugu single"] {
            let albums = try await p.searchAlbums(q, page: nil).items
            let songs = try await p.searchTracks(q, page: nil).items
            print("DATES \(q): albums \(albums.count) with date \(albums.filter { $0.releaseDate != nil }.count) -> " + albums.prefix(6).map { "\($0.title.prefix(18)) [\($0.releaseDate ?? "-")]" }.joined(separator: " | "))
            print("DATES \(q): songs \(songs.count) with year hint \(songs.filter { $0.hints?.year != nil }.count), with album date? \(songs.filter { $0.album != nil }.count)")
        }
    }

    @Test func lastFMTagsGiveRealArtistsAndAlbums() async throws {
        try #require(Live.lastFMKey != nil)
        for tag in ["telugu", "hindi", "k-pop", "bollywood"] {
            let a = try await Live.lastFM().artists(tag: tag, limit: 40), b = try await Live.lastFM().albums(tag: tag, limit: 40)
            #expect(a.count >= 20 && !a.contains { $0.name.isEmpty }, "\(tag): artists \(a.count)")
            #expect(b.count >= 5 && b.allSatisfy { $0.artist?.isEmpty == false }, "\(tag): albums \(b.count)")
        }
    }

    @Test func tmdbGivesRealFilmsAndWhoMadeThem() async throws {
        let fetch = try #require(Live.tmdb())
        for l in [MusicLanguage.telugu, .tamil, .hindi, .korean] {
            let films = try await MusicLanguageFilms.films(fetch, language: l)
            let people = await MusicLanguageFilms.people(fetch, films: films)
            print("LIVE tmdb \(l.rawValue): \(films.count) films, actors \(people.filter { $0.role == .actor }.count), composers \(people.filter { $0.role == .composer }.map(\.person.name).prefix(3))")
            #expect(films.count >= 10 && films.allSatisfy { $0.language == nil || $0.language == l.code }, "\(l.rawValue) films")
            #expect(people.contains { $0.role == .composer } && people.filter { $0.role == .actor }.count >= 5, "\(l.rawValue) people")
        }
    }

    // MARK: tier 2: sparse, mixed and unusual languages

    @Test(arguments: ["gujarati", "marathi", "kannada", "malayalam", "bengali", "punjabi", "ur", "th", "tr", "sw", "uk", "id"])
    func theSparseAndMixedLanguagesStillGiveAUsefulPage(_ raw: String) async throws {
        let l = try #require(MusicLanguage(rawValue: raw))
        try #require(Live.lastFMKey != nil && Live.tmdbToken != nil)
        let (d, seconds) = await Live.run(Live.hub(), l)
        let filled = [d.songs.isEmpty, d.albums.isEmpty, d.singers.isEmpty, d.films.isEmpty, d.people.isEmpty, d.playlists.isEmpty].filter { !$0 }.count
        print("LIVE \(raw): \(filled)/6 parts, songs \(d.songs.count) albums \(d.albums.count) singers \(d.singers.count) films \(d.films.count) missing \(d.missing.keys.sorted()) in \(Int(seconds)) s")
        #expect(filled >= 3, "\(raw): only \(filled) of 6 parts had anything")
        #expect(d.songs.count + d.albums.count + d.singers.count > 0)
        #expect(seconds < 60)
        Live.invariants(d, l)
    }

    @Test func aLatinScriptLanguageIsNotFlooded() async throws {
        let (d, _) = await Live.run(Live.hub(), try #require(MusicLanguage(rawValue: "tr")))
        // Turkish songs are in Latin letters: nothing in Telugu, Hindi, Arabic or any other script may be on its page.
        #expect(d.songs.allSatisfy { MusicLanguageDetector.language(of: $0.title) .map { $0 == .latin } ?? true })
        Live.invariants(d, .init(rawValue: "tr")!)
    }

    // MARK: tier 3: the worst situations

    @Test(arguments: ["haw", "mni", "sat", "hmn", "tcy", "kmr", "yi", "cy", "eo", "la"])
    func almostNoDataIsAPageNotACrash(_ raw: String) async throws {
        let l = try #require(MusicLanguage(rawValue: raw))
        let (d, seconds) = await Live.run(Live.hub(), l)
        print("LIVE worst \(raw): empty=\(d.isEmpty) missing \(d.missing.keys.sorted()) in \(Int(seconds)) s")
        #expect(seconds < 70, "\(raw) took \(Int(seconds)) s")
        Live.invariants(d, l)
        // Whatever could not load is said, so the page can tell the person; nothing fails silently.
        if d.isEmpty { #expect(!d.missing.isEmpty, "\(raw): empty and nothing says why") }
    }

    @Test func aBadLastFMKeyOnlyCostsTheLastFMNames() async throws {
        let (d, _) = await Live.run(Live.hub(lastFM: Live.lastFM(key: "not-a-real-key")), .telugu)
        #expect(d.songs.count >= 5, "the music source alone still gives songs")
        Live.invariants(d, .telugu)
    }

    @Test func aBadTMDBTokenOnlyCostsTheFilmsAndPeople() async throws {
        let (d, _) = await Live.run(Live.hub(tmdb: Live.tmdb(token: "bad-token")), .hindi)
        print("LIVE badtmdb films \(d.films.count) people \(d.people.count) missing \(d.missing)")
        #expect(d.films.isEmpty && d.people.isEmpty && d.missing.keys.contains("films"))
        #expect(d.songs.count >= 5 && d.albums.count + d.singers.count > 0)
    }

    @Test func noKeysAtAllStillGivesWhatTheMusicSourceHas() async throws {
        let (d, _) = await Live.run(Live.hub(lastFM: nil, tmdb: nil), .tamil)
        #expect(d.songs.count >= 5 && d.films.isEmpty && d.people.isEmpty)
    }

    @Test func aNonsenseTagIsEmptyNotAnError() async throws {
        try #require(Live.lastFMKey != nil)
        let a = try await Live.lastFM().artists(tag: "zzzzqqqq-no-such-tag-9k2", limit: 40)
        #expect(a.isEmpty)
        for odd in ["తెలుగు", "k-pop & j-pop", "100%", "a/b", "  spaced  ", "ünïcödé", "🎵"] { _ = try? await Live.lastFM().artists(tag: odd, limit: 5) }          // none may crash
    }

    @Test(.timeLimit(.minutes(2)))
    func aHostileTimeoutGivesWhatArrivedInTimeAndNothingHangs() async throws {
        let (d, seconds) = await Live.run(Live.hub(timeout: 0.05), .hindi)
        #expect(seconds < 30, "took \(Int(seconds)) s with a 50 ms limit")
        #expect(d.missing.count >= 3, "the sources that were too slow say so")
        Live.invariants(d, .hindi)
    }

    @Test(.timeLimit(.minutes(4)))
    func manyPagesAtOnceAllFinish() async throws {
        let languages = ["telugu", "hindi", "tamil", "kannada", "malayalam", "bengali", "korean", "japanese", "spanish", "arabic", "turkish", "swahili"].compactMap { MusicLanguage(rawValue: $0) }
        let started = Date()
        let results = await withTaskGroup(of: (String, MusicLanguageHubData).self) { g -> [(String, MusicLanguageHubData)] in
            for l in languages { g.addTask { (l.rawValue, await Live.run(Live.hub(), l).data) } }
            var out: [(String, MusicLanguageHubData)] = []; for await r in g { out.append(r) }; return out
        }
        print("LIVE 12 pages at once in \(Int(Date().timeIntervalSince(started))) s; empty: \(results.filter { $0.1.isEmpty }.map(\.0))")
        #expect(results.count == 12)
        #expect(results.filter { $0.1.isEmpty }.count <= 3, "most pages still fill when twelve load together")
        for (raw, d) in results { Live.invariants(d, MusicLanguage(rawValue: raw)!) }
    }

    @Test(.timeLimit(.minutes(2)))
    func aPageLeftHalfWayStopsAtOnce() async throws {
        let t = Task { await Live.run(Live.hub(), .telugu) }
        try await Task.sleep(nanoseconds: 400_000_000)
        t.cancel()
        let started = Date()
        _ = await t.value
        #expect(Date().timeIntervalSince(started) < 30)
    }
}
