import Testing
import Foundation
@testable import REDDY

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock(); private var t = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { t } }
    func advance(_ s: TimeInterval) { lock.withLock { t = t.addingTimeInterval(s) } }
}

private func song(_ i: Int, isrc: Bool = true) -> MusicTrack {
    var t = MusicTrack(id: "s\(i)", providerID: "p", title: "Song \(i)", durationMs: 0, artists: [MusicArtistRef(id: "a", name: "Artist \(i)")])
    if isrc { t.isrc = StubFetcher.isrc(i) }
    return t
}

@Suite("Explore: verified recording language (level 1 and 2)", .serialized)
struct ExploreVerifierTests {
    private func verifier(_ transport: ScriptedTransport, clock: TestClock = TestClock(), file: URL? = nil, allowed: @escaping @Sendable () -> Bool = { true }, identity: ExploreDeezerIdentity? = nil) -> ExploreLanguageVerifier {
        ExploreLanguageVerifier(transport: transport, identity: identity, file: file, allowed: allowed, now: { clock.now })
    }

    @Test func eachKindOfAnswerBecomesItsOwnEvidence() async {
        let v = verifier(ScriptedLanguages.transport())
        let tracks = (0..<8).map { song($0) }
        await v.verify(tracks)
        let ev = await v.evidence(for: tracks)
        func kind(_ i: Int) -> ExploreRecordingLanguageKind? { ev[tracks[i].uid]?.kind }
        #expect(kind(0) == .languages && ev[tracks[0].uid]?.languages == ["tel"])
        #expect(kind(1) == .languages && ev[tracks[1].uid]?.languages == ["kor"])
        #expect(kind(2) == .languages && ev[tracks[2].uid]?.languages == ["eng", "spa"])
        #expect(kind(3) == .noWork && kind(4) == .instrumental && kind(5) == .multilingual)
        #expect(kind(6) == .undetermined && !(ev[tracks[6].uid]?.conflicts.isEmpty ?? true), "works that disagree: kept, not classified")
        #expect(kind(7) == .noRecording, "a recording MusicBrainz does not know is an answer, not an error")
    }

    @Test func oneRequestPerRecordingHoweverManyAsk() async {
        let transport = ScriptedLanguages.transport(delay: 30_000_000)
        let v = verifier(transport)
        let tracks = (0..<6).map { song($0) }
        await withTaskGroup(of: Void.self) { g in for _ in 0..<5 { g.addTask { await v.verify(tracks) } } }
        #expect(transport.count == 6, "six recordings, five askers: \(transport.count) requests")
        await v.verify(tracks)
        #expect(transport.count == 6, "a second look at what is known asks nothing")
    }

    @Test func nothingIsAskedWhileTheAppMayNotEnrich() async {
        let transport = ScriptedLanguages.transport()
        let v = verifier(transport, allowed: { false })
        await v.verify((0..<5).map { song($0) })
        #expect(transport.count == 0)
    }

    @Test func aCancelledCheckStopsAtOnce() async {
        let transport = ScriptedLanguages.transport(delay: 12_000_000)
        let v = verifier(transport)
        let task = Task { await v.verify((0..<60).map { song($0) }) }
        try? await Task.sleep(nanoseconds: 60_000_000)
        task.cancel()
        await task.value
        let asked = transport.count
        #expect(asked > 0 && asked < 20, "stopped part-way (\(asked) of 60)")
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(transport.count == asked, "nothing more is asked after the stop")
    }

    @Test func evidenceIsReusedFromTheFileAndAnOlderVersionIsIgnored() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("verifier-\(UUID().uuidString)/e.json")
        let clock = TestClock()
        let first = ScriptedLanguages.transport()
        let a = verifier(first, clock: clock, file: file)
        let tracks = (0..<3).map { song($0) }
        await a.verify(tracks)
        let second = ScriptedLanguages.transport()
        let b = verifier(second, clock: clock, file: file)
        await b.verify(tracks)
        #expect(first.count == 3 && second.count == 0, "kept on disk with its source and date")
        // an older version of the evidence is not trusted
        var stored = try JSONDecoder().decode([String: ExploreRecordingEvidence].self, from: Data(contentsOf: file))
        for k in stored.keys { stored[k]?.sourceVersion = ExploreRecordingEvidence.currentVersion - 1 }
        try JSONEncoder().encode(stored).write(to: file)
        let third = ScriptedLanguages.transport()
        await verifier(third, clock: clock, file: file).verify(tracks)
        #expect(third.count == 3, "records of an older reading are asked again")
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    @Test func aFirmAnswerOutlivesAThinOne() async {
        let clock = TestClock()
        let v = verifier(ScriptedLanguages.transport(), clock: clock)
        let tracks = [song(0), song(3)]   // Telugu; no work yet
        await v.verify(tracks)
        clock.advance(20 * 86_400)
        let ev = await v.evidence(for: tracks)
        #expect(ev[tracks[0].uid] != nil, "a named language is believed for months")
        #expect(ev[tracks[1].uid] == nil, "'no work yet' is asked again after two weeks: MusicBrainz is edited every day")
        clock.advance(200 * 86_400)
        let gone = await v.evidence(for: [tracks[0]])
        #expect(gone.isEmpty)
    }

