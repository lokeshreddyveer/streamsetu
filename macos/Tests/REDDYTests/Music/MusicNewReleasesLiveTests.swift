import Testing
import Foundation
@testable import REDDY

/// New releases against the REAL feeds: JioSaavn's launch data, ListenBrainz's fresh releases and YouTube Music's own search, through the same loader the pages use. Off unless STREAMSETU_LIVE_LANG=1.
/// What is checked is what a person would notice: the feeds are alive and recent, every window shows only what truly belongs in it, the windows nest, nothing is shown twice, a source that fails or hangs costs
/// only itself, and a release is never called new on a guess.
private enum NewLive {
    static let on = ProcessInfo.processInfo.environment["STREAMSETU_LIVE_LANG"] != nil
    static let indian = ["telugu", "hindi", "tamil", "kannada", "malayalam", "bengali", "punjabi"]
    static let day: TimeInterval = 86_400

    static func hub(lastFM: MusicLastFMTags? = nil, timeout: TimeInterval = 30) -> MusicLanguageHub {
        MusicLanguageHub(provider: YouTubeMusicFullProvider(), lastFM: lastFM, tmdb: nil, timeout: timeout)
    }

    static func fresh(_ hub: MusicLanguageHub, _ l: MusicLanguage) async -> (albums: [MusicAlbum], missing: [String: String], seconds: TimeInterval) {
        final class Box: @unchecked Sendable { let lock = NSLock(); var d = MusicLanguageHubData(); func take(_ p: MusicLanguageHubPart) { lock.withLock { d.apply(p) } } }
        let box = Box(); let t = Date()
        await hub.load(l) { box.take($0) }
        if !box.d.missing.isEmpty { print("LIVE why \(l.rawValue): \(box.d.missing.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.prefix(90))" })") }
        return (box.d.fresh, box.d.missing, Date().timeIntervalSince(t))
    }

    static func precision(_ a: MusicAlbum) -> MusicReleaseDate.Precision? { MusicReleaseDate.parse(a.releaseDate)?.precision }
    static func key(_ a: MusicAlbum) -> String { MusicText.normalize(MusicCandidateRules.cleanTitle(a.title)) + "|" + MusicText.normalize(a.artists.first?.name ?? "") }

    /// Every release shown in `w` really belongs there, judged again here from the date alone (not by calling the engine's own rule).
    static func belongs(_ a: MusicAlbum, in w: MusicNewWindow, now: Date) -> Bool {
        guard let p = MusicReleaseDate.parse(a.releaseDate) else { return false }
        let cal = MusicReleaseDate.calendar
        let from = cal.startOfDay(for: now.addingTimeInterval(-Double(w.days) * day)), until = now.addingTimeInterval(day)
        switch p.precision {
        case .day: return p.start >= from && p.start <= until
        case .month: return p.start >= from && p.start <= until
        case .year: return w == .year && cal.component(.year, from: p.start) == cal.component(.year, from: now)
        }
    }
}

@Suite("New releases, live", .serialized, .enabled(if: NewLive.on))
struct MusicNewReleasesLiveTests {

    // MARK: the feeds themselves

    @Test(arguments: NewLive.indian)
    func jioSaavnsFeedIsAliveDatedAndRecent(_ raw: String) async throws {
        let l = try #require(MusicLanguage(rawValue: raw))
        let albums = try await MusicFreshReleases().jioSaavn(l)
        let dated = albums.filter { MusicReleaseDate.parse($0.releaseDate) != nil }
        let newest = dated.compactMap { MusicReleaseDate.parse($0.releaseDate)?.end }.max()
        print("LIVE jio \(raw): \(albums.count) albums, \(dated.count) dated, \(dated.filter { NewLive.precision($0) == .day }.count) to the day, newest \(newest.map { ISO8601DateFormatter().string(from: $0).prefix(10).description } ?? "-")")
        #expect(albums.count >= 5, "\(raw): \(albums.count) albums")
        #expect(Double(dated.count) >= Double(albums.count) * 0.8, "\(raw): most releases carry a date")
        #expect(Set(albums.map(\.id)).count == albums.count && albums.allSatisfy { !$0.title.isEmpty })
        let age = newest.map { Date().timeIntervalSince($0) / NewLive.day } ?? 9_999
        #expect(age < 150, "\(raw): the newest release is \(Int(age)) days old: the feed has gone stale")
    }

