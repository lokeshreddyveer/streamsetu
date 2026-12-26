import Testing
import Foundation
@testable import REDDY

private final class Clock: @unchecked Sendable {
    private let lock = NSLock(); private var t = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { t } }
    func advance(_ s: TimeInterval) { lock.withLock { t = t.addingTimeInterval(s) } }
}

/// One test for each problem the independent review found, so none of them can come back unnoticed.
@Suite("Explore: review fixes", .serialized)
struct ExploreReviewFixesTests {
    /// Waits up to ten seconds for what a loading page will show, so a loaded machine is not mistaken for a wrong page.
    @MainActor static func waitFor(_ condition: () -> Bool) async {
        let end = Date().addingTimeInterval(10)
        while Date() < end, !condition() { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    // 1. opening Charts after the choice was changed on another tab shows the new choice, not the old chart
    @MainActor @Test func chartsOpenedAfterAChoiceOnAnotherTabShowTheNewChoice() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rf-\(UUID().uuidString)", isDirectory: true)
        let suite = "rf.\(UUID().uuidString)"; let defaults = UserDefaults.test(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        defaults.set("us", forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        hub.registry.setEnabled(true, id: ITunesChartsDiscoveryProvider.id)
        let model = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults), fetcher: StubFetcher(songs: 12), retryPause: 0)
        model.choose(tab: .charts)
        await Self.waitFor { model.chart.result?.primary?.scope == .region("us") }
        #expect(model.chart.result?.primary?.scope == .region("us"))
        model.choose(tab: .worldwide)
        model.push(.country("jp"))           // a country's page on Worldwide sets only its own context
        model.choose(tab: .charts)
        #expect(model.selection.region == "us", "Charts keeps its own country: the page opened on Worldwide did not change it")
        model.choose(region: "jp")
        await Self.waitFor { model.chart.result?.primary?.scope == .region("jp") }
        #expect(model.chart.result?.primary?.scope == .region("jp"), "choosing the country on Charts shows that country's chart")
    }

    // 7. a genre that nothing can cut the new choice to is dropped, not left with no control to clear it
    @MainActor @Test func aGenreIsDroppedWhenTheNewTypeHasNoSourceThatCutsToIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rf-\(UUID().uuidString)", isDirectory: true)
        let suite = "rf.\(UUID().uuidString)"; let defaults = UserDefaults.test(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        defaults.set("us", forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        hub.registry.setEnabled(true, id: ITunesChartsDiscoveryProvider.id)
        let model = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults), fetcher: StubFetcher(), retryPause: 0)
        model.choose(genre: "deezer:132")
        #expect(model.selection.genre == "deezer:132", "Deezer cuts songs to a genre")
        model.choose(type: .artists)
        #expect(model.selection.genre == nil, "no source cuts an artists chart to a genre: the genre is dropped")
    }