    @Test func aCorrectionDropsTheEvidenceAndTheNextCheckAsksAgain() async {
        let transport = ScriptedLanguages.transport()
        let v = verifier(transport)
        let t = song(1)
        await v.verify([t]); #expect(transport.count == 1)
        await v.invalidate(track: t)
        let after = await v.evidence(for: [t])
        #expect(after.isEmpty)
        await v.verify([t]); #expect(transport.count == 2)
    }

    @Test func aServerThatFailsIsNotRememberedAsAnAnswerAndIsLeftAloneForAWhile() async {
        let clock = TestClock()
        let transport = ScriptedTransport { _, _ in throw MusicError.network("503") }
        let v = verifier(transport, clock: clock)
        let t = song(0)
        await v.verify([t])
        let known = await v.evidence(for: [t]), waiting = await v.unchecked([t])
        #expect(known.isEmpty, "a failure is not evidence")
        #expect(waiting.isEmpty, "left alone for a minute so a slow server is not hammered")
        let after = transport.count
        clock.advance(ExploreLanguageVerifier.failureWait + 1)
        let again = await v.unchecked([t])
        #expect(again.count == 1, "then tried again")
        #expect(after == 2, "one retry inside the same check, nothing more")
    }

    @Test func aSongWithNoCodeIsLookedUpByExactTitleAndArtistOnlyAndNeverGuessed() async {
        let search = ScriptedTransport { url, query in
            if url.path.hasSuffix("/search/track") {
                let q = query["q"] ?? ""
                if q.contains("Song 1") { return Data(#"{"data":[{"id":55,"title":"Song 1","artist":{"name":"Artist 1"}}]}"#.utf8) }
                return Data(#"{"data":[{"id":56,"title":"Song 2 (Live)","artist":{"name":"Someone Else"}}]}"#.utf8)
            }
            if url.path.hasSuffix("/track/55") { return Data(#"{"isrc":"\#(StubFetcher.isrc(1))"}"#.utf8) }
            throw MusicError.notFound
        }
        let mb = ScriptedLanguages.transport()
        let v = verifier(mb, identity: ExploreDeezerIdentity(transport: search))
        let exact = song(1, isrc: false), near = song(2, isrc: false)
        await v.verify([exact, near])
        let ev = await v.evidence(for: [exact, near])
        #expect(ev[exact.uid]?.languages == ["kor"], "the exact match found its code and so its language")
        #expect(ev[near.uid] == nil && mb.count == 1, "a near match is not accepted: no code is better than the wrong one")
    }

    // MARK: through the orchestrator

    private func orchestrator(_ verifier: ExploreLanguageVerifier, fetcher: any ExploreFetching = StubFetcher(), clock: TestClock = TestClock()) -> ExploreOrchestrator {
        ExploreOrchestrator(fetcher: fetcher, capabilities: .builtIn(spotifyCountries: ["us"]), now: { clock.now }, observations: ExploreObservations(file: nil, now: { clock.now }), verifier: verifier, retryPause: 0)
    }

    private func koreanPlan() -> ExplorePlan { ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: "us", languages: ["korean"]), registry: .builtIn(spotifyCountries: ["us"])) }

    @Test func aCheckedChartKeepsTheSourcesRanksAndOnlyVerifiedSongsOfTheLanguage() async {
        let v = verifier(ScriptedLanguages.transport())
        let o = orchestrator(v)
        let plan = koreanPlan()
        let first = await o.load(plan)
        #expect(first.primary == nil && first.pendingCheck > 0 && first.noData == .noVerifiedLanguage, "nothing is known yet: said as 'still checking', not shown as songs")
        for p in plan.plans { if case .verifyRows = p.languageMode { await v.verify(await o.unchecked(p)) } }
        let done = await o.load(plan)
        #expect(done.pendingCheck == 0)
        let ranks = done.primary?.rows.map(\.rank) ?? []
        #expect(ranks == [2, 10, 18], "songs 1, 9 and 17 are Korean (every eighth from the second); each keeps its place in the chart: \(ranks)")
        #expect(done.languageNotes.instrumental == 3 && done.languageNotes.multilingual == 3, "instrumental and several-language songs are counted apart, not as Korean")
        #expect(done.languageNotes.other > 0 && done.unknownLanguage > 0, "other languages and unknown songs are counted, never added")
        #expect(done.primary?.scope == .verifiedLanguage(language: "korean", region: "us"))
    }

    @Test func aWorksTwoLanguagesAnswerBothLanguagesChoices() async {
        let v = verifier(ScriptedLanguages.transport())
        let o = orchestrator(v)
        for lang in ["english", "spanish"] {
            let plan = ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: "us", languages: [lang]), registry: .builtIn(spotifyCountries: ["us"]))
            for p in plan.plans { if case .verifyRows = p.languageMode { await v.verify(await o.unchecked(p)) } }
            let r = await o.load(plan)
            #expect((r.primary?.rows.map(\.rank) ?? []).contains(3), "\(lang): song 2 is sung in both and keeps rank 3")
        }
    }

    @Test func aSourceThatSaidNoIsNotAskedAgainUntilItsRecheckDate() async {
        let clock = TestClock()
        let fetcher = CountingNotFound()
        let o = orchestrator(verifier(ScriptedLanguages.transport()), fetcher: fetcher, clock: clock)
        let plan = ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: "us"), registry: .builtIn(spotifyCountries: ["us"]))
        _ = await o.load(plan)
        let first = fetcher.count
        #expect(first > 0)
        clock.advance(ExploreCachePolicy.firstFailureWait + 1)
        _ = await o.load(plan)
        #expect(fetcher.count == first, "the sources said they have none: not asked again for days")
        clock.advance(15 * 86_400)
        _ = await o.load(plan)
        #expect(fetcher.count > first, "after the recheck date it is asked again")
    }

    // MARK: the observation store

    @Test func observationsKeepWhatWasSeenAndTellNoFromDown() async {
        let clock = TestClock()
        let store = ExploreObservations(file: nil, now: { clock.now })
        let key = "p|us|songs|||"
        let s0 = await store.support(key)
        #expect(s0 == .unverified)
        await store.recordFailure(key, kind: .transient)
        let s1 = await store.support(key), skip1 = await store.shouldSkip(key)
        #expect(s1 == .temporarilyUnavailable && !skip1, "being down says nothing about having the list")
        await store.recordSuccess(key)
        await store.recordFailure(key, kind: .transient)
        let s2 = await store.support(key)
        #expect(s2 == .supported, "a source that has answered stays supported through a bad moment")
        await store.recordFailure(key, kind: .empty)
        let s3 = await store.support(key)
        #expect(s3 == .supported || s3 == .temporarilyUnavailable, "an empty list from a source that has answered is a bad moment, not a missing list")
        let never = "q|zz|songs|||"
        await store.recordFailure(never, kind: .definitive)
        let n1 = await store.support(never), skipN = await store.shouldSkip(never)
        #expect(n1 == .unsupported && skipN)
        clock.advance(15 * 86_400)
        let n2 = await store.support(never)
        #expect(n2 == .unverified, "a definite no is believed for two weeks")
    }

    @Test func observationsSurviveARestart() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("obs-\(UUID().uuidString)/o.json")
        let a = ExploreObservations(file: file)
        await a.recordSuccess("k1"); await a.recordFailure("k2", kind: .definitive)
        let b = ExploreObservations(file: file)
        let k1 = await b.support("k1"), k2 = await b.support("k2")
        #expect(k1 == .supported && k2 == .unsupported)
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }
}

private final class CountingNotFound: ExploreFetching, @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    var count: Int { lock.withLock { n } }
    func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] { lock.withLock { n += 1 }; throw MusicError.notFound }
    func sourceName(_ providerID: String) -> String { providerID }
}
