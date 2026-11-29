import Testing
import Foundation
@testable import REDDY

/// A moment all the date tests agree on: 28 November 2026, noon UTC.
private let now = ISO8601DateFormatter().date(from: "2026-11-28T12:00:00Z")!
private func day(_ back: Int) -> String {
    let d = now.addingTimeInterval(-Double(back) * 86_400)
    let c = MusicReleaseDate.calendar.dateComponents([.year, .month, .day], from: d)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
}
private func album(_ title: String, _ artist: String = "Artist", date: String?) -> MusicAlbum {
    var a = MusicAlbum(id: title + artist, providerID: "ytmusic", title: title, artists: [MusicArtistRef(id: "", name: artist)])
    a.releaseDate = date
    return a
}

struct MusicNewReleasesTests {
    // MARK: reading a date

    @Test func everyShapeOfADateIsRead() {
        #expect(MusicReleaseDate.parse("2026-11-19")?.precision == .day)
        #expect(MusicReleaseDate.parse("2026-11")?.precision == .month)
        #expect(MusicReleaseDate.parse("2026")?.precision == .year)
        #expect(MusicReleaseDate.parse("2026-11-19T10:00:00Z")?.precision == .day)          // a full timestamp is read to its day
        #expect(MusicReleaseDate.parse(" 2026-11-19 ")?.precision == .day)
        #expect(MusicReleaseDate.parse("2024-02-29")?.precision == .day)          // a real leap day
    }

    @Test func datesThatAreNotDatesAreRefused() {
        for bad in ["", " ", "abc", "26", "2026-13-01", "2026-00-10", "2026-11-32", "2026-02-30", "2025-02-29", "1899-01-01", "2201-01-01", "2026-1-1x", "----", "2026--05",
                    String(repeating: "9", count: 100), "٢٠٢٦", "🙂🙂🙂🙂", "-2026-01-01"] {
            #expect(MusicReleaseDate.parse(bad) == nil, "\(bad.prefix(20).debugDescription)")
        }
        #expect(MusicReleaseDate.parse(nil) == nil)
    }

    // MARK: which window a release is in

    @Test func aDayIsJudgedExactlyAtEveryEdge() {
        #expect(MusicReleaseDate.isWithin(day(0), .week, now: now))
        #expect(MusicReleaseDate.isWithin(day(7), .week, now: now) && !MusicReleaseDate.isWithin(day(9), .week, now: now))
        #expect(MusicReleaseDate.isWithin(day(30), .month, now: now) && !MusicReleaseDate.isWithin(day(32), .month, now: now))
        #expect(MusicReleaseDate.isWithin(day(90), .quarter, now: now) && !MusicReleaseDate.isWithin(day(93), .quarter, now: now))
        #expect(MusicReleaseDate.isWithin(day(365), .year, now: now) && !MusicReleaseDate.isWithin(day(368), .year, now: now))
        #expect(MusicReleaseDate.isWithin(day(-1), .week, now: now))          // dated tomorrow: time zones
        #expect(!MusicReleaseDate.isWithin(day(-3), .week, now: now) && !MusicReleaseDate.isWithin(day(-3), .year, now: now))          // dated in the future: not new yet
    }

