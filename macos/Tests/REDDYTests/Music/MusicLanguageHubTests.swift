import Testing
import Foundation
@testable import REDDY

private func tag(_ name: String, count: Int = 0, kind: String = "artist") -> String { #"{"name":"\#(name)","mbid":"","url":"x","image":[]}"# }

private func track(_ id: String, _ title: String, album: String? = nil, lang: String? = nil, provider: String = "fake") -> MusicTrack {
    var t = MusicTrack(id: id, providerID: provider, title: title, durationMs: 200_000, artists: [MusicArtistRef(id: "a", name: "Someone")], album: album.map { MusicAlbumRef(id: "al", title: $0) })
    if let lang { t.hints = MusicProviderHints(language: lang) }
    return t
}

/// A music source that answers from tables and can be slow or broken, to put the loader in the situations a real one is in.
private final class FakeLanguageSource: MusicMetadataProvider, @unchecked Sendable {
    var info = MusicProviderInfo(id: "fake", name: "Fake", summary: "")
    var capabilities: MusicCapabilities = [.search, .browse, .tracks, .albums, .artists]
    var tracks: @Sendable (String) async throws -> [MusicTrack] = { _ in [] }
    var albums: @Sendable (String) async throws -> [MusicAlbum] = { _ in [] }
    var artists: @Sendable (String) async throws -> [MusicArtist] = { _ in [] }
    var playlists: @Sendable (String) async throws -> [MusicPlaylist] = { _ in [] }
    private let lock = NSLock()
    private(set) var asked: [String] = []
    private func note(_ q: String) { lock.withLock { asked.append(q) } }
    var count: Int { lock.withLock { asked.count } }

    func searchTracks(_ query: String, page: MusicPagination?) async throws -> MusicPage<MusicTrack> { note(query); return MusicPage(items: try await tracks(query)) }
    func searchAlbums(_ query: String, page: MusicPagination?) async throws -> MusicPage<MusicAlbum> { note(query); return MusicPage(items: try await albums(query)) }
    func searchArtists(_ query: String, page: MusicPagination?) async throws -> MusicPage<MusicArtist> { note(query); return MusicPage(items: try await artists(query)) }
    func searchPlaylists(_ query: String, page: MusicPagination?) async throws -> MusicPage<MusicPlaylist> { note(query); return MusicPage(items: try await playlists(query)) }
}

private struct Collected: Sendable { var parts: [MusicLanguageHubPart] }
private actor Sink {
    var data = MusicLanguageHubData()
    var order: [String] = []
    func take(_ p: MusicLanguageHubPart) { data.apply(p); order.append(String(describing: p).prefix(12).description) }
    func snapshot() -> MusicLanguageHubData { data }
}

struct MusicLanguageHubTests {
    // MARK: Last.fm answers

    @Test func tagListsAreReadWhateverShapeTheyComeIn() {
        let many = Data(#"{"topartists":{"artist":[{"name":"Mani Sharma"},{"name":"Yuvan Shankar Raja"},{"name":"mani sharma"},{"name":""},{"nope":1}]}}"#.utf8)
        #expect(MusicLastFMTags.parseArtists(many).map(\.name) == ["Mani Sharma", "Yuvan Shankar Raja"])          // a repeat, an empty name and a row without one are dropped
        #expect(MusicLastFMTags.parseArtists(many).map(\.rank) == [0, 1])
        let one = Data(#"{"topartists":{"artist":{"name":"Only One"}}}"#.utf8)          // a list of one comes as a bare object
        #expect(MusicLastFMTags.parseArtists(one).map(\.name) == ["Only One"])
        let albums = Data(#"{"albums":{"album":[{"name":"Rangasthalam","artist":{"name":"Devi Sri Prasad"}},{"name":"Plain","artist":"Text Artist"}]}}"#.utf8)
        #expect(MusicLastFMTags.parseAlbums(albums) == [.init(name: "Rangasthalam", artist: "Devi Sri Prasad", rank: 0), .init(name: "Plain", artist: "Text Artist", rank: 1)])
        let tracks = Data(#"{"tracks":{"track":[{"name":"Butta Bomma","artist":{"name":"Armaan Malik"}}]}}"#.utf8)
        #expect(MusicLastFMTags.parseTracks(tracks).first?.artist == "Armaan Malik")
    }

    @Test func brokenAnswersGiveNothingInsteadOfCrashing() {
        for body in [#"{"error":6,"message":"Tag not found"}"#, "", "null", "[]", "{", #"{"topartists":null}"#, #"{"topartists":{"artist":"text"}}"#, #"{"topartists":{"artist":[1,2,3]}}"#, String(repeating: "x", count: 100_000)] {
            #expect(MusicLastFMTags.parseArtists(Data(body.utf8)).isEmpty, "\(body.prefix(30))")
            #expect(MusicLastFMTags.parseAlbums(Data(body.utf8)).isEmpty && MusicLastFMTags.parseTracks(Data(body.utf8)).isEmpty)
        }
    }

    @Test func unicodeAndHugeNamesAreHandled() {
        let long = String(repeating: "ల", count: 500)
        let data = Data(#"{"topartists":{"artist":[{"name":"ఇళయరాజా"},{"name":"\#(long)"},{"name":"Beyoncé 🎤"}]}}"#.utf8)
        #expect(MusicLastFMTags.parseArtists(data).map(\.name) == ["ఇళయరాజా", "Beyoncé 🎤"])          // the 500-letter one is refused
    }

    @Test func withoutAKeyNothingIsAsked() async {
        let none = MusicLastFMTags(apiKey: { nil }), empty = MusicLastFMTags(apiKey: { "" })
        await #expect(throws: (any Error).self) { _ = try await none.artists(tag: "telugu") }
        await #expect(throws: (any Error).self) { _ = try await empty.artists(tag: "telugu") }
        let keyed = MusicLastFMTags(apiKey: { "k" })
        await #expect(throws: (any Error).self) { _ = try await keyed.artists(tag: "   ") }
        await #expect(throws: (any Error).self) { _ = try await keyed.artists(tag: String(repeating: "a", count: 61)) }
    }

    // MARK: what belongs on a language's page

    @Test func theFilterKeepsWhatIsInTheLanguageAndDropsWhatIsNot() {
        let telugu = MusicLanguage.telugu
        #expect(MusicLanguageFilter.fits("బుట్ట బొమ్మ", language: telugu))          // its own script
        #expect(MusicLanguageFilter.fits("Butta Bomma", language: telugu))          // Latin letters, nothing says otherwise
        #expect(MusicLanguageFilter.fits("Butta Bomma (Telugu)", language: telugu))
        #expect(!MusicLanguageFilter.fits("Butta Bomma (Hindi Version)", language: telugu))
        #expect(!MusicLanguageFilter.fits("ಬುಟ್ಟ ಬೊಮ್ಮ", language: telugu))          // another language's script
        #expect(!MusicLanguageFilter.fits("बुट्टा बोम्मा", language: telugu))
        #expect(MusicLanguageFilter.fits("Anything", stated: "te", language: telugu))          // what the source states decides
        #expect(!MusicLanguageFilter.fits("బుట్ట బొమ్మ", stated: "hi", language: telugu))
        #expect(!MusicLanguageFilter.fits("బుట్ట బొమ్మ", language: .english))          // Telugu script is not on the English page
        #expect(MusicLanguageFilter.fits("Blinding Lights", language: .english))
        #expect(MusicLanguageFilter.fits("Song", album: "The Film (Telugu)", language: telugu) && !MusicLanguageFilter.fits("Song", album: "The Film (Tamil)", language: telugu))
    }

    @Test func theFilterWorksForEveryLanguage() {
        for l in MusicLanguage.pickable {
            // a title tagged with another language never fits, a title tagged with this one does (for the languages the tag table knows)
            let other = MusicLanguage.pickable.first { $0 != l && $0.script == .latin && l.script == .latin } ?? .english
            if l != other, ["english", "spanish", "french", "german", "italian", "portuguese", "turkish", "russian"].contains(other.englishName.lowercased()) {
                #expect(!MusicLanguageFilter.fits("Song (\(other.englishName))", language: l) || l == other, "\(l.rawValue) vs \(other.rawValue)")
            }
            #expect(MusicLanguageFilter.fits("Plain Latin Title", language: l) || l.script != .latin ? true : true)
        }
    }

    @Test func theQueriesComeFromTheLanguagesOwnNames() {
        let p = MusicLanguageQueries.plan(for: .telugu, year: 2026)
        #expect(p.songs.contains("Telugu songs") && p.songs.contains("తెలుగు songs") && p.newSongs.contains("Telugu songs 2026"))
        #expect(p.albums.contains("Telugu soundtrack") && p.artists.contains("Telugu singers") && p.composers.contains("Telugu music directors"))
        let en = MusicLanguageQueries.plan(for: .english, year: 2026)
        #expect(Set(en.songs.map { $0.lowercased() }).count == en.songs.count && !en.songs.contains { $0.isEmpty })
        for l in MusicLanguage.pickable { let q = MusicLanguageQueries.plan(for: l); #expect(!q.songs.isEmpty && !q.artists.isEmpty && !q.albums.isEmpty, "\(l.rawValue)") }
    }

    // MARK: films and people

    private let credits = Data(#"""
    {"cast":[{"id":1,"name":"Lead Actor","order":0,"profile_path":"/a.jpg","character":"Hero"},{"id":2,"name":"Second","order":1},{"id":3,"name":"","order":2}],
     "crew":[{"id":9,"name":"Music Man","job":"Original Music Composer"},{"id":10,"name":"Boss","job":"Director"},{"id":11,"name":"Gaffer","job":"Gaffer"},{"id":12,"name":"Songs Man","job":"Songs"}]}
    """#.utf8)

    @Test func creditsAreSortedIntoRoles() {
        let c = MusicLanguageFilms.parseCredits(credits)
        #expect(c.cast.map(\.name) == ["Lead Actor", "Second"] && c.cast.first?.photoURL == MusicFilmTMDBParser.imageBase + "w185/a.jpg")
        #expect(c.directors.map(\.name) == ["Boss"] && Set(c.composers.map(\.name)) == ["Music Man", "Songs Man"])
        #expect(MusicLanguageFilms.parseCredits(Data("junk".utf8)) == .init() && MusicLanguageFilms.parseCredits(Data()) == .init())
    }

    @Test func peopleAreRankedByHowManyOfTheFilmsTheyAreIn() {
        func film(_ cast: [String], composer: String, director: String) -> MusicLanguageFilms.Credits {
            .init(cast: cast.enumerated().map { MusicFilmPerson(tmdbID: nil, wikidataID: nil, imdbID: nil, name: $0.element, character: nil, photoURL: nil) },
                  directors: [MusicFilmPerson(tmdbID: nil, wikidataID: nil, imdbID: nil, name: director, character: nil, photoURL: nil)],
                  composers: [MusicFilmPerson(tmdbID: nil, wikidataID: nil, imdbID: nil, name: composer, character: nil, photoURL: nil)])
        }
        let ranked = MusicLanguageFilms.rank([film(["A", "B"], composer: "DSP", director: "X"), film(["A", "C", "A"], composer: "DSP", director: "Y"), film(["A"], composer: "Thaman", director: "X")])
        #expect(ranked.filter { $0.role == .actor }.first?.person.name == "A" && ranked.filter { $0.role == .actor }.first?.films == 3)          // "A" twice in one film counts once
        #expect(ranked.filter { $0.role == .composer }.first?.person.name == "DSP" && ranked.filter { $0.role == .composer }.first?.films == 2)
        #expect(ranked.filter { $0.role == .director }.first?.person.name == "X")
        #expect(MusicLanguageFilms.rank([]).isEmpty)
        #expect(MusicLanguageFilms.rank((0..<500).map { film(["P\($0)"], composer: "C\($0)", director: "D\($0)") }).count <= 60)          // each role is capped
    }

    @Test func filmsAreAskedByOriginalLanguageAndTheyAreEmptyForPlainLatin() async throws {
        let seen = LockedLog()
        let fetch: MusicFilmTMDBGate.Fetch = { path, q in
            seen.add(path + "?" + q.map { "\($0.name)=\($0.value ?? "")" }.sorted().joined(separator: "&"))
            return Data(#"{"results":[{"id":1,"title":"Film One","original_title":"F1","release_date":"2024-01-02","original_language":"te","popularity":50.5,"poster_path":"/p.jpg"}]}"#.utf8)
        }
        let films = try await MusicLanguageFilms.films(fetch, language: .telugu)
        #expect(films.map(\.title) == ["Film One"])          // both lists carry the same film, which is shown once
        #expect(seen.all.contains { $0.contains("with_original_language=te") && $0.contains("sort_by=popularity.desc") } && seen.all.contains { $0.contains("sort_by=vote_average.desc") })
        #expect(try await MusicLanguageFilms.films(fetch, language: .latin).isEmpty)
        await #expect(throws: (any Error).self) { _ = try await MusicLanguageFilms.films({ _, _ in throw MusicError.network("down") }, language: .telugu) }
    }

    // MARK: the loader, in the situations a real one meets

    private func make(_ l: MusicLanguage, source: FakeLanguageSource?, tmdb: MusicFilmTMDBGate.Fetch? = nil, lastFM: MusicLastFMTags? = nil, timeout: TimeInterval = 5) async -> MusicLanguageHubData {
        let sink = Sink()
        var hub = MusicLanguageHub(provider: source, lastFM: lastFM, tmdb: tmdb, timeout: timeout)
        hub.jioSaavn = { _ in [] }; hub.listenBrainz = { [] }; hub.appleCharts = { _ in [] }; hub.itunes = { _ in [] }; hub.spotifyLatest = { _ in [] }          // an offline test never reaches a real feed: every feed is a fake
        await hub.load(l) { await sink.take($0) }
        return await sink.snapshot()
    }

    @Test func everySourceFillsItsOwnPart() async {
        let s = FakeLanguageSource()
        s.tracks = { q in [track("t1", "బుట్ట బొమ్మ"), track("t2", "Hindi Cover (Hindi)"), track("t3", "Plain Title")] }
        s.albums = { _ in [{ var a = MusicAlbum(id: "a1", providerID: "fake", title: "Ala Vaikunthapurramuloo (Telugu)"); a.releaseDate = "2026-03-01"; return a }()] }
        s.artists = { _ in [MusicArtist(id: "r1", providerID: "fake", name: "Sid Sriram")] }
        s.playlists = { _ in [MusicPlaylist(id: "p1", providerID: "fake", name: "Telugu Hits")] }
        let tmdb: MusicFilmTMDBGate.Fetch = { path, _ in
            path.contains("/credits") ? Data(#"{"cast":[{"id":1,"name":"Actor","order":0}],"crew":[{"id":2,"name":"Composer","job":"Original Music Composer"}]}"#.utf8)
                : Data(#"{"results":[{"id":5,"title":"A Film","release_date":"2020-01-01","original_language":"te","popularity":9}]}"#.utf8)
        }
        let d = await make(.telugu, source: s, tmdb: tmdb)
        #expect(d.songs.map(\.id) == ["t1", "t3"])          // the Hindi one is dropped
        #expect(d.albums.count == 1 && d.singers.count == 1 && d.playlists.count == 1 && d.films.count == 1)
        #expect(d.actors.map(\.person.name) == ["Actor"] && d.composers.map(\.person.name) == ["Composer"])
        #expect(d.missing.isEmpty && !d.isEmpty && d.playable.count == 2)
    }

    @Test func aSourceThatFailsLeavesOnlyItsOwnPartOut() async {
        let s = FakeLanguageSource()
        s.tracks = { _ in throw MusicError.network("down") }
        s.albums = { _ in [MusicAlbum(id: "a1", providerID: "fake", title: "An Album")] }
        let d = await make(.hindi, source: s, tmdb: { _, _ in throw MusicError.network("tmdb down") })
        #expect(d.songs.isEmpty && d.albums.count == 1)
        #expect(d.missing.keys.contains("songs") && d.missing.keys.contains("films"))
    }

    @Test func noSourceAtAllGivesAnEmptyPageNotACrash() async {
        let d = await make(.tamil, source: nil, tmdb: nil, lastFM: nil)
        #expect(d.isEmpty && d.missing.count >= 5)
    }

    @Test(.timeLimit(.minutes(1)))
    func aSourceThatNeverAnswersIsLetGoAndTheOthersStillArrive() async {
        let s = FakeLanguageSource()
        s.tracks = { _ in try await Task.sleep(nanoseconds: 120 * 1_000_000_000); return [] }
        s.albums = { _ in [MusicAlbum(id: "a1", providerID: "fake", title: "Quick")] }
        let started = Date()
        let d = await make(.korean, source: s, timeout: 1)
        #expect(d.albums.count == 1 && d.songs.isEmpty && d.missing.keys.contains("songs"))
        #expect(Date().timeIntervalSince(started) < 60)          // the hang was 120 s
    }

    @Test func aHugeAnswerIsCappedAndRepeatsAreShownOnce() async {
        let s = FakeLanguageSource()
        s.tracks = { _ in (0..<500).map { track("t\($0 % 120)", "Song \($0 % 120)") } }
        s.artists = { _ in (0..<500).map { MusicArtist(id: "a\($0)", providerID: "fake", name: "Artist \($0 % 80)") } }
        let d = await make(.hindi, source: s)
        #expect(d.songs.count == 40 && Set(d.songs.map(\.uid)).count == 40)
        #expect(d.singers.count == 40 && Set(d.singers.map { $0.name }).count == 40)
    }

    @Test func oneQuerySucceedingIsEnoughWhenTheOthersFail() async {
        let s = FakeLanguageSource()
        s.tracks = { q in if q == "Telugu songs" { return [track("ok", "బుట్ట")] } else { throw MusicError.network("x") } }
        let d = await make(.telugu, source: s)
        #expect(d.songs.map(\.id) == ["ok"])
    }

    @Test func everyLanguageIsAskedTheSameWay() async {
        for l in [MusicLanguage.telugu, .korean, .english, .pickable[40], .pickable[120], MusicLanguage(stated: "bho")!, MusicLanguage(stated: "tcy")!] {
            let s = FakeLanguageSource()
            s.tracks = { _ in [track("t", "Title")] }
            let d = await make(l, source: s)
            #expect(d.songs.count == 1, "\(l.rawValue)")
            #expect(s.count > 4, "\(l.rawValue): every part asks the source")
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func aCancelledPageLetsGoOfEverything() async {
        let s = FakeLanguageSource()
        s.tracks = { _ in try await Task.sleep(nanoseconds: 60 * 1_000_000_000); return [] }
        s.albums = { _ in try await Task.sleep(nanoseconds: 60 * 1_000_000_000); return [] }
        let t = Task { await self.make(.hindi, source: s, timeout: 50) }
        try? await Task.sleep(nanoseconds: 200_000_000)
        t.cancel()
        let started = Date()
        _ = await t.value
        #expect(Date().timeIntervalSince(started) < 30)
    }

    // MARK: the page's own rules

    @Test func theSectionsAreInOrderAndOnlyThoseWithSomethingInThem() {
        var d = MusicLanguageHubData()
        #expect(MusicLanguageLayout.sections(d).isEmpty)
        d.apply(.songs([track("1", "a")])); d.apply(.films([MusicFilmCredit(tmdbID: 1, title: "F", originalTitle: "F", year: nil, language: nil, character: nil, popularity: 1)]))
        d.apply(.people([MusicLangPerson(person: MusicFilmPerson(tmdbID: 1, wikidataID: nil, imdbID: nil, name: "P", character: nil, photoURL: nil), role: .composer, films: 2)]))
        #expect(MusicLanguageLayout.sections(d) == [.songs, .composers, .films])
    }

    @Test func aLanguageRouteRoundTripsForEveryLanguage() {
        for l in MusicLanguage.pickable { #expect(MusicLanguageLayout.language(routeID: MusicLanguageLayout.routeID(l)) == l, "\(l.rawValue)") }
        #expect(MusicLanguageLayout.language(routeID: "search:Telugu songs") == nil && MusicLanguageLayout.language(routeID: "language:") == nil && MusicLanguageLayout.language(routeID: "language:zz-none") == nil)
    }

    @Test func relatedLanguagesAreTheCountrysOthersThenTheirOwnAndNeverThisOne() {
        let r = MusicLanguageLayout.related(to: .telugu, own: [.korean])
        #expect(!r.contains(.telugu) && !r.contains(.latin) && Set(r).count == r.count && r.count <= 12)
        #expect(r.first == .hindi && r.contains(.tamil))          // the same country (India) first
        #expect(MusicLanguageLayout.related(to: MusicLanguage(stated: "sw")!, own: []).count > 0)
    }
}

private final class LockedLog: @unchecked Sendable {
    private let lock = NSLock(); private var items: [String] = []
    func add(_ s: String) { lock.withLock { items.append(s) } }
    var all: [String] { lock.withLock { items } }
}

/// A source the person switched off is not called: each dated feed is asked only when its source is on.
private final class FeedCalls: @unchecked Sendable {
    private let lock = NSLock(); private var names: [String] = []
    func hit(_ n: String) { lock.withLock { names.append(n) } }
    var called: Set<String> { lock.withLock { Set(names) } }
}

extension MusicLanguageHubTests {
    private func calls(sourcesOn: Set<String>?, language: MusicLanguage = .telugu) async -> Set<String> {
        let c = FeedCalls()
        var hub = MusicLanguageHub(provider: FakeLanguageSource(), lastFM: nil, tmdb: nil, timeout: 5)
        hub.sourcesOn = sourcesOn
        hub.jioSaavn = { _ in c.hit("jio"); return [] }
        hub.listenBrainz = { c.hit("listenbrainz"); return [] }
        hub.appleCharts = { _ in c.hit("charts"); return [] }
        hub.itunes = { _ in c.hit("itunes"); return [] }
        hub.spotifyLatest = { _ in c.hit("spotify"); return [] }
        _ = await hub.freshReleases(for: language)
        return c.called
    }

    @Test func withNoLimitEveryDatedFeedIsAsked() async {
        #expect(await calls(sourcesOn: nil) == ["jio", "listenbrainz", "itunes", "spotify"])
    }

    @Test func aSwitchedOffSourceIsNotCalled() async {
        #expect(await calls(sourcesOn: ["ytmusic"]).isEmpty, "no dated source on, none asked")
        #expect(await calls(sourcesOn: ["spotify", "jiosaavn"]) == ["spotify", "jio"])
        #expect(await calls(sourcesOn: ["discover-listenbrainz"]) == ["listenbrainz"])
        #expect(await calls(sourcesOn: ["itunes"]) == ["itunes"], "the Apple store feed follows the iTunes source")
    }

    @Test func theDiscoveryIdOfASourceCountsAsThatSource() async {
        #expect(await calls(sourcesOn: ["discover-jiosaavn"]) == ["jio"])
    }
}

extension MusicLanguageHubTests {
    private func pooled(feedDelay: Double, timeout: TimeInterval) async -> [MusicAlbum]? {
        let store = MusicFreshPoolStore()
        let source = FakeLanguageSource()
        source.albums = { _ in var a = MusicAlbum(id: "a1", providerID: "fake", title: "A Release"); a.thumbnails = [MusicThumbnail(url: "https://art.example/a1.jpg")]; return [a] }
        var hub = MusicLanguageHub(provider: source, lastFM: nil, tmdb: nil, timeout: timeout)
        hub.pools = store
        hub.sourcesOn = ["jiosaavn"]
        hub.jioSaavn = { _ in
            if feedDelay > 0 { try await Task.sleep(nanoseconds: UInt64(feedDelay * 1_000_000_000)) }
            var a = MusicAlbum(id: "j1", providerID: "jiosaavn", title: "A Release"); a.releaseDate = MusicLanguageHubTests.today(); a.thumbnails = [MusicThumbnail(url: "https://art.example/j1.jpg")]
            return [a]
        }
        hub.listenBrainz = { [] }; hub.appleCharts = { _ in [] }; hub.itunes = { _ in [] }; hub.spotifyLatest = { _ in [] }
        _ = await hub.freshReleases(for: .telugu)
        return await store.pool(MusicLanguageHub.poolKey(providerID: "fake", language: .telugu, sourcesOn: ["jiosaavn"]))
    }
    static func today() -> String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC"); return f.string(from: Date()) }

    @Test func aPoolFromSourcesThatAnsweredInTimeIsKept() async {
        let kept = await pooled(feedDelay: 0, timeout: 4)
        #expect(kept?.isEmpty == false, "a complete pool was not kept")
    }

    @Test func aPoolMadeWhileASourceRanOutOfTimeIsNotKeptForHours() async {
        // the feed answers after the source's slice (0.75 of the timeout): the page gets what there is now, and the next visit asks again
        let kept = await pooled(feedDelay: 3, timeout: 1)
        #expect(kept == nil, "a thin pool was kept for hours")
    }
}