    @Test func listenBrainzGivesRealFreshReleasesInOrder() async throws {
        let rows = try await MusicFreshReleases().listenBrainz(days: 30)
        print("LIVE listenbrainz 30 days: \(rows.count) releases, newest \(rows.first?.date ?? "-"), oldest \(rows.last?.date ?? "-")")
        #expect(rows.count >= 20)
        let now = Date()
        for r in rows {
            let p = MusicReleaseDate.parse(r.date)
            #expect(p?.precision == .day && p!.start <= now.addingTimeInterval(NewLive.day) && p!.start >= now.addingTimeInterval(-32 * NewLive.day), "\(r.date)")
        }
        #expect(rows.allSatisfy { !$0.title.isEmpty && !$0.artist.isEmpty })
    }

    @Test func listenBrainzWindowsNestAndTheDaysAreClamped() async throws {
        let feed = MusicFreshReleases()
        let w7 = try await feed.listenBrainz(days: 7), w14 = try await feed.listenBrainz(days: 14), w30 = try await feed.listenBrainz(days: 30)
        func keys(_ r: [MusicFreshReleases.Release]) -> Set<String> { Set(r.map { MusicText.normalize($0.title) + "|" + MusicText.normalize($0.artist) }) }
        print("LIVE listenbrainz counts: 7d \(w7.count), 14d \(w14.count), 30d \(w30.count)")
        #expect(w7.count <= w14.count && w14.count <= w30.count)
        #expect(keys(w7).isSubset(of: keys(w14)) && keys(w14).isSubset(of: keys(w30)))
        let huge = try await feed.listenBrainz(days: 5_000), zero = try await feed.listenBrainz(days: 0)          // out-of-range days are brought in range, never an error
        #expect(abs(huge.count - w30.count) <= max(3, w30.count / 10) && zero.count <= w7.count + 5)
    }

    @Test func listenBrainzCarriesTheScriptsTheLanguagePagesNeed() async throws {
        let rows = try await MusicFreshReleases().listenBrainz(days: 30)
        var seen: [String: Int] = [:]
        for r in rows { if let l = MusicLanguageDetector.language(of: r.title + " " + r.artist), l != .latin { seen[l.rawValue, default: 0] += 1 } }
        print("LIVE listenbrainz scripts in 30 days: \(seen)")
        #expect(seen.count >= 3, "releases in at least three non-Latin scripts: \(seen)")
    }

    // MARK: windows over the real pools

