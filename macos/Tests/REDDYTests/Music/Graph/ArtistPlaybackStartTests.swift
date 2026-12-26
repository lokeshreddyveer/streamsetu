import Testing
import Foundation
@testable import REDDY

// Play and Shuffle on a person's page start from the first playable recording and let the rest of the list follow while it plays. They never wait for every recording of the list to
// be looked up (each is a provider request that can take seconds), never ignore a press, and a newer press never lets an older one start over it.

private final class Lookups: @unchecked Sendable {
    private let lock = NSLock()
    private var started: [String] = []
    func note(_ id: String) { lock.withLock { started.append(id) } }
    var all: [String] { lock.withLock { started } }
}

private struct SlowProvider: MusicMetadataProvider {
    static let id = "slowfake"
    var info = MusicProviderInfo(id: SlowProvider.id, name: "Slow fake", summary: "Fixture")
    var capabilities: MusicCapabilities { [.tracks, .artists] }
    /// Seconds each track id takes to answer; ids in `missing` answer with an error.
    var delays: [String: Double] = [:]
    var missing: Set<String> = []
    var topTracks: [MusicTrack] = []
    var topTracksDelay: Double = 0
    /// Artists the provider finds by name.
    var artistHits: [MusicArtist] = []
    /// What each artist id is known for, when it differs from `topTracks`.
    var topTracksByArtist: [String: [MusicTrack]] = [:]
    var lookups = Lookups()

    func track(id: String) async throws -> MusicTrack {
        lookups.note(id)
        if let d = delays[id], d > 0 { try await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000)) }
        if missing.contains(id) { throw MusicError.unsupported("no such track") }
        return MusicTrack(id: id, providerID: SlowProvider.id, title: "Song " + id, durationMs: 200_000, artists: [MusicArtistRef(id: "", name: "Fixture Artist")])
    }
    func searchArtists(_ query: String, page: MusicPagination?) async throws -> MusicPage<MusicArtist> { MusicPage(items: artistHits) }
    func artistTopTracks(id: String) async throws -> [MusicTrack] {
        if topTracksDelay > 0 { try await Task.sleep(nanoseconds: UInt64(topTracksDelay * 1_000_000_000)) }
        return topTracksByArtist[id] ?? topTracks
    }
}

@MainActor private struct Rig {
    let hub: MusicHub
    let graph = MusicInMemoryGraph()
    let root: URL
    let suite: String

    init(_ provider: SlowProvider) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("artist-play-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suite = "artistplay.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults.test(suiteName: suite))
        hub = MusicHub(directory: root, defaults: defaults)
        for p in hub.registry.all { hub.registry.setEnabled(false, id: p.id, reason: .setup) }
        hub.registry.register(provider)
        hub.registry.setEnabled(true, id: SlowProvider.id, reason: .setup)
        hub.library.settings.consentDone = true
        // A player restores the queue its predecessor saved in the shared throwaway folder: every test starts from an empty one.
        hub.player.stopAndClear()
    }

    func cleanup() { UserDefaults.test(suiteName: suite)?.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }

    /// A recording in the graph whose provider id is `SlowProvider:<tid>`.
    func recording(_ tid: String) async throws -> MusicEntityID {
        try await graph.upsert(MusicEntityDraft(kind: .recording, name: "Song " + tid, externalIDs: [ExternalID(.provider, SlowProvider.id + ":" + tid)])).id
    }
    func recordings(_ n: Int) async throws -> [MusicEntityID] { var out: [MusicEntityID] = []; for i in 0..<n { out.append(try await recording("t\(i)")) }; return out }
    func person(withProviderArtist aid: String) async throws -> MusicEntityID {
        try await graph.upsert(MusicEntityDraft(kind: .person, name: "Fixture Artist", externalIDs: [ExternalID(.provider, SlowProvider.id + ":" + aid)])).id
    }
    /// Recordings the graph credits to the person (what confirms a provider artist of the same name).
    func credit(_ person: MusicEntityID, titles: [String]) async throws {
        for t in titles {
            let r = try await graph.upsert(MusicEntityDraft(kind: .recording, name: t)).id
            _ = try await graph.addEdge(MusicEdge(subject: r, predicate: .performedBy, object: person, qualifier: "", attributes: [:], creditLevel: .unknown, order: nil),
                                        provenance: MusicProvenance(source: .musicbrainz, license: .cc0, evidence: [MusicProvenance.statedToken]))
        }
    }
    func playback(for person: MusicEntityID) -> MusicPersonPlayback { MusicPersonPlayback(hub: hub, person: person, graph: graph) }

    /// Seconds until one of this fixture's songs is the current song, polling every 10 ms (nil when none started within `limit`), with what was current and whether shuffle was on at that moment.
    /// The fixture has no audio source, so the player moves on from a song it cannot stream a moment later; what counts is the moment playback was handed that song.
    func firstStart(limit: Double = 5) async -> (seconds: Double, uid: String, shuffle: Bool)? {
        let t0 = Date()
        while Date().timeIntervalSince(t0) < limit {
            if let uid = hub.player.current?.uid, uid.hasPrefix(SlowProvider.id + ":") { return (Date().timeIntervalSince(t0), uid, hub.player.shuffle) }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        return nil
    }
    func waitUntil(limit: Double = 10, _ cond: () -> Bool) async -> Bool {
        let t0 = Date()
        while Date().timeIntervalSince(t0) < limit { if cond() { return true }; try? await Task.sleep(nanoseconds: 10_000_000) }
        return cond()
    }
}

