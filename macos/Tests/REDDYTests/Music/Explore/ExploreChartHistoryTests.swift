import Testing
import Foundation
@testable import REDDY

@Suite struct ExploreChartHistoryTests {
    private func track(_ id: String) -> MusicBrowseItem { .track(MusicTrack(id: id, providerID: "p", title: "Song " + id, durationMs: 1000, artists: [MusicArtistRef(id: "", name: "Artist " + id)], album: nil, thumbnails: [])) }
    private func keys(_ ids: [String]) -> [String] { ids.map { ExploreItemKey.key(track($0)) } }
    private let day: TimeInterval = 86_400
    /// Monday 2027-01-11 00:00 UTC.
    private let monday = Date(timeIntervalSince1970: 1_799_625_600)

    // MARK: movement

    @Test func movementIsCalculatedFromTwoRankLists() {
        let prev = ExploreChartSnapshot(at: Date(), keys: keys(["a", "b", "c", "d"]))
        let m = ExploreChartComparison.movements(current: keys(["b", "a", "e", "c"]), previous: prev)
        #expect(m[keys(["b"])[0]] == .up(1) && m[keys(["a"])[0]] == .down(1) && m[keys(["e"])[0]] == .new && m[keys(["c"])[0]] == .down(1))
        let same = ExploreChartComparison.movements(current: keys(["a", "b"]), previous: prev)
        #expect(same[keys(["a"])[0]] == .same && same[keys(["b"])[0]] == .same)
    }

    @Test func newMeansNewToTheKnownRankingWindowAndOnlyAgainstAnEquallyLongEarlierList() {
        let shortPrev = ExploreChartSnapshot(at: Date(), keys: keys(["a", "b"]))
        let m = ExploreChartComparison.movements(current: keys(["a", "b", "c", "d"]), previous: shortPrev)
        #expect(m[keys(["c"])[0]] == nil && m[keys(["d"])[0]] == nil, "a shorter earlier list cannot show that an entry was absent")
        #expect(m[keys(["a"])[0]] == .same)
    }

    // MARK: reporting windows

