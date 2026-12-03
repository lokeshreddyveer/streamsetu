import Testing
import Foundation
@testable import REDDY

private final class Clock: @unchecked Sendable {
    private let lock = NSLock(); private var t: Date
    init(_ t: Date = Date(timeIntervalSince1970: 1_800_000_000)) { self.t = t }
    var now: Date { lock.withLock { t } }
    func advance(_ seconds: TimeInterval) { lock.withLock { t = t.addingTimeInterval(seconds) } }
}

private final class FakeFetcher: ExploreFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:], running = 0, peak = 0
    /// Per provider: the rows to give, or nil to fail.
    var answer: @Sendable (ExploreSourcePlan) -> [MusicBrowseItem]? = { _ in nil }
    var delay: TimeInterval = 0

    func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
        lock.withLock { counts[plan.providerID, default: 0] += 1; running += 1; peak = max(peak, running) }
        defer { lock.withLock { running -= 1 } }
        if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
        guard let rows = answer(plan) else { throw MusicError.network("down") }
        return rows
    }
    func sourceName(_ id: String) -> String { "Source " + id }
    func calls(_ id: String) -> Int { lock.withLock { counts[id] ?? 0 } }
    var total: Int { lock.withLock { counts.values.reduce(0, +) } }
    var peakConcurrency: Int { lock.withLock { peak } }
}

@Suite("Explore: asking the sources", .serialized)
struct ExploreOrchestratorTests {
    private let apple = ITunesChartsDiscoveryProvider.id, spotify = ExploreCapabilityRegistry.spotifyEmbedID, jio = JioSaavnDiscoveryProvider.id
    private let registry = ExploreCapabilityRegistry.builtIn(spotifyCountries: ["us", "in"])

    private func tracks(_ prefix: String, _ n: Int, stated: String? = nil, explicit: Set<Int> = []) -> [MusicBrowseItem] { songList(prefix, n, stated: stated, explicit: explicit).map { .track($0) } }
    private func songList(_ prefix: String, _ n: Int, stated: String? = nil, explicit: Set<Int> = []) -> [MusicTrack] {
        (1...n).map { i in
            var t = HomePersona.track("\(prefix)\(i)", "Song \(i)", artist: "Artist \(i)")
            t.explicit = explicit.contains(i)
            if let stated { t.hints = MusicProviderHints(language: stated) }
            return t
        }
    }
    private func plan(_ region: String, _ languages: [String] = [], type: ExploreChartType = .songs, window: ExploreTimeWindow = .week) -> ExplorePlan {
        ExploreResolver.plan(for: ExploreSelection(region: region, languages: languages, window: window, type: type), registry: registry)
    }
    private func make(_ fetcher: FakeFetcher, clock: Clock = Clock(), cache: ExploreChartCache = ExploreChartCache(), deadline: TimeInterval = 5) -> ExploreOrchestrator {
        ExploreOrchestrator(fetcher: fetcher, cache: cache, capabilities: registry, now: { clock.now }, deadline: deadline, observations: ExploreObservations(file: nil, now: { clock.now }), retryPause: 0)
    }

    @Test func theFirstSourceThatAnsweredLeadsAndTheOthersAreSeparateLists() async {
        let f = FakeFetcher(); f.answer = { $0.providerID == self.apple ? self.tracks("a", 5) : self.tracks("s", 3) }
        // The chart's name is written in the app's language, which is one setting for the whole test process: another test that changes it while this one runs gave the chart a Telugu name and the expected name an English one.
        // The language is pinned to English for this test's two readings of the name and put back after.
        let saved = Localized.language.value; Localized.language.value = .en; defer { Localized.language.value = saved }
        let r = await make(f).load(plan("us"))
        #expect(r.primary?.providerID == apple && r.primary?.count == 5 && r.additional.map(\.providerID) == [spotify])
        #expect(r.primary?.rows.map(\.rank) == [1, 2, 3, 4, 5])
        #expect(r.primary?.title == ExploreTitles.titleOfChart(type: .songs, region: "us"), "a country's chart is named by the country")
    }