/// The player saves its queue and failure log in the app's Music folder; a test process is isolated automatically (`TestIsolation`), so that folder is a throwaway one however the tests are started.
@MainActor @Suite(.serialized) struct ArtistPlaybackStartTests {
    private func slowTail(_ n: Int, head: Double = 0.02, tail: Double = 1.5) -> [String: Double] {
        var d: [String: Double] = [:]
        for i in 0..<n { d["t\(i)"] = i == 0 ? head : tail }
        return d
    }

    @Test func playStartsFromTheFirstRecordingWithoutWaitingForTheSlowOnes() async throws {
        var p = SlowProvider(); p.delays = slowTail(10)
        let rig = try Rig(p); defer { rig.cleanup() }
        let ids = try await rig.recordings(10)
        let pb = rig.playback(for: try await rig.person(withProviderArtist: "a1"))
        let press = Task { await pb.play(.songs(ids), shuffle: false) }
        let start = try #require(await rig.firstStart())
        #expect(start.seconds < 1.0, "the first recording answers in 20 ms; playback must not wait for the 1.5 s ones (started after \(start.seconds) s)")
        #expect(start.uid == "slowfake:t0")
        #expect(!pb.busy, "the button is usable again as soon as playback has started")
        await press.value
        #expect(rig.hub.player.queue.count == 10, "the rest of the list follows while it plays")
        #expect(Set(rig.hub.player.queue.map(\.uid)).count == 10, "no recording is queued twice")
    }

    @Test func shuffleStartsWithoutWaitingAndKeepsEveryRecordingInTheQueue() async throws {
        var p = SlowProvider(); p.delays = slowTail(10, head: 0.02, tail: 0.02)
        p.delays["t9"] = 1.5
        let rig = try Rig(p); defer { rig.cleanup() }
        let ids = try await rig.recordings(10)
        let pb = rig.playback(for: try await rig.person(withProviderArtist: "a1"))
        let press = Task { await pb.play(.songs(ids), shuffle: true) }
        let start = try #require(await rig.firstStart())
        #expect(start.seconds < 1.4, "Shuffle starts from the recordings that answered, not after the slowest one (\(start.seconds) s)")
        #expect(start.shuffle, "Shuffle Play turns the player's shuffle mode on")
        await press.value
        #expect(Set(rig.hub.player.queue.map(\.uid)) == Set((0..<10).map { "slowfake:t\($0)" }), "the whole set is in the queue")
    }

    @Test func aRecordingWithNoPlayableFormIsSkippedAndTheNextOneStarts() async throws {
        var p = SlowProvider(); p.missing = ["t0", "t1"]
        let rig = try Rig(p); defer { rig.cleanup() }
        let ids = try await rig.recordings(5)
        let pb = rig.playback(for: try await rig.person(withProviderArtist: "a1"))
        await pb.play(.songs(ids), shuffle: false)
        #expect(rig.hub.player.queue.map(\.uid) == ["slowfake:t2", "slowfake:t3", "slowfake:t4"], "t0 and t1 have no playable form and are left out")
    }

    @Test func whenNoRecordingCanBePlayedItSaysSoAndStartsNothing() async throws {
        var p = SlowProvider(); p.missing = ["t0", "t1", "t2"]
        let rig = try Rig(p); defer { rig.cleanup() }
        let ids = try await rig.recordings(3)
        let pb = rig.playback(for: try await rig.person(withProviderArtist: "a1"))
        await pb.play(.songs(ids), shuffle: false)
        #expect(rig.hub.player.queue.isEmpty, "nothing was queued")
        #expect(!(rig.hub.player.current?.uid.hasPrefix(SlowProvider.id + ":") ?? false))
        #expect(!pb.busy)
    }

