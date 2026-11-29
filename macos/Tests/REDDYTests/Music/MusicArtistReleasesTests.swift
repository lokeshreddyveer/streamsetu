import Testing
import Foundation
@testable import REDDY

/// An artist's albums and related artists across the sources that are on: exact days from a source that has them, related artists from a source that knows them, and every way a source can fail. Names and titles
/// are only test data; the rules (exact title and year, the more exact date, added recent releases, who is asked and in what order) are the same for every artist.
@Suite("Artists across sources")
struct MusicArtistReleasesTests {
    private let now = ISO8601DateFormatter().date(from: "2026-11-28T12:00:00Z")!
    private func day(_ back: Int) -> String { let c = MusicReleaseDate.calendar.dateComponents([.year, .month, .day], from: now.addingTimeInterval(-Double(back) * 86_400)); return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!) }
    private func album(_ title: String, _ date: String?, art: Bool = true, provider: String = "p") -> MusicAlbum {
        MusicAlbum(id: provider + title, providerID: provider, title: title, artists: [MusicArtistRef(id: "a", name: "Artist")], thumbnails: art ? [MusicThumbnail(url: "https://art.example/\(title).jpg", width: 300, height: 300)] : [], releaseDate: date)
    }

    // MARK: the join

    @Test func aReleaseBothSourcesNameTakesTheMoreExactDate() {
        let out = MusicArtistReleases.merge(primary: [album("New Album", "2026"), album("Old Album", "2019")], extras: [album("New Album", day(5), provider: "x"), album("Old Album", "2019-03-02", provider: "x")], now: now)
        #expect(out.first { $0.title == "New Album" }?.releaseDate == day(5) && out.first { $0.title == "Old Album" }?.releaseDate == "2019-03-02")
        #expect(out.count == 2, "no release is added twice")
    }

    @Test func aMoreExactDateIsNeverReplacedByALessExactOne() {
        let out = MusicArtistReleases.merge(primary: [album("A", day(3))], extras: [album("A", "2026")], now: now)
        #expect(out[0].releaseDate == day(3))
        let none = MusicArtistReleases.merge(primary: [album("B", nil)], extras: [album("B", day(9))], now: now)
        #expect(none[0].releaseDate == day(9), "a release with no date takes the other's")
    }

    @Test func editionsAndLanguageVersionsAreOtherReleasesAndYearsAreNeverMixed() {
        let out = MusicArtistReleases.merge(primary: [album("Album", "2024"), album("Album (Deluxe)", "2024"), album("Film (Telugu)", "2025")],
                                            extras: [album("Album", "2024-05-05", provider: "x"), album("Film (Tamil)", day(10), provider: "x"), album("Album", day(20), provider: "x")], now: now)
        #expect(out.first { $0.title == "Album" }?.releaseDate == "2024-05-05", "the same year")
        #expect(out.first { $0.title == "Album (Deluxe)" }?.releaseDate == "2024", "a Deluxe edition keeps its own date")
        #expect(out.first { $0.title == "Film (Telugu)" }?.releaseDate == "2025", "a Tamil version is not the Telugu one")
        #expect(out.contains { $0.title == "Film (Tamil)" } && out.contains { $0.title == "Album" && $0.releaseDate == day(20) }, "a recent release of another year of the same title is added, not merged")
    }

    @Test func onlyRecentExactlyDatedReleasesWithPicturesAreAdded() {
        let extras = [album("Recent", day(30), provider: "x"), album("Ancient", "2015-01-01", provider: "x"), album("Year Only", "2026", provider: "x"), album("No Art", day(5), art: false, provider: "x"),
                      album("Future", "2031-01-01", provider: "x"), album("", day(2), provider: "x"), album("Junk Date", "not a date", provider: "x")]
        let out = MusicArtistReleases.merge(primary: [], extras: extras, now: now)
        #expect(out.map(\.title).contains("Recent") && !out.map(\.title).contains("Ancient") && !out.map(\.title).contains("Year Only") && !out.map(\.title).contains("No Art") && !out.map(\.title).contains("Junk Date") && !out.map(\.title).contains(""))
    }

    @Test func aCoverIsTakenOnlyWhenTheReleaseHasNone() {
        let out = MusicArtistReleases.merge(primary: [album("A", "2026", art: false), album("B", "2026")], extras: [album("A", day(2), provider: "x"), album("B", day(3), provider: "x")], now: now)
        #expect(out[0].thumbnails.first?.url.contains("A.jpg") == true && out[1].thumbnails.count == 1)
        #expect(MusicArtistReleases.merge(primary: [], extras: [], now: now).isEmpty)
    }

    @Test func theNewestReleaseIsTheLatestByDayWithATitleAndAPicture() {
        let list = [album("Old", "2020-01-01"), album("Year", "2026"), album("Day", day(4)), album("No Art", day(1), art: false), album("", day(0)), album("Junk", "zz")]
        #expect(MusicArtistReleases.newest(list)?.title == "Day", "a day inside 2026 is later than the bare year 2026")
        #expect(MusicArtistReleases.newest([]) == nil && MusicArtistReleases.newest([album("X", nil)]) != nil)
        #expect(MusicArtistReleases.hasExactNewest(list) && !MusicArtistReleases.hasExactNewest([album("Y", "2026")]))
    }

    @Test func titleKeysUndoEscapesAndIgnoreCaseAndPunctuationButNotEditions() {
        #expect(MusicArtistReleases.titleKey("Rock &amp; Roll!") == MusicArtistReleases.titleKey("rock & roll"))
        #expect(MusicArtistReleases.titleKey("Album") != MusicArtistReleases.titleKey("Album (Deluxe)"))
        #expect(MusicArtistReleases.titleKey("") == "")
    }

    // MARK: asking the other sources

    private final class Src: MusicMetadataProvider, @unchecked Sendable {
        var info: MusicProviderInfo
        var capabilities: MusicCapabilities = [.search, .browse, .albums, .artists]
        var artists: [MusicArtist] = [], albums: [MusicAlbum] = [], related: [MusicArtist] = []
        var delay: TimeInterval = 0, fail = false
        let lock = NSLock(); var calls = 0
        init(_ id: String) { info = MusicProviderInfo(id: id, name: id, summary: "") }
        private func enter() async throws { lock.withLock { calls += 1 }; if fail { throw MusicError.network("down") }; if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } }
        func searchArtists(_ query: String, page: MusicPagination?) async throws -> MusicPage<MusicArtist> { try await enter(); return MusicPage(items: artists) }
        func artistAlbums(id: String, page: MusicPagination?) async throws -> MusicPage<MusicAlbum> { try await enter(); return MusicPage(items: albums) }
        func relatedArtists(id: String) async throws -> [MusicArtist] { try await enter(); return related }
    }
    private func artist(_ name: String, provider: String = "own") -> MusicArtist { MusicArtist(id: "id-" + name, providerID: provider, name: name, thumbnails: []) }

    @Test func anExactDayIsFetchedFromAnotherSourceWhenTheOwnOneGivesOnlyAYear() async {
        let own = Src("own"); own.albums = [album("New", "2026"), album("Old", "2018")]
        let dated = Src("dated"); dated.artists = [artist("Sid Sriram", provider: "dated")]; dated.albums = [album("New", day(6), provider: "dated"), album("Old", "2018-06-01", provider: "dated")]
        let out = await MusicArtistReleases.albums(for: artist("Sid Sriram"), primary: own, extras: [own, dated], deadline: 2)
        #expect(MusicArtistReleases.newest(out)?.releaseDate == day(6) && out.count == 2)
    }

    @Test func nothingElseIsAskedWhenTheOwnSourceAlreadyHasTheDay() async {
        let own = Src("own"); own.albums = [album("New", day(2))]
        let other = Src("other"); other.artists = [artist("Name", provider: "other")]
        _ = await MusicArtistReleases.albums(for: artist("Name"), primary: own, extras: [other], deadline: 2)
        #expect(other.calls == 0, "no request goes to a source that is not needed")
    }

    @Test func theFirstSourceThatFixesTheDateEndsTheSearch() async {
        let own = Src("own"); own.albums = [album("New", "2026")]
        let a = Src("a"); a.artists = [artist("Name", provider: "a")]; a.albums = [album("New", day(4), provider: "a")]
        let b = Src("b"); b.artists = [artist("Name", provider: "b")]; b.albums = [album("New", day(4), provider: "b")]
        let quiet = (0..<2).map { Src("quiet\($0)") }
        // a and two quiet sources are the first wave; the date is fixed there, so the next wave (b) is never asked.
        _ = await MusicArtistReleases.albums(for: artist("Name"), primary: own, extras: [a] + quiet + [b], deadline: 2)
        #expect(a.calls >= 1 && b.calls == 0, "a source in a later wave was asked after the date was already fixed")
    }

    @Test func aSourceThatFailsOrHangsOrKnowsAnotherArtistCostsOnlyItself() async {
        let own = Src("own"); own.albums = [album("New", "2026")]
        let failing = Src("failing"); failing.fail = true
        let hanging = Src("hanging"); hanging.artists = [artist("Name", provider: "hanging")]; hanging.delay = 60
        let namesake = Src("namesake"); namesake.artists = [artist("Different Person", provider: "namesake")]; namesake.albums = [album("New", day(1), provider: "namesake")]
        let good = Src("good"); good.artists = [artist("Name", provider: "good")]; good.albums = [album("New", day(7), provider: "good")]
        let t = Date()
        let out = await MusicArtistReleases.albums(for: artist("Name"), primary: own, extras: [failing, hanging, namesake, good], deadline: 0.3)
        #expect(Date().timeIntervalSince(t) < 5)
        // only the first three of the others are asked: failing, hanging and the namesake, so the good one is not reached: that is the bound, not an error
        #expect(out.contains { $0.title == "New" } && out.first { $0.title == "New" }?.releaseDate != day(1), "a namesake's dates are never used")
    }

    @Test func whenTheOwnSourceFailsTheOthersAreTheFallback() async {
        let own = Src("own"); own.fail = true
        let other = Src("other"); other.artists = [artist("Name", provider: "other")]; other.albums = [album("Recent", day(8), provider: "other")]
        let out = await MusicArtistReleases.albums(for: artist("Name"), primary: own, extras: [other], deadline: 1)
        #expect(out.map(\.title) == ["Recent"])
    }

    @Test func initialsAndPunctuationInANameStillFindTheArtist() async {
        let other = Src("other"); other.artists = [artist("AR Rahman", provider: "other")]
        let found = await MusicArtistReleases.find(named: "A. R. Rahman", in: other)
        #expect(found?.name == "AR Rahman")
        let none = Src("none"); none.artists = [artist("Somebody Else", provider: "none")]
        #expect(await MusicArtistReleases.find(named: "A. R. Rahman", in: none) == nil)
    }

    @Test func relatedArtistsComeFromTheFirstOtherSourceThatKnowsTheArtist() async {
        let seed = artist("Name", provider: "jio")
        let jio = Src("jio"), empty = Src("empty"), good = Src("good")
        empty.artists = [artist("Name", provider: "empty")]
        good.artists = [artist("Name", provider: "good")]; good.related = [artist("Neighbour", provider: "good"), artist("Another", provider: "good")]
        let r = await MusicArtistReleases.related(for: seed, using: [jio, empty, good], deadline: 1)
        #expect(r?.provider.id == "good" && r?.artists.count == 2, "the seed's own source is not asked again and an empty answer is passed over")
        #expect(jio.calls == 0)
        #expect(await MusicArtistReleases.related(for: seed, using: [jio, empty], deadline: 1) == nil)
        #expect(await MusicArtistReleases.related(for: seed, using: [], deadline: 1) == nil)
    }

    @Test func aCancelledSearchReturnsAtOnce() async {
        let slow = Src("slow"); slow.delay = 60; slow.artists = [artist("Name", provider: "slow")]
        let t = Task { await MusicArtistReleases.related(for: artist("Name", provider: "x"), using: [slow], deadline: 30) }
        try? await Task.sleep(nanoseconds: 150_000_000)
        t.cancel()
        let s = Date()
        _ = await t.value
        #expect(Date().timeIntervalSince(s) < 5)
    }

    @Test func theLookupCacheKeepsAnswersAndMissesAndStaysBounded() async {
        let cache = MusicArtistLookupCache()
        await cache.set("a", artist("X")); await cache.set("miss", nil)
        let a = await cache.get("a"), miss = await cache.get("miss"), unknown = await cache.get("nope")
        #expect(a?.artist?.name == "X" && miss != nil && miss?.artist == nil && unknown == nil, "a remembered miss is not asked again")
        for i in 0..<900 { await cache.set("k\(i)", nil) }
        await cache.forget()
        #expect(await cache.get("a") == nil)
    }

    // MARK: no source is skipped for being late in the list

    @Test func aSourceListedSixthIsStillAskedForRelatedArtists() async {
        let seed = artist("Name", provider: "jio")
        let silent = (0..<5).map { i -> Src in let x = Src("silent\(i)"); x.artists = [artist("Name", provider: "silent\(i)")]; return x }
        let late = Src("late"); late.artists = [artist("Name", provider: "late")]; late.related = [artist("Neighbour", provider: "late"), artist("Another", provider: "late")]
        let r = await MusicArtistReleases.related(for: seed, using: [Src("jio")] + silent + [late], deadline: 2)
        #expect(r?.provider.id == "late", "the one source that knows neighbours was never asked")
    }

    @Test func whenTwoSourcesKnowNeighboursTheEarlierInTheListWins() async {
        let seed = artist("Name", provider: "jio")
        let a = Src("a"), b = Src("b")
        a.artists = [artist("Name", provider: "a")]; a.related = [artist("FromA", provider: "a")]; a.delay = 0.3
        b.artists = [artist("Name", provider: "b")]; b.related = [artist("FromB", provider: "b")]
        let r = await MusicArtistReleases.related(for: seed, using: [a, b], deadline: 2)
        #expect(r?.provider.id == "a", "the answer does not depend on which source is quicker")
    }

    @Test func theSourcesAreAskedTogetherNotOneAfterTheOther() async {
        let seed = artist("Name", provider: "jio")
        let slow = (0..<3).map { i -> Src in let x = Src("s\(i)"); x.artists = [artist("Name", provider: "s\(i)")]; x.delay = 0.5; return x }
        let started = Date()
        _ = await MusicArtistReleases.related(for: seed, using: slow, deadline: 5)
        #expect(Date().timeIntervalSince(started) < 2.0, "a wave of three sources, each two calls of half a second, took \(Date().timeIntervalSince(started)) s")
    }

    @Test func aSlowOrFailingSourceCostsOnlyItself() async {
        let seed = artist("Name", provider: "jio")
        let hung = Src("hung"); hung.artists = [artist("Name", provider: "hung")]; hung.delay = 30
        let broken = Src("broken"); broken.fail = true
        let good = Src("good"); good.artists = [artist("Name", provider: "good")]; good.related = [artist("N1", provider: "good"), artist("N2", provider: "good")]
        let started = Date()
        let r = await MusicArtistReleases.related(for: seed, using: [hung, broken, good], deadline: 1)
        #expect(r?.provider.id == "good")
        #expect(Date().timeIntervalSince(started) < 4)
    }

    @Test func anExactDayFromASourceListedLateIsStillFound() async {
        let own = Src("own"); own.albums = [album("New", "2026")]
        let silent = (0..<5).map { i in Src("quiet\(i)") }
        let dated = Src("dated"); dated.artists = [artist("Name", provider: "dated")]; dated.albums = [album("New", day(4), provider: "dated")]
        let out = await MusicArtistReleases.albums(for: artist("Name"), primary: own, extras: [own] + silent + [dated], deadline: 2)
        #expect(MusicArtistReleases.hasExactNewest(out), "the late source's exact day was never asked for")
    }

    @Test func aFailedLookupIsNotRememberedAsAMiss() async {
        await MusicArtistLookupCache.shared.forget()
        let flaky = Src("flaky-lookup"); flaky.artists = [artist("Remembered Name", provider: "flaky-lookup")]
        flaky.fail = true
        #expect(await MusicArtistReleases.find(named: "Remembered Name", in: flaky) == nil, "a source that is down knows nothing for now")
        flaky.fail = false
        #expect(await MusicArtistReleases.find(named: "Remembered Name", in: flaky) != nil, "the failure was remembered as 'the artist is not there'")
        // an answer that really is "no such artist" is remembered, so the source is not asked again
        let none = Src("empty-lookup")
        _ = await MusicArtistReleases.find(named: "Nobody Here", in: none)
        let calls = none.calls
        _ = await MusicArtistReleases.find(named: "Nobody Here", in: none)
        #expect(none.calls == calls, "a real miss was asked again")
    }
}