    @Test func aMonthOrAYearIsNeverClaimedForAWindowItMightNotBelongTo() {
        #expect(!MusicReleaseDate.isWithin("2026-11", .week, now: now))          // November's first day is older than a week
        #expect(MusicReleaseDate.isWithin("2026-11", .month, now: now) && MusicReleaseDate.isWithin("2026-11", .quarter, now: now) && MusicReleaseDate.isWithin("2026-11", .year, now: now))
        #expect(!MusicReleaseDate.isWithin("2026-10", .month, now: now) && MusicReleaseDate.isWithin("2026-10", .quarter, now: now))
        #expect(!MusicReleaseDate.isWithin("2026-08", .quarter, now: now) && MusicReleaseDate.isWithin("2026-08", .year, now: now))
        #expect(MusicReleaseDate.isWithin("2026", .year, now: now))
        for w in [MusicNewWindow.week, .month, .quarter] { #expect(!MusicReleaseDate.isWithin("2026", w, now: now), "\(w)") }          // a year-only release is only ever "this year"
        #expect(!MusicReleaseDate.isWithin("2025", .year, now: now) && !MusicReleaseDate.isWithin("2024-06", .year, now: now))
        #expect(!MusicReleaseDate.isWithin(nil, .year, now: now) && !MusicReleaseDate.isWithin("junk", .year, now: now))
    }

    @Test func theWindowsNestForEveryDate() {
        // For any day-dated release: week implies month implies quarter implies year.
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            let d = day(Int.random(in: -3...500, using: &rng))
            let flags = MusicNewWindow.allCases.map { MusicReleaseDate.isWithin(d, $0, now: now) }
            for i in 1..<flags.count { #expect(!flags[i - 1] || flags[i], "\(d) \(flags)") }
        }
    }

    @Test func theYearBoundaryAndLeapDaysDoNotBreakTheWindows() {
        let newYear = ISO8601DateFormatter().date(from: "2027-01-02T08:00:00Z")!
        #expect(MusicReleaseDate.isWithin("2026-12-30", .week, now: newYear))
        #expect(!MusicReleaseDate.isWithin("2026-12", .month, now: newYear))          // December began more than 30 days before 2 January, so it is not "this month"
        #expect(MusicReleaseDate.isWithin("2026-12", .quarter, now: newYear) && MusicReleaseDate.isWithin("2026-12", .year, now: newYear))
        #expect(!MusicReleaseDate.isWithin("2026", .year, now: newYear))          // a year-only 2026 release is not "this year" in 2027
        let leap = ISO8601DateFormatter().date(from: "2028-03-01T00:00:00Z")!
        #expect(MusicReleaseDate.isWithin("2028-02-29", .week, now: leap))
    }

    // MARK: the pool

    @Test func theSameReleaseFromTwoSourcesIsOneWithTheMoreExactDate() {
        let merged = MusicFreshPool.merge([[album("Kantara (Kannada)", "Ajaneesh", date: "2026")], [album("Kantara (Kannada)", "Ajaneesh", date: day(3))], [album("kantara (kannada)", "AJANEESH", date: "2026-11")]])
        #expect(merged.count == 1 && merged[0].releaseDate == day(3))
        #expect(MusicFreshPool.merge([]).isEmpty && MusicFreshPool.merge([[], []]).isEmpty)
    }

    @Test func theListIsNewestFirstAndUndatedIsLast() {
        let m = MusicFreshPool.merge([[album("Old", date: day(40)), album("None", date: nil), album("New", date: day(1)), album("Month", "B", date: "2026-11"), album("Mid", date: day(10))]])
        #expect(m.map(\.title) == ["New", "Mid", "Month", "Old", "None"])          // "2026-11" is read as the 1st, so a release dated to a later day of November ranks above it
    }

    @Test func aYearOnlyDateNeverOutranksAReleaseDatedToTheDay() {
        let m = MusicFreshPool.merge([[album("Year", "A", date: "2026"), album("Day", "B", date: day(20)), album("Month", "C", date: "2026-11")]])
        #expect(m.map(\.title) == ["Day", "Month", "Year"])
    }

    @Test func tiesComeOutInAFixedOrderWhateverTheArrivalOrder() {
        let a = [album("B", "x", date: "2026"), album("A", "y", date: "2026"), album("C", "z", date: "2026")]
        #expect(MusicFreshPool.merge([a]).map(\.title) == ["A", "B", "C"] && MusicFreshPool.merge([a.reversed()]).map(\.title) == ["A", "B", "C"])
    }

    @Test func theDefaultWindowIsTheNarrowestWithEnoughReleases() {
        #expect(MusicFreshPool.defaultWindow([], now: now) == .year)
        let few = [album("A", date: day(2)), album("B", date: day(3))]
        #expect(MusicFreshPool.defaultWindow(few, now: now) == .year)          // two in all is not enough for any narrower window: it opens on the widest
        let three = few + [album("C", date: day(20))]
        #expect(MusicFreshPool.defaultWindow(three, now: now) == .month)          // three in the month, two of them in the week
        let many = (0..<4).map { album("W\($0)", date: day($0)) }
        #expect(MusicFreshPool.defaultWindow(many, now: now) == .week)
        let old = (0..<5).map { album("Y\($0)", date: day(200 + $0)) }
        #expect(MusicFreshPool.defaultWindow(old, now: now) == .year)
    }

    @Test func windowsOverAHugePoolAreFast() {
        let pool = (0..<5_000).map { album("T\($0)", "A\($0 % 50)", date: day($0 % 700)) }
        let start = Date()
        let merged = MusicFreshPool.merge([pool])
        let w = MusicNewWindow.allCases.map { MusicFreshPool.releases(merged, in: $0, now: now).count }
        #expect(Date().timeIntervalSince(start) < 3)
        #expect(w == w.sorted())          // each wider window holds at least as many
    }

    // MARK: ListenBrainz and JioSaavn answers

    @Test func listenBrainzRowsAreReadAndTheBadOnesDropped() {
        let data = Data(#"{"payload":{"releases":[{"release_name":"Album","artist_credit_name":"Band","release_date":"2026-11-21"},{"release_name":"","artist_credit_name":"X","release_date":"2026-11-21"},{"release_name":"NoDate","artist_credit_name":"X"},{"release_name":"BadDate","artist_credit_name":"X","release_date":"2026-13-40"},{"release_name":"Né","artist_credit_name":"한국","release_date":"2026-11-20T00:00:00"}]}}"#.utf8)
        #expect(MusicFreshReleases.parseListenBrainz(data) == [.init(title: "Album", artist: "Band", date: "2026-11-21"), .init(title: "Né", artist: "한국", date: "2026-11-20")])
        for junk in ["", "null", "[]", "{", #"{"payload":null}"#, #"{"payload":{"releases":"x"}}"#, String(repeating: "x", count: 200_000)] { #expect(MusicFreshReleases.parseListenBrainz(Data(junk.utf8)).isEmpty) }
    }

    // MARK: the loader

    private final class Source: MusicMetadataProvider, @unchecked Sendable {
        var info = MusicProviderInfo(id: "ytmusic", name: "YT", summary: "")
        var capabilities: MusicCapabilities = [.search, .browse, .albums]
        var albums: @Sendable (String) async throws -> [MusicAlbum] = { _ in [] }
        func searchAlbums(_ query: String, page: MusicPagination?) async throws -> MusicPage<MusicAlbum> { MusicPage(items: try await albums(query)) }
    }

    private func load(_ l: MusicLanguage, source: Source?, jio: (@Sendable (MusicLanguage) async throws -> [MusicAlbum])? = nil, lb: (@Sendable () async throws -> [MusicFreshReleases.Release])? = nil) async -> MusicLanguageHubData {
        final class Box: @unchecked Sendable { var d = MusicLanguageHubData(); let l = NSLock(); func take(_ p: MusicLanguageHubPart) { l.withLock { d.apply(p) } } }
        let box = Box()
        var hub = MusicLanguageHub(provider: source, timeout: 5)
        hub.jioSaavn = jio ?? { _ in [] }; hub.listenBrainz = lb ?? { [] }; hub.now = { now }          // an offline test never reaches a real feed
        await hub.load(l) { box.take($0) }
        return box.d
    }

    @Test func aReleaseListedAheadOfItsDayIsNotInThePool() async {
        let src = Source()
        src.albums = { _ in [album("Soon", date: day(-10)), album("Out", date: day(1))] }
        let d = await load(MusicLanguage(rawValue: "telugu")!, source: src)
        #expect(d.fresh.contains { $0.title == "Out" } && !d.fresh.contains { $0.title == "Soon" })
    }

    @Test func jioSaavnsDayReplacesTheYearTheSearchGave() async {
        let s = Source()
        s.albums = { q in [self.album2("Maleya Hani", "Vijay", "2026")] }
        let d = await load(.kannada, source: s, jio: { _ in [self.album2("Maleya Hani", "Vijay", "2026-11-19")] })
        #expect(d.fresh.first(where: { $0.title == "Maleya Hani" })?.releaseDate == "2026-11-19")
        #expect(d.fresh(in: .week, now: now).map(\.title) == ["Maleya Hani"] || d.fresh(in: .month, now: now).contains { $0.title == "Maleya Hani" })
    }

    @Test func aLatinLanguageNeverAsksListenBrainzBecauseItCannotTellTheLanguage() async {
        let asked = LockedCount()
        _ = await load(.spanish, source: { let s = Source(); s.albums = { _ in [self.album2("Un Disco", "Artista", "2026")] }; return s }(), lb: { asked.bump(); return [] })
        #expect(asked.value == 0)
        let koreanAsked = LockedCount()
        _ = await load(.korean, source: Source(), lb: { koreanAsked.bump(); return [.init(title: "밝고 경쾌하게", artist: "신도시", date: "2026-11-21")] })
        #expect(koreanAsked.value == 1)
    }

    @Test func aFailingFeedLeavesTheOthersAndNothingAtAllSaysWhy() async {
        let s = Source()
        s.albums = { _ in [self.album2("Searched", "Someone", "2026-10-05")] }
        let ok = await load(.telugu, source: s, jio: { _ in throw MusicError.network("down") })
        #expect(ok.fresh.map(\.title) == ["Searched"] && ok.missing["new releases"] == nil)
        let none = await load(.telugu, source: Source(), jio: { _ in throw MusicError.network("down") })
        #expect(none.fresh.isEmpty && none.missing["new releases"] != nil)
    }

    @Test func releasesThatAreOldOrUndatedFromTheSearchAreNotClaimedAsNew() async {
        let s = Source()
        s.albums = { _ in [self.album2("Ancient", "A", "2017"), self.album2("Undated", "B", nil), self.album2("Last Year", "C", "2025"), self.album2("This Year", "D", "2026")] }
        let d = await load(.hindi, source: s)
        #expect(Set(d.fresh.map(\.title)) == ["Last Year", "This Year"])          // this year and last only, and only when dated
    }

    func album2(_ t: String, _ a: String, _ date: String?) -> MusicAlbum { album(t, a, date: date) }
}

private final class LockedCount: @unchecked Sendable { private let l = NSLock(); private var n = 0; func bump() { l.withLock { n += 1 } }; var value: Int { l.withLock { n } } }

@Suite("ListenBrainz's shared copy")
struct ListenBrainzFeedCacheTests {
    private func rows(_ n: Int) -> [MusicFreshReleases.Release] { (0..<n).map { .init(title: "T\($0)", artist: "A", date: "2026-11-20") } }

    @Test func oneFetchServesEveryAskWhileItIsFresh() async throws {
        final class Count: @unchecked Sendable { let l = NSLock(); var n = 0; func bump() { l.lock(); n += 1; l.unlock() } }
        let c = Count(), cache = ListenBrainzFeedCache()
        for _ in 0..<5 { _ = try await cache.releases(days: 21) { c.bump(); return self.rows(3) } }
        #expect(c.n == 1)
        _ = try await cache.releases(days: 7) { c.bump(); return self.rows(2) }
        #expect(c.n == 2, "another number of days is another list")
    }

    @Test func askersWhileItIsBeingFetchedJoinTheSameFetch() async throws {
        final class Count: @unchecked Sendable { let l = NSLock(); var n = 0; func bump() { l.lock(); n += 1; l.unlock() } }
        let c = Count(), cache = ListenBrainzFeedCache()
        let results = try await withThrowingTaskGroup(of: Int.self) { g -> [Int] in
            for _ in 0..<8 { g.addTask { try await cache.releases(days: 21) { c.bump(); try await Task.sleep(nanoseconds: 300_000_000); return self.rows(4) }.count } }
            var out: [Int] = []; for try await r in g { out.append(r) }; return out
        }
        #expect(c.n == 1 && results == Array(repeating: 4, count: 8))
    }

    @Test func aFailureOrAnEmptyAnswerIsNotKept() async throws {
        let cache = ListenBrainzFeedCache()
        await #expect(throws: (any Error).self) { _ = try await cache.releases(days: 21) { throw MusicError.network("down") } }
        _ = try await cache.releases(days: 21) { [] }
        let again = try await cache.releases(days: 21) { self.rows(2) }
        #expect(again.count == 2, "an empty or failed answer is asked again next time")
    }

    @Test func anOldCopyIsFetchedAgain() async throws {
        let cache = ListenBrainzFeedCache()
        _ = try await cache.releases(days: 21, now: Date().addingTimeInterval(-3_600)) { self.rows(1) }
        let fresh = try await cache.releases(days: 21) { self.rows(5) }
        #expect(fresh.count == 5)
    }
}

@Suite("Apple's country charts as a source of dated releases")
struct AppleChartsTests {
    @Test func theFeedIsReadForTitleArtistAndDay() {
        let json = #"{"feed":{"results":[{"name":"Un disque","artistName":"Une artiste","releaseDate":"2026-11-20"},{"name":"","artistName":"x","releaseDate":"2026-11-20"},{"name":"Sans date","artistName":"y"},{"name":"Mauvais","artistName":"z","releaseDate":"nope"}]}}"#
        #expect(MusicFreshReleases.parseAppleCharts(Data(json.utf8)) == [.init(title: "Un disque", artist: "Une artiste", date: "2026-11-20")])
        for junk in ["", "null", "[]", "{", #"{"feed":null}"#, #"{"feed":{"results":"x"}}"#, String(repeating: "x", count: 100_000)] { #expect(MusicFreshReleases.parseAppleCharts(Data(junk.utf8)).isEmpty) }
    }

    @Test func onlyACountryWhoseOwnLanguageItIsStandsInForTheLanguage() {
        let fr = MusicFreshReleases.chartCountries(for: MusicLanguage(rawValue: "fr")!)
        #expect(fr.contains("fr") && !fr.contains("ca") && !fr.contains("ch") && fr.count <= 3, "\(fr)")
        #expect(MusicFreshReleases.chartCountries(for: MusicLanguage(rawValue: "pt")!).contains("br"))
        #expect(MusicFreshReleases.chartCountries(for: MusicLanguage(rawValue: "tr")!) == ["tr"])
        #expect(MusicFreshReleases.chartCountries(for: MusicLanguage(rawValue: "spanish")!).prefix(2) == ["es", "mx"], "Spain and Mexico before Argentina")
        #expect(MusicFreshReleases.chartCountries(for: MusicLanguage(rawValue: "de")!).first == "de")
        #expect(MusicFreshReleases.chartCountries(for: MusicLanguage(rawValue: "haw")!).isEmpty)
        for l in MusicLanguage.pickable { #expect(MusicFreshReleases.chartCountries(for: l).count <= 3) }
    }

    @Test func aBadCountryCodeAsksNothing() async throws {
        for bad in ["", "f", "fra", "1a", "../x", "fr/../../x"] { #expect(try await MusicFreshReleases().appleCharts(country: bad).isEmpty, "\(bad)") }
    }

    @Test func aChartIsFetchedOncePerCountryAndShared() async throws {
        final class Count: @unchecked Sendable { let l = NSLock(); var n = 0; func bump() { l.lock(); n += 1; l.unlock() } }
        let c = Count(), cache = ListenBrainzFeedCache()
        let rows = [MusicFreshReleases.Release(title: "A", artist: "B", date: "2026-11-20")]
        for _ in 0..<4 { _ = try await cache.chart(country: "fr") { c.bump(); return rows } }
        _ = try await cache.chart(country: "tr") { c.bump(); return rows }
        #expect(c.n == 2)
    }
}

@Suite("The cap on simultaneous searches")
struct SearchLimiterTests {
    private final class Peak: @unchecked Sendable {
        let l = NSLock(); var now = 0; var peak = 0
        func enter() { l.lock(); now += 1; peak = max(peak, now); l.unlock() }
        func leave() { l.lock(); now -= 1; l.unlock() }
    }

    @Test func neverMoreThanTheLimitAtOnceAndEveryoneIsServed() async throws {
        let lim = SearchLimiter(limit: 4), p = Peak()
        let done = try await withThrowingTaskGroup(of: Int.self) { g -> Int in
            for i in 0..<40 { g.addTask { try await lim.run { p.enter(); try await Task.sleep(nanoseconds: 20_000_000); p.leave(); return i } } }
            var n = 0; for try await _ in g { n += 1 }; return n
        }
        #expect(done == 40 && p.peak <= 4 && p.peak >= 2, "peak \(p.peak)")
        let left = await lim.inFlight
        #expect(left == 0)
    }

    @Test func aThrowingJobGivesItsPlaceBack() async throws {
        let lim = SearchLimiter(limit: 1)
        for _ in 0..<5 { await #expect(throws: (any Error).self) { try await lim.run { throw MusicError.network("x") } } }
        let ok = try await lim.run { 7 }
        #expect(ok == 7)
    }

    @Test func aWaiterThatIsCancelledLeavesTheLineAndNothingIsStuck() async throws {
        let lim = SearchLimiter(limit: 1)
        let holder = Task { try await lim.run { try await Task.sleep(nanoseconds: 400_000_000) } }
        try await Task.sleep(nanoseconds: 50_000_000)
        let waiter = Task { try await lim.run { 1 } }
        try await Task.sleep(nanoseconds: 50_000_000)
        waiter.cancel()
        await #expect(throws: CancellationError.self) { try await waiter.value }
        _ = try await holder.value
        let after = try await lim.run { 2 }
        let left = await lim.inFlight
        #expect(after == 2 && left == 0)
    }

    @Test func aCancelledCallerThatNeverWaitedStillGetsItsAnswerOrCancels() async throws {
        let lim = SearchLimiter(limit: 3)
        let t = Task { try await lim.run { try await Task.sleep(nanoseconds: 5_000_000_000); return 1 } }
        try await Task.sleep(nanoseconds: 50_000_000)
        t.cancel()
        await #expect(throws: (any Error).self) { _ = try await t.value }
        let left = await lim.inFlight
        #expect(left == 0)
    }
}