    @Test func aSourceThatIsDownIsPassedOverAndTheNextOneAnswers() async {
        let f = FakeFetcher(); f.answer = { $0.providerID == self.apple ? nil : self.tracks("s", 4) }
        let r = await make(f).load(plan("us"))
        #expect(r.primary?.providerID == spotify && r.noData == nil)
    }

    @Test func nothingAnsweredIsSaidAsThatAndNothingIsMadeUp() async {
        let f = FakeFetcher()
        let r = await make(f).load(plan("us"))
        #expect(r.primary == nil && r.noData == .sourcesFailed && r.additional.isEmpty)
    }

    // MARK: sharing and keeping

    @Test func askersOfTheSameThingShareOneRequest() async {
        let f = FakeFetcher(); f.delay = 0.3; f.answer = { _ in self.tracks("a", 5) }
        let o = make(f)
        async let a = o.load(plan("us")), b = o.load(plan("us")), c = o.load(plan("us"))
        _ = await (a, b, c)
        #expect(f.calls(apple) == 1 && f.calls(spotify) == 1, "ten askers, one request each source: \(f.calls(apple))")
    }

    @Test func anAnswerIsKeptWhileFreshAndAskedAgainWhenItIsNot() async {
        let f = FakeFetcher(); f.answer = { _ in self.tracks("a", 5) }
        let clock = Clock(), o = make(f, clock: clock)
        _ = await o.load(plan("us"))
        #expect(f.calls(apple) == 1)
        clock.advance(60)
        _ = await o.load(plan("us"))
        #expect(f.calls(apple) == 1, "a minute later: from the store")
        clock.advance(ExploreCachePolicy.window(for: .dailyRegionalChart).upperBound + 1)
        _ = await o.load(plan("us"))
        #expect(f.calls(apple) == 2, "past its window: asked again")
    }

    @Test func aFailureIsNotRepeatedAtOnceAndIsTriedAgainAfterTheWait() async {
        let f = FakeFetcher()
        let clock = Clock(), o = make(f, clock: clock)
        _ = await o.load(plan("us"))
        #expect(f.calls(apple) == 2, "a failing source is asked, and once more at once")
        clock.advance(30)
        _ = await o.load(plan("us"))
        #expect(f.calls(apple) == 2, "half a minute after a failure: not asked")
        clock.advance(ExploreCachePolicy.firstFailureWait)
        _ = await o.load(plan("us"))
        #expect(f.calls(apple) == 4, "after the wait: asked again (and once more)")
    }

    @Test func aStoredCopyIsShownWithItsDateWhenTheSourceIsDown() async {
        let f = FakeFetcher(); f.answer = { _ in self.tracks("a", 5) }
        let clock = Clock(), o = make(f, clock: clock)
        let first = await o.load(plan("us"))
        let stored = first.primary?.asOf
        f.answer = { _ in nil }
        clock.advance(ExploreCachePolicy.window(for: .dailyRegionalChart).upperBound + 10)
        let later = await o.load(plan("us"))
        #expect(later.primary?.count == 5 && later.primary?.asOf == stored, "the old copy, honestly dated")
    }

    @Test func offlineWithNothingStoredSaysOfflineAndOfflineWithACopyShowsIt() async {
        let f = FakeFetcher(); f.answer = { _ in self.tracks("a", 5) }
        let o = make(f)
        let none = await o.load(plan("us"), offline: true)
        #expect(none.primary == nil && none.noData == .offline && f.total == 0, "offline: no request is made")
        _ = await o.load(plan("us"))
        let copy = await o.load(plan("us"), offline: true)
        #expect(copy.primary?.count == 5)
    }

    @Test func aSourceThatDoesNotAnswerInTimeIsLetGo() async {
        let f = FakeFetcher(); f.delay = 5; f.answer = { _ in self.tracks("a", 5) }
        let started = Date()
        let r = await make(f, deadline: 0.3).load(plan("us"))
        #expect(Date().timeIntervalSince(started) < 3, "waited \(Date().timeIntervalSince(started)) s for a source that was let go at 0.3 s")
        #expect(r.primary == nil && r.noData == .sourcesFailed)
    }