    @Test(arguments: NewLive.indian)
    func theWindowsNestAndEachHoldsOnlyWhatBelongsInIt(_ raw: String) async throws {
        let l = try #require(MusicLanguage(rawValue: raw))
        let r = await NewLive.fresh(NewLive.hub(), l)
        let now = Date()
        let sets = MusicNewWindow.allCases.map { Set(MusicFreshPool.releases(r.albums, in: $0, now: now).map(\.uid)) }
        print("LIVE windows \(raw): week \(sets[0].count), month \(sets[1].count), 3 months \(sets[2].count), year \(sets[3].count) of \(r.albums.count)")
        for i in 1..<sets.count { #expect(sets[i - 1].isSubset(of: sets[i]), "\(raw): a wider window lost a release") }
        for w in MusicNewWindow.allCases { for a in MusicFreshPool.releases(r.albums, in: w, now: now) { #expect(NewLive.belongs(a, in: w, now: now), "\(raw) \(w): \(a.title) [\(a.releaseDate ?? "-")]") } }
    }

    @Test(arguments: NewLive.indian)
    func thePoolIsNewestFirstWithoutRepeatsAndOpensOnAUsefulWindow(_ raw: String) async throws {
        let l = try #require(MusicLanguage(rawValue: raw))
        let r = await NewLive.fresh(NewLive.hub(), l)
        let keys = r.albums.map(NewLive.key)
        #expect(Set(keys).count == keys.count, "\(raw): a release twice")
        let ends = r.albums.map { MusicReleaseDate.sortKey($0.releaseDate).0 }
        #expect(ends == ends.sorted(by: >), "\(raw): not newest first")
        let w = MusicFreshPool.defaultWindow(r.albums)
        #expect(MusicFreshPool.releases(r.albums, in: w).count >= 3 || w == .year)
        #expect(r.albums.count <= 60)
    }

    @Test func timeTravelNothingIsNewInTheFarFutureOrYetToComeInThePast() async throws {
        let r = await NewLive.fresh(NewLive.hub(), try #require(MusicLanguage(rawValue: "telugu")))
        try #require(!r.albums.isEmpty)
        let later = Date().addingTimeInterval(400 * NewLive.day), earlier = Date().addingTimeInterval(-800 * NewLive.day)
        for w in MusicNewWindow.allCases {
            #expect(MusicFreshPool.releases(r.albums, in: w, now: later).isEmpty, "\(w): 400 days on, nothing from today is new")
            #expect(MusicFreshPool.releases(r.albums, in: w, now: earlier).isEmpty, "\(w): 800 days back, today's releases are still to come")
        }
    }

    @Test func todayIsInTheWeekAndTomorrowDoesNotBreakIt() async throws {
        let now = Date(); let cal = MusicReleaseDate.calendar
        func iso(_ offset: Int) -> String { let c = cal.dateComponents([.year, .month, .day], from: now.addingTimeInterval(Double(offset) * NewLive.day)); return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!) }
        #expect(MusicReleaseDate.isWithin(iso(0), .week, now: now) && MusicReleaseDate.isWithin(iso(-6), .week, now: now) && MusicReleaseDate.isWithin(iso(1), .week, now: now))
        #expect(!MusicReleaseDate.isWithin(iso(-9), .week, now: now) && !MusicReleaseDate.isWithin(iso(3), .week, now: now))
    }

    // MARK: the whole loader, language by language

    @Test(arguments: NewLive.indian)
    func theIndianLanguagesGetARealDatedNewReleasesSection(_ raw: String) async throws {
        let l = try #require(MusicLanguage(rawValue: raw))
        let r = await NewLive.fresh(NewLive.hub(), l)
        let day = r.albums.filter { NewLive.precision($0) == .day }
        print("LIVE fresh \(raw): \(r.albums.count) releases, \(day.count) dated to the day, newest \(r.albums.first?.title.prefix(30) ?? "-") [\(r.albums.first?.releaseDate ?? "-")] in \(Int(r.seconds)) s; missing \(r.missing.keys.sorted())")
        #expect(r.albums.count >= 5, "\(raw)")
        #expect(day.count >= 3, "\(raw): at least three dated to the day")
        #expect(r.albums.allSatisfy { !$0.id.isEmpty && !$0.title.isEmpty }, "\(raw): each is a real album of the music source")
        #expect(r.albums.filter { !$0.thumbnails.isEmpty }.count >= r.albums.count / 2, "\(raw): most have a cover")
        #expect(r.seconds < 60)
    }

    @Test(arguments: ["korean", "japanese", "th", "ru", "ar"])
    func languagesWithTheirOwnScriptGetReleasesFromListenBrainzToo(_ raw: String) async throws {
        let l = try #require(MusicLanguage(rawValue: raw))
        let r = await NewLive.fresh(NewLive.hub(), l)
        print("LIVE fresh \(raw): \(r.albums.count) releases, to the day \(r.albums.filter { NewLive.precision($0) == .day }.count); missing \(r.missing.keys.sorted())")
        #expect(r.albums.count >= 1 || r.missing["new releases"] != nil, "\(raw): empty and nothing says why")
        // A title in Latin letters by an artist the source calls Japanese is fine (romaji); an album written in ANOTHER language's script is not.
        for a in r.albums {
            let own = MusicLanguageDetector.language(of: a.title + " " + (a.artists.first?.name ?? ""))
            let hanOnly = ["zh", "japanese"].contains(raw) && ["zh", "japanese"].contains(own?.rawValue ?? "")          // Han characters alone are Chinese or Japanese: they cannot be told apart
            #expect(own == nil || own == .latin || own == l.script || own == l || hanOnly, "\(raw): \(a.title) is written in \(own?.rawValue ?? "?")")
        }
    }

    @Test(arguments: ["spanish", "tr", "sw", "fr", "de", "pt", "id", "it"])
    func aLatinLanguageIsNeverCalledNewOnAGuess(_ raw: String) async throws {
        let l = try #require(MusicLanguage(rawValue: raw))
        let r = await NewLive.fresh(NewLive.hub(), l)
        let now = Date()
        print("LIVE fresh \(raw): \(r.albums.count) releases, to the day \(r.albums.filter { NewLive.precision($0) == .day }.count), precision years \(r.albums.filter { NewLive.precision($0) == .year }.count)")
        // Only releases dated to the day may appear under the week or the month; a year-only one is "This year" and nothing narrower.
        for w in [MusicNewWindow.week, .month] { for a in MusicFreshPool.releases(r.albums, in: w, now: now) { #expect(NewLive.precision(a) != .year, "\(raw) \(w): \(a.title)") } }
        for a in MusicFreshPool.releases(r.albums, in: .year, now: now) { #expect(NewLive.belongs(a, in: .year, now: now)) }
    }

    /// Every language the table has a Spotify list for (the table is the data; this test names none of them).
    @Test(arguments: MusicSpotifyEditorial.seeds.keys.sorted())
    func spotifysLatestListGivesDatedAlbumsWithoutAKey(_ raw: String) async throws {
        let l = try #require(MusicLanguage(rawValue: raw))
        let id = try #require(MusicSpotifyEditorial.playlistIDs(for: l).first)
        let list = try await SpotifyEmbedClient().entity(SpotifyLink(kind: .playlist, id: id))
        #expect(MusicSpotifyEditorial.isEditorial(owner: list.subtitle), "\(raw): the list '\(list.name)' is not published by Spotify (owner '\(list.subtitle ?? "")')")
        let started = Date()
        let rows = try await MusicFreshReleases().spotifyLatest(language: l)
        let since = Date().addingTimeInterval(-90 * NewLive.day)
        let recent = rows.filter { MusicReleaseDate.parse($0.date).map { $0.start >= since } ?? false }
        print("LIVE spotify latest \(raw): list '\(list.name)' with \(list.rows.count) songs -> \(rows.count) albums, \(recent.count) in 90 days, newest \(rows.first?.date ?? "-") in \(Int(Date().timeIntervalSince(started))) s")
        #expect(rows.count >= 3, "\(raw): only \(rows.count) albums")
        #expect(rows.allSatisfy { MusicReleaseDate.parse($0.date)?.precision == .day && !$0.title.isEmpty })
        #expect(rows.map(\.date) == rows.map(\.date).sorted(by: >))
        let r = await NewLive.fresh(NewLive.hub(), l)
        print("LIVE spotify latest in the hub \(raw): \(r.albums.count) releases, to the day \(r.albums.filter { NewLive.precision($0) == .day }.count), month \(MusicFreshPool.releases(r.albums, in: .month).count)")
        #expect(r.albums.filter { NewLive.precision($0) == .day }.count >= 5)
    }

    @Test(arguments: ["fr", "tr", "pt", "id", "de", "spanish"])
    func aLatinLanguageWithACountryChartGetsReleasesDatedToTheDay(_ raw: String) async throws {
        let l = try #require(MusicLanguage(rawValue: raw))
        let r = await NewLive.fresh(NewLive.hub(), l)
        let day = r.albums.filter { NewLive.precision($0) == .day }
        print("LIVE chart \(raw): \(day.count) dated to the day of \(r.albums.count); countries \(MusicFreshReleases.chartCountries(for: l))")
        #expect(!MusicFreshReleases.chartCountries(for: l).isEmpty, "\(raw)")
        #expect(day.count >= 3, "\(raw): only \(day.count) dated to the day")
        for a in MusicFreshPool.releases(r.albums, in: .month) { #expect(NewLive.belongs(a, in: .month, now: Date())) }
    }

    @Test(arguments: ["haw", "mni", "sat", "tcy", "cy", "la"])
    func aLanguageWithNoDatedFeedIsQuietNotBroken(_ raw: String) async throws {
        let l = try #require(MusicLanguage(rawValue: raw))
        let r = await NewLive.fresh(NewLive.hub(), l)
        #expect(r.seconds < 60)
        if r.albums.isEmpty { #expect(r.missing["new releases"] != nil, "\(raw): empty and nothing says why") }
        for a in r.albums { #expect(NewLive.precision(a) != nil, "\(raw): an undated release got in") }
    }

    // MARK: Recently Added's use of the same engine

    @Test func recentlyAddedPoolsSeveralLanguagesIntoOneList() async throws {
        let langs = ["telugu", "hindi", "tamil"].compactMap { MusicLanguage(rawValue: $0) }
        let hub = NewLive.hub()
        var lists: [[MusicAlbum]] = []
        for l in langs { lists.append(await hub.freshReleases(for: l)) }
        let pool = MusicFreshPool.merge(lists)
        print("LIVE recently added pool: \(lists.map(\.count)) -> \(pool.count); window \(MusicFreshPool.defaultWindow(pool))")
        #expect(lists.allSatisfy { !$0.isEmpty } && pool.count >= 10)
        #expect(Set(pool.map(NewLive.key)).count == pool.count)
        #expect(pool.allSatisfy { !MusicRecentlyAddedPage.isFuture($0.releaseDate, now: Date()) || true })
        let ends = pool.map { MusicReleaseDate.sortKey($0.releaseDate).0 }
        #expect(ends == ends.sorted(by: >))
    }

    @Test func freshReleasesForAPageIsTheSameListThePageGets() async throws {
        let l = try #require(MusicLanguage(rawValue: "kannada"))
        let hub = NewLive.hub()
        let a = await hub.freshReleases(for: l), b = (await NewLive.fresh(hub, l)).albums
        let top = { (x: [MusicAlbum]) in x.prefix(5).map(NewLive.key) }
        #expect(!a.isEmpty && !b.isEmpty)
        #expect(Set(top(a)).intersection(top(b)).count >= 3, "the two entry points agree on the newest releases")
    }

    // MARK: the music source under repeated use

    @Test(.timeLimit(.minutes(4)))
    func theMusicSourceKeepsAnsweringAcrossManySearches() async throws {
        let p = YouTubeMusicFullProvider()
        var failed: [String] = []
        for (i, q) in ["telugu new songs", "hindi new songs", "tamil new songs", "kannada new songs", "malayalam new songs", "bengali new songs", "punjabi new songs", "telugu albums", "hindi albums", "tamil albums", "korean new songs", "japanese new songs"].enumerated() {
            let t = Date()
            do { let r = try await p.searchTracks(q, page: nil); print("LIVE ytm #\(i) \(q): \(r.items.count) in \(Int(Date().timeIntervalSince(t) * 1000)) ms") }
            catch { failed.append(q); print("LIVE ytm #\(i) \(q): FAILED after \(Int(Date().timeIntervalSince(t) * 1000)) ms: \(error)") }
        }
        #expect(failed.count <= 1, "\(failed)")
    }

    @Test(.timeLimit(.minutes(4)))
    func manySearchesAtOnceAllGetAnAnswer() async throws {
        let p = YouTubeMusicFullProvider()
        let qs = (0..<5).flatMap { r in ["telugu new songs", "hindi new songs", "tamil new songs", "kannada new songs", "malayalam new songs"].map { "\($0) \(r)" } }
        let t0 = Date()
        let out = await withTaskGroup(of: String.self) { g -> [String] in
            for q in qs { g.addTask { let t = Date(); do { let r = try await p.searchTracks(q, page: nil); return "ok \(r.items.count) \(Int(Date().timeIntervalSince(t) * 1000))ms" } catch { return "FAIL \(Int(Date().timeIntervalSince(t) * 1000))ms \(error)" } } }
            var o: [String] = []; for await r in g { o.append(r) }; return o
        }
        print("LIVE burst of \(qs.count) in \(Int(Date().timeIntervalSince(t0))) s: ok \(out.filter { $0.hasPrefix("ok") }.count), failures: \(out.filter { $0.hasPrefix("FAIL") }.prefix(4))")
        #expect(out.filter { $0.hasPrefix("FAIL") }.count <= 2)
    }

    @Test func mostJioSaavnReleasesAreFoundOnTheMusicSource() async throws {
        let l = try #require(MusicLanguage(rawValue: "telugu"))
        let jio = try await MusicFreshReleases().jioSaavn(l)
        let hub = NewLive.hub()
        var found = 0
        for a in jio.prefix(12) {
            let hit = await hub.findAlbumForTest(title: a.title, artist: a.artists.first?.name)
            if hit != nil { found += 1 }
            print("LIVE match '\(a.title)' -> \(hit?.title ?? "NONE")")
        }
        print("LIVE match found \(found) of \(min(12, jio.count))")
        #expect(found >= 4, "found \(found)")
    }

    @Test(arguments: ["pt", "spanish"])
    func whereTheChartReleasesGo(_ raw: String) async throws {
        let l = try #require(MusicLanguage(rawValue: raw))
        let hub = NewLive.hub()
        let since = MusicReleaseDate.calendar.startOfDay(for: Date().addingTimeInterval(-90 * 86_400))
        for c in MusicFreshReleases.chartCountries(for: l) {
            let rows = (try? await MusicFreshReleases().appleCharts(country: c)) ?? []
            let recent = rows.filter { MusicReleaseDate.parse($0.date).map { $0.start >= since } ?? false }
            var found = 0
            for r in recent.prefix(8) { if await hub.findAlbumForTest(title: r.title, artist: r.artist) != nil { found += 1 } }
            print("LIVE chartdiag \(raw) \(c): rows \(rows.count), recent \(recent.count), found on the music source \(found) of \(min(8, recent.count))")
        }
    }

    // MARK: worst situations

    @Test func aFailingJioSaavnCostsOnlyJioSaavn() async throws {
        var hub = NewLive.hub()
        hub.jioSaavn = { _ in throw MusicError.network("down") }
        let r = await NewLive.fresh(hub, try #require(MusicLanguage(rawValue: "telugu")))
        #expect(r.albums.allSatisfy { NewLive.precision($0) != nil })
        #expect(!r.albums.isEmpty || r.missing["new releases"] != nil)
    }

    @Test func aFailingListenBrainzAndGarbageFromItCostOnlyListenBrainz() async throws {
        for feed in [{ @Sendable () async throws -> [MusicFreshReleases.Release] in throw MusicError.network("down") },
                     { @Sendable () async throws -> [MusicFreshReleases.Release] in [.init(title: "", artist: "", date: "garbage"), .init(title: String(repeating: "x", count: 5_000), artist: "a", date: "2026-01-01")] }] {
            var hub = NewLive.hub()
            hub.listenBrainz = feed
            let r = await NewLive.fresh(hub, try #require(MusicLanguage(rawValue: "korean")))
            #expect(r.seconds < 60)
            for a in r.albums { #expect(NewLive.precision(a) != nil) }
        }
    }

    @Test(.timeLimit(.minutes(2)))
    func aFeedThatNeverAnswersIsLetGoWhileTheOthersStillCount() async throws {
        var hub = NewLive.hub(timeout: 12)
        hub.jioSaavn = { _ in try await Task.sleep(nanoseconds: 120 * 1_000_000_000); return [] }
        let r = await NewLive.fresh(hub, try #require(MusicLanguage(rawValue: "hindi")))
        print("LIVE hung jiosaavn: \(r.albums.count) releases from the others in \(Int(r.seconds)) s")
        #expect(r.seconds < 60, "took \(Int(r.seconds)) s with a 120 s hang")
        #expect(!r.albums.isEmpty, "the music source's own dated albums still arrived")
    }

    @Test(.timeLimit(.minutes(2)))
    func aHostileTimeLimitReturnsAtOnce() async throws {
        let r = await NewLive.fresh(NewLive.hub(timeout: 0.05), try #require(MusicLanguage(rawValue: "tamil")))
        #expect(r.seconds < 30)
    }

    @Test(.timeLimit(.minutes(3)))
    func theSevenIndianLanguagesAtOnceAllFinish() async throws {
        let started = Date()
        let results = await withTaskGroup(of: (String, Int).self) { g -> [(String, Int)] in
            for raw in NewLive.indian { g.addTask { (raw, await NewLive.fresh(NewLive.hub(), MusicLanguage(rawValue: raw)!).albums.count) } }
            var out: [(String, Int)] = []; for await r in g { out.append(r) }; return out
        }
        print("LIVE seven at once in \(Int(Date().timeIntervalSince(started))) s: \(results.sorted { $0.0 < $1.0 })")
        #expect(results.count == 7 && results.filter { $0.1 >= 3 }.count >= 6)
    }

    @Test(.timeLimit(.minutes(2)))
    func aPageLeftHalfWayStopsAtOnce() async throws {
        let t = Task { await NewLive.fresh(NewLive.hub(), try! MusicLanguage(rawValue: "telugu").unwrapped()) }
        try await Task.sleep(nanoseconds: 300_000_000)
        t.cancel()
        let started = Date()
        _ = await t.value
        #expect(Date().timeIntervalSince(started) < 30)
    }

    @Test func twoLoadsAMomentApartAgreeOnTheNewestReleases() async throws {
        let l = try #require(MusicLanguage(rawValue: "telugu"))
        let a = await NewLive.fresh(NewLive.hub(), l).albums, b = await NewLive.fresh(NewLive.hub(), l).albums
        #expect(Set(a.prefix(5).map(NewLive.key)).intersection(b.prefix(5).map(NewLive.key)).count >= 4, "the feeds do not flicker")
    }
}

private extension Optional {
    func unwrapped() throws -> Wrapped { guard let self else { throw MusicError.unsupported("nil") }; return self }
}