    @Test func theProviderTopTracksPlayAtOnceWhenTheyAreAlreadyKnown() async throws {
        var p = SlowProvider(); p.topTracks = (0..<4).map { MusicTrack(id: "top\($0)", providerID: SlowProvider.id, title: "Top \($0)", durationMs: 1, artists: []) }
        let rig = try Rig(p); defer { rig.cleanup() }
        let pb = rig.playback(for: try await rig.person(withProviderArtist: "a1"))
        pb.prefetchFallback()
        #expect(await rig.waitUntil { !pb.fallback.isEmpty })
        await pb.play(.providerArtist, shuffle: false)
        #expect(rig.hub.player.queue.map(\.uid) == (0..<4).map { "slowfake:top\($0)" })
    }

    private func tracks(_ titles: [String]) -> [MusicTrack] { titles.enumerated().map { MusicTrack(id: "x\($0.offset)-\($0.element)", providerID: SlowProvider.id, title: $0.element, durationMs: 1, artists: []) } }

    @Test func aPersonKnownOnlyByNameStillPlaysWhenTheProvidersArtistIsConfirmedByTheGraphsOwnSongs() async throws {
        var p = SlowProvider()
        p.artistHits = [MusicArtist(id: "found1", providerID: SlowProvider.id, name: "Fixture Artist")]
        p.topTracks = tracks(["By name 0", "By name 1", "By name 2"])
        let rig = try Rig(p); defer { rig.cleanup() }
        // a person with no provider id at all, and recordings with none either (what a MusicBrainz-only page holds)
        let person = try await rig.graph.upsert(MusicEntityDraft(kind: .person, name: "Fixture Artist")).id
        try await rig.credit(person, titles: ["By name 1 (Remastered 2011)"])
        let bare = try await rig.graph.upsert(MusicEntityDraft(kind: .recording, name: "No provider id")).id
        let pb = rig.playback(for: person)
        pb.prefetchFallback()
        await pb.play(.songs([bare]), shuffle: false)
        #expect(rig.hub.player.queue.map(\.title) == ["By name 0", "By name 1", "By name 2"], "it played the provider's artist, confirmed by a song both know")
        #expect(pb.followTarget(name: "Fixture Artist", imageRef: nil) == nil, "an unconfirmed-by-id match is held for this page only: no Follow is offered for it")
    }

    @Test func twoArtistsOfTheSameNameAreToldApartByWhatTheGraphKnows() async throws {
        var p = SlowProvider()
        p.artistHits = [MusicArtist(id: "other", providerID: SlowProvider.id, name: "Fixture Artist"), MusicArtist(id: "mine", providerID: SlowProvider.id, name: "Fixture Artist")]
        p.topTracksByArtist = ["other": tracks(["Unrelated A", "Unrelated B"]), "mine": tracks(["Right 0", "Right 1"])]
        let rig = try Rig(p); defer { rig.cleanup() }
        let person = try await rig.graph.upsert(MusicEntityDraft(kind: .person, name: "Fixture Artist")).id
        try await rig.credit(person, titles: ["Right 1"])
        let pb = rig.playback(for: person)
        pb.prefetchFallback()
        await pb.play(.providerArtist, shuffle: false)
        #expect(rig.hub.player.queue.map(\.title) == ["Right 0", "Right 1"], "the artist whose songs the graph knows, not the first of that name")
    }

    @Test func anAmbiguousNamePlaysNothing() async throws {
        var p = SlowProvider()
        p.artistHits = [MusicArtist(id: "a", providerID: SlowProvider.id, name: "Fixture Artist"), MusicArtist(id: "b", providerID: SlowProvider.id, name: "Fixture Artist")]
        p.topTracksByArtist = ["a": tracks(["Shared Hit", "A only"]), "b": tracks(["Shared Hit", "B only"])]     // both are known for a song the graph credits to the person
        let rig = try Rig(p); defer { rig.cleanup() }
        let person = try await rig.graph.upsert(MusicEntityDraft(kind: .person, name: "Fixture Artist")).id
        try await rig.credit(person, titles: ["Shared Hit"])
        let pb = rig.playback(for: person)
        pb.prefetchFallback()
        await pb.play(.providerArtist, shuffle: false)
        #expect(rig.hub.player.queue.isEmpty, "two artists confirmed: it does not guess")
    }