    @Test func nomoreThanThreeSourcesAreAskedAtOnce() async {
        let f = FakeFetcher(); f.delay = 0.15; f.answer = { _ in self.tracks("a", 3) }
        let p = ExplorePlan(selection: ExploreSelection(), plans: (0..<8).map { i in
            ExploreSourcePlan(providerID: "p\(i)", region: "", languageMode: .none, type: .songs, window: nil, genre: nil, genreNotApplied: false, limit: 50, scope: .region(""))
        }, unavailable: nil, alternatives: [])
        _ = await make(f).load(p)
        #expect(f.total == 8 && f.peakConcurrency <= ExploreOrchestrator.concurrency && f.peakConcurrency >= 2, "peak \(f.peakConcurrency)")
    }

    // MARK: language and the person's switches

    @Test func aLanguageOverACountryChartKeepsOnlyVerifiedSongsWithTheirChartRanks() async {
        let f = FakeFetcher()
        f.answer = { _ in
            var t = self.songList("a", 10)
            for i in [2, 5, 9] { t[i - 1].hints = MusicProviderHints(language: "Telugu") }
            t[3].hints = MusicProviderHints(language: "Hindi")
            return t.map { .track($0) }
        }
        let r = await make(f).load(plan("us", ["telugu"]))
        let list = r.primary
        #expect(list?.rows.map(\.rank) == [2, 5, 9], "the places they have in the chart, not 1, 2, 3")
        #expect(list?.scope == .verifiedLanguage(language: "telugu", region: "us"))
        #expect(r.unknownLanguage > 0, "the songs with no language are counted, not assumed")
    }

    @Test func aCountryChartWithNoVerifiedSongsIsNotFilledWithAnyoneElsesLanguage() async {
        let f = FakeFetcher(); f.answer = { _ in self.tracks("a", 20) }
        let r = await make(f).load(plan("us", ["telugu"]))
        #expect(r.primary == nil && r.noData == .noVerifiedLanguage && r.unknownLanguage >= 20)
        #expect(!r.alternatives.isEmpty && r.additional.isEmpty)
    }

    @Test func aListMadeForALanguageNeedsNoCheckAndIsNamedBySourceAndLanguage() async {
        let f = FakeFetcher(); f.answer = { $0.providerID == self.jio ? self.tracks("j", 8, stated: "Telugu") : nil }
        let r = await make(f).load(plan("in", ["telugu"]))
        #expect(r.primary?.providerID == jio && r.primary?.scope == .languageCollection("telugu"))
        #expect(r.primary?.title.contains("Source " + jio) == true)
    }

    @Test func hidingExplicitSongsKeepsTheChartsRanks() async {
        let f = FakeFetcher(); f.answer = { _ in self.tracks("a", 8, explicit: [2, 3]) }
        let shown = await make(f).load(plan("us"))
        #expect(shown.primary?.count == 8, "by default they are shown")
        let hidden = await make(f).load(plan("us"), preferences: ExplorePreferences(hideExplicit: true))
        #expect(hidden.primary?.rows.map(\.rank) == [1, 4, 5, 6, 7, 8] && hidden.primary?.hiddenByFilters == 2)
    }

    @Test func playableOnlyAsksTheResolverAndKeepsRanks() async {
        let f = FakeFetcher(); f.answer = { _ in self.tracks("a", 6) }
        let r = await make(f).load(plan("us"), preferences: ExplorePreferences(playableOnly: true), isPlayable: { $0.id != "a2" })
        #expect(r.primary?.rows.map(\.rank) == [1, 3, 4, 5, 6])
    }

    // MARK: keys and kinds

    @Test func theKeyNamesWhatChangesTheAnswerAndNothingElse() {
        let base = plan("us").plans[0]
        let us = ExploreOrchestrator.key(for: base)
        #expect(us != ExploreOrchestrator.key(for: plan("gb").plans[0]), "the country")
        #expect(us != ExploreOrchestrator.key(for: plan("us", type: .albums).plans[0]), "the chart type")
        var checked = plan("us", ["telugu"]).plans.first { $0.providerID == apple }!
        #expect(checked.limit > base.limit, "a language is checked over the deepest list the source gives, not only its first 50")
        checked.limit = base.limit
        #expect(ExploreOrchestrator.key(for: checked) == us, "the language check is applied after: nothing but the depth differs from the plain chart")
        let worldwide = plan("", window: .week).plans.first { $0.window != nil }!, other = plan("", window: .month).plans.first { $0.providerID == worldwide.providerID }!
        #expect(ExploreOrchestrator.key(for: worldwide) != ExploreOrchestrator.key(for: other), "the window")
    }

