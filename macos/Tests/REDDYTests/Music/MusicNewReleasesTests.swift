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
        #expect(m.map(\.title) == ["Month", "New", "Mid", "Old", "None"])          // "2026-11" ends on the 30th, so it sorts as the newest of the month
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