    // 2. learned tables are fresh only when they were learned
    @Test func aFailedLearningAttemptDoesNotMakeTheTablesFreshForAWeek() async {
        let down = MusicHTTP(transport: ScriptedHTTP { _ in (503, Data()) })
        let old = ExploreLearnedTables(deezerCharts: [:], youTubeCountries: [], updated: .distantPast)
        let after = await ExploreLearning.refresh(old: old, http: down, youTubeCountries: nil)
        #expect(after.updated == .distantPast && after.isEmpty, "offline on first launch: tried again next time, not in a week")
        let up = MusicHTTP(transport: ScriptedHTTP { url in
            if url.path == "/genre" { return (200, Data(#"{"data":[{"id":0,"name":"All"},{"id":132,"name":"Pop"}]}"#.utf8)) }
            if url.host == "api.deezer.com" { return (200, Data(#"{"data":[{"id":1,"title":"Top France"}]}"#.utf8)) }
            return (200, Data(#"{"34":{"name":"Music","subgenres":{"1":{"name":"G"}}}}"#.utf8))
        })
        let ok = await ExploreLearning.refresh(old: old, http: up, youTubeCountries: nil)
        #expect(ok.updated > .distantPast && !ok.deezerCharts.isEmpty && !ok.deezerGenres.isEmpty)
    }

    // 3. local "not ready" conditions are transient, never a 14-day "unsupported"
    @Test func aTableThatIsNotLearnedYetIsNotASourceSayingNo() async {
        let fetcher = ExploreLiveFetcher(learned: { .empty }, youTube: { nil })
        let deezer = ExploreSourcePlan(providerID: DeezerDiscoveryProvider.id, region: "fr", languageMode: .none, type: .songs, window: nil, genre: nil, genreNotApplied: false, limit: 100, scope: .region("fr"))
        let yt = ExploreSourcePlan(providerID: ExploreCapabilityRegistry.youTubeChartsID, region: "fr", languageMode: .none, type: .artists, window: nil, genre: nil, genreNotApplied: false, limit: 40, scope: .region("fr"))
        for plan in [deezer, yt] {
            do { _ = try await fetcher.rows(for: plan); Issue.record("should have thrown") }
            catch { #expect(ExploreFailureKind.classify(error) == .transient, "\(plan.providerID): not ready is not 'not served'") }
        }
    }

    // 4. a failed or cancelled identity lookup does not block the song for a week
    @Test func aFailedIdentityLookupIsTriedAgainAfterAMinuteNotAWeek() async {
        let clock = Clock()
        let down = ScriptedTransport { _, _ in throw MusicError.network("down") }
        let v = ExploreLanguageVerifier(transport: ScriptedLanguages.transport(), identity: ExploreDeezerIdentity(transport: down), file: nil, now: { clock.now })
        var t = MusicTrack(id: "x", providerID: "p", title: "Song", durationMs: 0, artists: [MusicArtistRef(id: "", name: "Artist")])
        t.isrc = nil
        await v.verify([t])
        let waiting = await v.unchecked([t])
        #expect(waiting.isEmpty, "left alone for a minute")
        clock.advance(ExploreLanguageVerifier.failureWait + 1)
        let again = await v.unchecked([t])
        #expect(again.count == 1, "then asked again, not a week later")
    }

    @Test func aSearchThatFindsNoExactMatchIsAnAnswerAndIsNotAskedAgainSoSoon() async {
        let clock = Clock()
        let none = ScriptedTransport { _, _ in Data(#"{"data":[]}"#.utf8) }
        let v = ExploreLanguageVerifier(transport: ScriptedLanguages.transport(), identity: ExploreDeezerIdentity(transport: none), file: nil, now: { clock.now })
        let t = MusicTrack(id: "x", providerID: "p", title: "Song", durationMs: 0, artists: [MusicArtistRef(id: "", name: "Artist")])
        await v.verify([t])
        clock.advance(ExploreLanguageVerifier.failureWait + 1)
        let still = await v.unchecked([t])
        #expect(still.isEmpty, "Deezer was asked and has no exact match: that stays known for days")
    }

    // 5. a search that could not run is never a definite miss, even when an older miss is on record
    @Test func anExpiredMissDoesNotMakeAnOfflineSearchDefinite() async {
        let clock = Clock()
        let audio = FakeAudio { _ in [] }
        let providers = ProviderBox([audio])
        let store = MusicCanonicalStore(file: FileManager.default.temporaryDirectory.appendingPathComponent("rf-\(UUID().uuidString)/s.json"), now: { clock.now })
        let matcher = MusicCatalogMatcher(store: store, environment: .init(audio: { providers.list }, catalogue: { [] }), now: { clock.now })
        let t = MusicTrack(id: "1", providerID: "discover-itunes-charts", title: "Song", durationMs: 0, artists: [MusicArtistRef(id: "a", name: "Artist")])
        #expect(await matcher.twin(for: t) == nil)
        #expect(await matcher.missIsDefinite(for: t), "a search ran and found nothing")
        clock.advance(MusicCanonicalStore.unmatchedTTL + 60)
        providers.list = []                          // the audio sources went away
        #expect(await matcher.twin(for: t) == nil)
        #expect(await matcher.missIsDefinite(for: t) == false, "nothing could be searched this time: not a fact about the song, whatever the old record says")
    }

    // 6. one predicate for "definitive"; a source that said no still gives its stored copy
    @Test func aSourceThatSaysNoIsNotAskedTwiceInOneLoad() async {
        final class Counter: @unchecked Sendable { let l = NSLock(); var n = 0 }
        let c = Counter()
        await #expect(throws: MusicError.self) { try await ExploreOrchestrator.once(more: 0) { c.l.withLock { c.n += 1 }; throw MusicError.unsupported("x") } as Int }
        #expect(c.n == 1, "an 'unsupported' answer is definitive and is not retried")
        let d = Counter()
        await #expect(throws: MusicError.self) { try await ExploreOrchestrator.once(more: 0) { d.l.withLock { d.n += 1 }; throw MusicError.network("x") } as Int }
        #expect(d.n == 2, "a failure that may pass is retried once")
    }

    @Test func aSourceMarkedUnsupportedStillShowsItsStoredCopy() async {
        final class Flaky: ExploreFetching, @unchecked Sendable {
            let l = NSLock(); var fail = false
            func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
                if l.withLock({ fail }) { throw MusicError.notFound }
                return (0..<5).map { .track(MusicTrack(id: "\($0)", providerID: plan.providerID, title: "S\($0)", durationMs: 0, artists: [MusicArtistRef(id: "a", name: "A")])) }
            }
            func sourceName(_ providerID: String) -> String { providerID }
        }
        let clock = Clock(), f = Flaky()
        let o = ExploreOrchestrator(fetcher: f, capabilities: .builtIn(spotifyCountries: []), now: { clock.now }, observations: ExploreObservations(file: nil, now: { clock.now }), retryPause: 0)
        let plan = ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: "us"), registry: .builtIn(spotifyCountries: []))
        _ = await o.load(plan)
        f.l.withLock { f.fail = true }
        clock.advance(2 * 86_400)
        _ = await o.load(plan)                       // asked, said no: marked unsupported
        clock.advance(120)
        let again = await o.load(plan)               // skipped: the saved list is shown
        #expect(again.primary?.count == 5, "the saved chart is shown, not an empty page")
    }

    // 8. two lists of one source never share an id
    @Test func twoListsOfOneSourceHaveDifferentIds() {
        let a = ExploreRankedList<MusicBrowseItem>(providerID: "p", title: "A", scope: .languageCollection("hindi"), items: [], asOf: Date())
        let b = ExploreRankedList<MusicBrowseItem>(providerID: "p", title: "B", scope: .verifiedLanguage(language: "tamil", region: "in"), items: [], asOf: Date())
        #expect(ExploreResultView.blockID("chart", a) != ExploreResultView.blockID("chart", b))
    }

    // 9. releases use every chosen language
    @Test func releasesAreSearchedForEveryChosenLanguage() async throws {
        let q = ExploreReleases.query(languagesISO3: ["tel", "tam"], region: "in", from: Date(timeIntervalSince1970: 1_700_000_000), to: Date(timeIntervalSince1970: 1_702_000_000))
        #expect(q.contains("lang:tel") && q.contains("lang:tam") && q.contains(" OR ") && q.contains("country:IN"))
        let t = ScriptedTransport { url, _ in
            if url.host == "musicbrainz.org" { return Data(#"{"releases":[{"id":"r1","title":"T","date":"2026-11-01","release-group":{"id":"g"},"artist-credit":[{"name":"A"}]}]}"#.utf8) }
            return Data(#"{"images":[{"front":true}]}"#.utf8)
        }
        let albums = try await ExploreReleases.search(languages: [MusicLanguage(rawValue: "telugu")!, MusicLanguage(rawValue: "tamil")!], region: "", transport: t)
        #expect(albums.count == 1)
    }
}

private final class ProviderBox: @unchecked Sendable {
    private let l = NSLock(); private var items: [any MusicAudioProvider]
    init(_ i: [any MusicAudioProvider]) { items = i }
    var list: [any MusicAudioProvider] { get { l.withLock { items } } set { l.withLock { items = newValue } } }
}

private struct FakeAudio: MusicAudioProvider {
    var info = MusicProviderInfo(id: "youtube-music", name: "yt", summary: "")
    var capabilities: MusicCapabilities { [.audio] }
    var answer: @Sendable (MusicTrack) -> [MusicAudioSource]
    func sources(for track: MusicTrack) async throws -> [MusicAudioSource] { answer(track) }
    func streams(for source: MusicAudioSource) async throws -> [MusicStream] { [] }
}