    @Test func theKindOfDataSetsHowLongItStaysFresh() {
        let jioPlan = plan("in", ["telugu"]).plans.first { $0.providerID == jio }!
        #expect(ExploreOrchestrator.dataKind(for: jioPlan, capabilities: registry) == .editorialCollection)
        #expect(ExploreOrchestrator.dataKind(for: plan("us").plans[0], capabilities: registry) == .dailyRegionalChart)
        let audiusPlan = plan("").plans.first { $0.providerID == AudiusTrendingDiscoveryProvider.id }!
        #expect(ExploreOrchestrator.dataKind(for: audiusPlan, capabilities: registry) == .trendingChart, "Audius defines trending itself")
        let brainzPlan = plan("").plans.first { $0.providerID == ListenBrainzDiscoveryProvider.id }!
        #expect(ExploreOrchestrator.dataKind(for: brainzPlan, capabilities: registry) == .weeklyChart, "a windowed list that is not trending")
    }

    @Test func theStoreIsBounded() async {
        let cache = ExploreChartCache()
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        // an empty answer is never stored (Phase 2.1), so each stored chart holds one entry
        let one: [MusicBrowseItem] = [.track(MusicTrack(id: "x", providerID: "p", title: "t", durationMs: 1, artists: [], album: nil, thumbnails: []))]
        for i in 0..<(ExploreChartCache.limit + 20) { await cache.store("k\(i)", kind: .dailyRegionalChart, tracks: one, now: t.addingTimeInterval(Double(i))) }
        #expect(await cache.count == ExploreChartCache.limit)
        let oldest = await cache.stored("k0"), newest = await cache.stored("k\(ExploreChartCache.limit + 19)")
        #expect(oldest == nil && newest != nil, "the oldest go first")
    }
}

@Suite("Explore: what the page says")
struct ExploreTitlesTests {
    @Test func aCountryChartIsNamedByTheCountryAndNeverByALanguage() {
        let us = ExploreTitles.titleOfChart(type: .songs, region: "us"), world = ExploreTitles.titleOfChart(type: .songs, region: "")
        #expect(us.contains(MusicDiscoveryRegion.name("us")) && world.lowercased().contains("worldwide"))
        #expect(ExploreTitles.titleOfChart(type: .artists, region: "in").contains("Artists on the charts"), "item 3: derived from a chart, not a ranking of artists")
    }

    @Test func everyReasonForNothingHasItsOwnPlainSentence() {
        let s = ExploreSelection(region: "us", languages: ["telugu"])
        let reasons: [ExploreNoDataReason] = [.noSourceForType, .noSourceForRegion, .noVerifiedLanguage, .sourcesFailed, .offline]
        let texts = reasons.map { ExploreTitles.message(for: $0, selection: s) }
        #expect(Set(texts).count == reasons.count && texts.allSatisfy { !$0.isEmpty })
        #expect(texts[2].contains(MusicLanguage(rawValue: "telugu")!.displayName) && texts[2].contains(MusicDiscoveryRegion.name("us")))
    }

    @Test func eachAlternativeSaysWhatPressingItWillDo() {
        let telugu = ExploreSelection(region: "", languages: ["telugu"])
        #expect(ExploreTitles.title(for: ExploreAlternative(kind: .sameLanguagesWorldwide, selection: telugu)).contains(MusicLanguage(rawValue: "telugu")!.displayName))
        #expect(ExploreTitles.title(for: ExploreAlternative(kind: .sameRegionAllLanguages, selection: ExploreSelection(region: "us"))).contains(MusicDiscoveryRegion.name("us")))
        #expect(ExploreTitles.title(for: ExploreAlternative(kind: .worldwideAllLanguages, selection: ExploreSelection())).lowercased().contains("worldwide"))
    }
}