    @Test func shiftedMomentsFallInTheWindowBefore() {
        for p in [ExploreChartPeriod.daily, .weekly, .monthly] { #expect(p.window(of: p.shifted(monday.addingTimeInterval(5 * day), windows: 1)) == p.window(of: monday.addingTimeInterval(5 * day)) - 1) }
    }

    @Test func windowsAreConsecutiveCalendarPeriods() {
        let sunday = monday.addingTimeInterval(-1)          // Sunday 23:59:59: the week before
        #expect(ExploreChartPeriod.weekly.window(of: monday) == ExploreChartPeriod.weekly.window(of: sunday) + 1)
        #expect(ExploreChartPeriod.weekly.window(of: monday.addingTimeInterval(6 * day + 3600)) == ExploreChartPeriod.weekly.window(of: monday))
        #expect(ExploreChartPeriod.daily.window(of: monday) == ExploreChartPeriod.daily.window(of: sunday) + 1)
        let jan = monday, feb = monday.addingTimeInterval(25 * day), dec = monday.addingTimeInterval(-15 * day)
        #expect(ExploreChartPeriod.monthly.window(of: feb) == ExploreChartPeriod.monthly.window(of: jan) + 1 && ExploreChartPeriod.monthly.window(of: jan) == ExploreChartPeriod.monthly.window(of: dec) + 1)
    }

    @Test func onlyTheReadingOfThePreviousWindowIsComparedAndTwoReadingsOfOneWindowAreNoMovement() async {
        let cache = ExploreChartCache()
        await cache.store("k", kind: .weeklyChart, tracks: ["a", "b", "c"].map(track), now: monday.addingTimeInterval(-7 * day + 3600), period: .weekly)
        await cache.store("k", kind: .weeklyChart, tracks: ["b", "a", "d"].map(track), now: monday.addingTimeInterval(3600), period: .weekly)
        let m = await cache.movements("k", keys: keys(["b", "a", "d"]), readAt: monday.addingTimeInterval(3600), period: .weekly)
        #expect(m[keys(["b"])[0]] == .up(1) && m[keys(["a"])[0]] == .down(1) && m[keys(["d"])[0]] == .new)
        // two reads of the same window: no earlier window, so no movement
        let other = ExploreChartCache()
        await other.store("k", kind: .weeklyChart, tracks: ["a", "b"].map(track), now: monday.addingTimeInterval(3600), period: .weekly)
        await other.store("k", kind: .weeklyChart, tracks: ["b", "a"].map(track), now: monday.addingTimeInterval(2 * day), period: .weekly)
        let none = await other.movements("k", keys: keys(["b", "a"]), readAt: monday.addingTimeInterval(2 * day), period: .weekly)
        #expect(none.isEmpty)
        // a reading from nine days earlier is the window before the previous one: not comparable
        let skip = ExploreChartCache()
        await skip.store("k", kind: .weeklyChart, tracks: ["a", "b"].map(track), now: monday.addingTimeInterval(-14 * day + 3600), period: .weekly)
        await skip.store("k", kind: .weeklyChart, tracks: ["b", "a"].map(track), now: monday.addingTimeInterval(3600), period: .weekly)
        let skipped = await skip.movements("k", keys: keys(["b", "a"]), readAt: monday.addingTimeInterval(3600), period: .weekly)
        #expect(skipped.isEmpty)
    }

    @Test func repeatedReadsOfOneWindowAreOneReadingAndEarlierWeeksSurvive() async {
        let cache = ExploreChartCache()
        for w in 0..<5 { await cache.store("k", kind: .weeklyChart, tracks: ["a"].map(track), now: monday.addingTimeInterval(Double(w - 5) * 7 * day + 3600), period: .weekly) }
        for i in 0..<25 { await cache.store("k", kind: .weeklyChart, tracks: ["a", "b"].map(track), now: monday.addingTimeInterval(Double(i) * 3600), period: .weekly) }
        let readings = await cache.readings("k")
        #expect(readings.count == 6, "five earlier weeks and one for this week, however often the chart was read")
        // more windows than the limit: the oldest go
        for w in 1...12 { await cache.store("k", kind: .weeklyChart, tracks: ["a"].map(track), now: monday.addingTimeInterval(Double(w) * 7 * day + 3600), period: .weekly) }
        let kept = await cache.readings("k")
        #expect(kept.count == ExploreChartCache.historyLimit && kept.last?.window == ExploreChartPeriod.weekly.window(of: monday) + 12)
    }

    @Test func differentChartsNeverShareHistory() async {
        let cache = ExploreChartCache()
        await cache.store("global-songs", kind: .weeklyChart, tracks: ["a", "b"].map(track), now: monday.addingTimeInterval(-7 * day + 3600), period: .weekly)
        await cache.store("us-songs", kind: .weeklyChart, tracks: ["b", "a"].map(track), now: monday.addingTimeInterval(3600), period: .weekly)
        let m = await cache.movements("us-songs", keys: keys(["b", "a"]), readAt: monday.addingTimeInterval(3600), period: .weekly)
        #expect(m.isEmpty, "the US chart has no earlier reading of its own; the global chart is not one")
        let weekly = ExploreChartCache(), monthly = await weekly.movements("k", keys: [], readAt: monday, period: .monthly)
        #expect(monthly.isEmpty)
    }

    // MARK: failed, empty and partial reads

    @Test func anEmptyOrPartialReadDoesNotReplaceAValidChartOrEnterTheHistory() async {
        let cache = ExploreChartCache()
        await cache.store("k", kind: .dailyRegionalChart, tracks: (1...10).map { track(String($0)) }, now: monday, period: .daily)
        await cache.store("k", kind: .dailyRegionalChart, tracks: [], now: monday.addingTimeInterval(day), period: .daily)
        await cache.store("k", kind: .dailyRegionalChart, tracks: [track("1"), track("2")], now: monday.addingTimeInterval(day), period: .daily)
        let kept = await cache.stored("k")
        let readings = await cache.readings("k")
        #expect(kept?.tracks.count == 10 && readings.count == 1, "the last valid chart and its history stay")
    }

    @Test func aSourceThatFailsAfterAnAnswerLeavesTheStoredChartAndItsHistory() async {
        final class Mode: @unchecked Sendable { let lock = NSLock(); var failing = false }
        let mode = Mode()
        struct Fetcher: ExploreFetching {
            let mode: Mode
            func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
                if mode.lock.withLock({ mode.failing }) { throw MusicError.network("down") }
                return (1...5).map { .track(MusicTrack(id: "s\($0)", providerID: "p", title: "t\($0)", durationMs: 1, artists: [], album: nil, thumbnails: [])) }
            }
            func sourceName(_ id: String) -> String { id }
        }
        let clock = TestClock()
        let cache = ExploreChartCache()
        let orch = ExploreOrchestrator(fetcher: Fetcher(mode: mode), cache: cache, now: { clock.now }, deadline: 1, retryPause: 0)
        let plan = ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: "us", type: .songs), registry: .builtIn())
        guard let first = plan.plans.first else { return }
        _ = await orch.load(plan)
        let key = ExploreOrchestrator.key(for: first)
        let before = await cache.stored(key)?.tracks.count
        clock.advance(by: 3 * day); mode.lock.withLock { mode.failing = true }
        let during = await orch.load(plan)
        let after = await cache.stored(key)?.tracks.count, readings = await cache.readings(key).count
        #expect(before == 5 && after == 5 && readings == 1 && during.primary != nil, "a failed refresh keeps and shows the last valid chart")
    }

    // MARK: identity and presentation

    @Test func aChartHasOneIdentityWhicheverTabOpensIt() {
        let a = ExploreChartID(ExploreSelection(tab: .discover, region: "", type: .songs))
        let b = ExploreChartID(ExploreSelection(tab: .charts, region: "", type: .songs))
        #expect(a == b && a.raw == b.raw)
        #expect(a != ExploreChartID(ExploreSelection(tab: .charts, region: "", type: .albums)))
        #expect(ExploreChartID(ExploreSelection(tab: .charts, region: "us", type: .songs)) != ExploreChartID(ExploreSelection(tab: .charts, region: "", type: .songs)))
        #expect(a != ExploreChartID(ExploreSelection(tab: .charts, region: "", window: .month, type: .songs)))
    }

    @Test func searchAndMovementFiltersHideRowsNeverRenumberAndTheActionsActOnWhatIsShown() {
        var list = ExploreRankedList<MusicBrowseItem>(providerID: "p", title: "t", scope: .region(""), items: ["a", "b", "c", "d"].map(track))
        list.movements = [ExploreItemKey.key(track("b")): .up(2), ExploreItemKey.key(track("d")): .new]
        let searched = ExploreChartPresentation.apply(list, query: "song c", only: .all)
        #expect(searched.rows.map(\.rank) == [3], "the song keeps the place the source gave it")
        let rising = ExploreChartPresentation.apply(list, query: "", only: .rising)
        #expect(rising.rows.map(\.rank) == [2])
        let new = ExploreChartPresentation.apply(list, query: "", only: .new)
        #expect(new.rows.map(\.rank) == [4])
        #expect(ExploreChartPresentation.songs(new).map(\.id) == ["d"], "Play all and the queue actions act on the shown songs only")
        #expect(ExploreChartPresentation.songs(list).count == 4)
        let hidden = ExplorePreferences(hideExplicit: true).apply(list)
        #expect(ExploreChartPresentation.songs(hidden).count == ExploreChartPresentation.songs(list).count - hidden.hiddenByFilters)
        #expect(list.rows.map(\.rank) == [1, 2, 3, 4])
    }

    @Test func aLoadedChartCarriesTheMovementsOfTheEarlierWindow() async {
        struct Fetcher: ExploreFetching {
            func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] { [] }
            func sourceName(_ id: String) -> String { id }
        }
        let now = monday.addingTimeInterval(3600)
        let cache = ExploreChartCache()
        let orch = ExploreOrchestrator(fetcher: Fetcher(), cache: cache, now: { now })
        let plan = ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: "", window: .week, type: .songs), registry: .builtIn())
        guard let first = plan.plans.first else { Issue.record("no source plan for the worldwide songs chart"); return }
        let key = ExploreOrchestrator.key(for: first)
        let kind = ExploreOrchestrator.dataKind(for: first, capabilities: .builtIn())
        let period = ExploreOrchestrator.period(for: first)
        let ids = (1...40).map(String.init)
        var now2 = ids; now2.swapAt(0, 1)
        await cache.store(key, kind: kind, tracks: ids.map(track), now: period.shifted(now, windows: 1), period: period)
        await cache.store(key, kind: kind, tracks: now2.map(track), now: now, period: period)
        let result = await orch.load(plan)
        let movements = result.primary?.movements ?? [:]
        #expect(movements[keys(["2"])[0]] == .up(1) && movements[keys(["1"])[0]] == .down(1) && movements[keys(["3"])[0]] == .same, "the loaded chart carries its movements: \(movements.count)")
    }

    // MARK: persistence, coalescing, stale while revalidate

    @Test func chartsAndTheirReadingsSurviveARestart() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("charts-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let a = ExploreChartCache(file: file)
        await a.store("k", kind: .weeklyChart, tracks: ["a", "b"].map(track), now: monday, period: .weekly)
        await a.writeNow()
        let b = ExploreChartCache(file: file)
        let storedCount = await b.stored("k")?.tracks.count, readingCount = await b.readings("k").count, total = await b.count
        #expect(storedCount == 2 && readingCount == 1 && total == 1)
    }

    @Test func twoAskersOfOneChartShareOneRequest() async {
        final class Count: @unchecked Sendable { let lock = NSLock(); var n = 0 }
        let count = Count()
        struct Fetcher: ExploreFetching {
            let count: Count
            func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
                count.lock.withLock { count.n += 1 }
                try await Task.sleep(nanoseconds: 150_000_000)
                return [.track(MusicTrack(id: "x", providerID: "p", title: "t", durationMs: 1, artists: [], album: nil, thumbnails: []))]
            }
            func sourceName(_ id: String) -> String { id }
        }
        let orch = ExploreOrchestrator(fetcher: Fetcher(count: count), now: { Date() })
        let plan = ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: "us", type: .songs), registry: .builtIn())
        guard let single = plan.plans.first else { return }
        let one = ExplorePlan(selection: plan.selection, plans: [single], unavailable: nil, alternatives: [])
        async let a = orch.load(one); async let b = orch.load(one)
        _ = await (a, b)
        #expect(count.lock.withLock { count.n } == 1)
    }

    @Test func aStoredChartIsShownAtOnceAndReplacedWhenTheNewAnswerArrives() async throws {
        final class Box: @unchecked Sendable { var version = 1; let lock = NSLock(); var refreshed = 0 }
        let box = Box()
        let clock = TestClock()
        struct Fetcher: ExploreFetching {
            let box: Box
            func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] { [.track(MusicTrack(id: "v\(box.lock.withLock { box.version })", providerID: "p", title: "t", durationMs: 1, artists: [], album: nil, thumbnails: []))] }
            func sourceName(_ providerID: String) -> String { providerID }
        }
        let orch = ExploreOrchestrator(fetcher: Fetcher(box: box), now: { clock.now })
        await orch.configure(staleWhileRevalidate: true, onRefreshed: { box.lock.withLock { box.refreshed += 1 } })
        let plan = ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: "us", type: .songs), registry: .builtIn())
        guard !plan.plans.isEmpty else { return }
        _ = await orch.load(plan)
        clock.advance(by: 3 * day)
        box.lock.withLock { box.version = 2 }
        let stale = await orch.load(plan)
        #expect(stale.primary != nil, "the stored answer is shown at once")
        for _ in 0..<250 where box.lock.withLock({ box.refreshed }) == 0 { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(box.lock.withLock { box.refreshed } >= 1, "a request in the background brought the new answer")
    }
}

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock(); private var t = Date(timeIntervalSince1970: 1_799_625_600 + 3600)
    var now: Date { lock.withLock { t } }
    func advance(by s: TimeInterval) { lock.withLock { t = t.addingTimeInterval(s) } }
}