    @Test func aNameWithNothingToConfirmItPlaysNothing() async throws {
        var p = SlowProvider()
        p.artistHits = [MusicArtist(id: "only", providerID: SlowProvider.id, name: "Fixture Artist")]
        p.topTracks = tracks(["Some song"])
        let rig = try Rig(p); defer { rig.cleanup() }
        let person = try await rig.graph.upsert(MusicEntityDraft(kind: .person, name: "Fixture Artist")).id      // the graph knows no song of this person
        let pb = rig.playback(for: person)
        pb.prefetchFallback()
        await pb.play(.providerArtist, shuffle: false)
        #expect(rig.hub.player.queue.isEmpty, "a name alone is not an identity")
    }

    @Test func aUniqueNameWhoseSongsContradictTheGraphIsRejected() async throws {
        var p = SlowProvider()
        p.artistHits = [MusicArtist(id: "only", providerID: SlowProvider.id, name: "Fixture Artist")]
        p.topTracks = tracks(["Entirely different song"])
        let rig = try Rig(p); defer { rig.cleanup() }
        let person = try await rig.graph.upsert(MusicEntityDraft(kind: .person, name: "Fixture Artist")).id
        try await rig.credit(person, titles: ["Their real song"])
        let pb = rig.playback(for: person)
        pb.prefetchFallback()
        await pb.play(.providerArtist, shuffle: false)
        #expect(rig.hub.player.queue.isEmpty)
    }

    @Test func aNameThatOnlyLooksSimilarIsNotTakenForThePerson() async throws {
        var p = SlowProvider()
        p.artistHits = [MusicArtist(id: "other", providerID: SlowProvider.id, name: "Fixture Artist Tribute Band")]
        p.topTracks = tracks(["Wrong"])
        let rig = try Rig(p); defer { rig.cleanup() }
        let person = try await rig.graph.upsert(MusicEntityDraft(kind: .person, name: "Fixture Artist")).id
        try await rig.credit(person, titles: ["Wrong"])
        let pb = rig.playback(for: person)
        pb.prefetchFallback()
        await pb.play(.providerArtist, shuffle: false)
        #expect(rig.hub.player.queue.isEmpty, "a different artist's songs are never played as this person's, even when a title coincides")
    }

    @Test func pressingPlayWhileTheTopTracksAreStillBeingLookedUpWaitsForThatOneLookup() async throws {
        var p = SlowProvider(); p.topTracksDelay = 0.4
        p.topTracks = (0..<3).map { MusicTrack(id: "top\($0)", providerID: SlowProvider.id, title: "Top \($0)", durationMs: 1, artists: []) }
        let rig = try Rig(p); defer { rig.cleanup() }
        let pb = rig.playback(for: try await rig.person(withProviderArtist: "a1"))
        pb.prefetchFallback()
        await pb.play(.providerArtist, shuffle: false)      // before this change: "Nothing to play here yet" and no playback
        #expect(rig.hub.player.queue.map(\.uid) == ["slowfake:top0", "slowfake:top1", "slowfake:top2"])
    }

    @Test func aSecondPressWhileTheFirstIsStillResolvingNeverQueuesAnythingTwice() async throws {
        var p = SlowProvider(); p.delays = slowTail(8, head: 0.02, tail: 0.6)
        let rig = try Rig(p); defer { rig.cleanup() }
        let ids = try await rig.recordings(8)
        let pb = rig.playback(for: try await rig.person(withProviderArtist: "a1"))
        let first = Task { await pb.play(.songs(ids), shuffle: false) }
        _ = try #require(await rig.firstStart())
        let second = Task { await pb.play(.songs(ids), shuffle: false) }
        await first.value; await second.value
        let uids = rig.hub.player.queue.map(\.uid)
        #expect(Set(uids).count == uids.count, "repeated presses never duplicate a recording: \(uids)")
        #expect(uids.count == 8)
    }

    @Test func aNewerPressMakesTheOlderOneStop() async throws {
        var p = SlowProvider()
        p.delays = ["a0": 0.8, "a1": 0.8, "b0": 0.02, "b1": 0.02]
        let rig = try Rig(p); defer { rig.cleanup() }
        let a = [try await rig.recording("a0"), try await rig.recording("a1")]
        let b = [try await rig.recording("b0"), try await rig.recording("b1")]
        let pb = rig.playback(for: try await rig.person(withProviderArtist: "a1"))
        let older = Task { await pb.play(.songs(a), shuffle: false) }
        try? await Task.sleep(nanoseconds: 100_000_000)
        await pb.play(.songs(b), shuffle: false)
        await older.value
        #expect(rig.hub.player.queue.map(\.uid) == ["slowfake:b0", "slowfake:b1"], "what was pressed last plays, and the older press did not start over it: \(rig.hub.player.queue.map(\.uid))")
    }

    @Test func switchingToAnAlbumWhileTheRestIsResolvingKeepsTheAlbumQueue() async throws {
        var p = SlowProvider(); p.delays = slowTail(6, head: 0.02, tail: 0.5)
        let rig = try Rig(p); defer { rig.cleanup() }
        let ids = try await rig.recordings(6)
        let pb = rig.playback(for: try await rig.person(withProviderArtist: "a1"))
        let press = Task { await pb.play(.songs(ids), shuffle: false) }
        _ = try #require(await rig.firstStart())
        rig.hub.play((0..<3).map { MusicTrack(id: "alb\($0)", providerID: SlowProvider.id, title: "Album song \($0)", durationMs: 1, artists: []) }, at: 0, sourceName: "Album", sourceID: "album")
        await press.value
        #expect(rig.hub.player.queue.map(\.id) == ["alb0", "alb1", "alb2"], "the artist's late songs did not join an album that replaced it")
    }

    @Test func clearingTheQueueWhileTheRestIsResolvingLeavesItEmpty() async throws {
        var p = SlowProvider(); p.delays = slowTail(6, head: 0.02, tail: 0.5)
        let rig = try Rig(p); defer { rig.cleanup() }
        let ids = try await rig.recordings(6)
        let pb = rig.playback(for: try await rig.person(withProviderArtist: "a1"))
        let press = Task { await pb.play(.songs(ids), shuffle: false) }
        _ = try #require(await rig.firstStart())
        rig.hub.player.stopAndClear()
        await press.value
        #expect(rig.hub.player.queue.isEmpty)
    }

    @Test func aSongQueuedByHandWhileTheRestIsResolvingSurvivesWithoutDuplicates() async throws {
        var p = SlowProvider(); p.delays = slowTail(5, head: 0.02, tail: 0.4)
        let rig = try Rig(p); defer { rig.cleanup() }
        let ids = try await rig.recordings(5)
        let pb = rig.playback(for: try await rig.person(withProviderArtist: "a1"))
        let press = Task { await pb.play(.songs(ids), shuffle: false) }
        _ = try #require(await rig.firstStart())
        rig.hub.player.enqueue([MusicTrack(id: "manual", providerID: SlowProvider.id, title: "Manual", durationMs: 1, artists: [])])
        await press.value
        let uids = rig.hub.player.queue.map(\.uid)
        #expect(Set(uids).count == uids.count && uids.contains("slowfake:manual") && uids.count == 6, "\(uids)")
    }

    @Test func pressingPlayEarlierThanTheTailNeverTouchesMoreThanTheCap() async throws {
        let p = SlowProvider()
        let rig = try Rig(p); defer { rig.cleanup() }
        let ids = try await rig.recordings(MusicPersonPlaySource.maxSongs + 10)
        let pb = rig.playback(for: try await rig.person(withProviderArtist: "a1"))
        await pb.play(.songs(ids), shuffle: false)
        #expect(rig.hub.player.queue.count == MusicPersonPlaySource.maxSongs)
        #expect(p.lookups.all.count <= MusicPersonPlaySource.maxSongs)
    }
}

struct PersonNameMatchTests {
    private func cand(_ id: String, _ titles: [String]) -> MusicPersonNameMatch.Candidate {
        .init(providerID: "p", artistID: id, tracks: titles.map { MusicTrack(id: $0, providerID: "p", title: $0, durationMs: 1, artists: []) })
    }
    @Test func titlesAreComparedWithoutVersionNotesCaseOrPunctuation() {
        #expect(MusicPersonNameMatch.fold("Hero (Radio Edit)") == MusicPersonNameMatch.fold("hero"))
        #expect(MusicPersonNameMatch.fold("Don't Stop [Remastered]") == MusicPersonNameMatch.fold("Dont stop"))
    }
    @Test func exactlyOneConfirmedCandidateIsChosen() {
        let known: Set<String> = [MusicPersonNameMatch.fold("Hero")]
        #expect(MusicPersonNameMatch.choose([cand("a", ["Other"]), cand("b", ["Hero (Live)"])], knownTitles: known)?.artistID == "b")
    }
    @Test func twoConfirmedNoneConfirmedOrNoEvidenceChooseNothing() {
        let known: Set<String> = [MusicPersonNameMatch.fold("Hero")]
        #expect(MusicPersonNameMatch.choose([cand("a", ["Hero"]), cand("b", ["Hero"])], knownTitles: known) == nil)
        #expect(MusicPersonNameMatch.choose([cand("a", ["x"]), cand("b", ["y"])], knownTitles: known) == nil)
        #expect(MusicPersonNameMatch.choose([cand("a", ["Hero"])], knownTitles: []) == nil)
    }
}
