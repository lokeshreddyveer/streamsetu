import Testing
import Foundation
@testable import REDDY

private func song(_ id: String) -> MusicTrack { MusicTrack(id: id, providerID: "pp", title: "Song " + id, durationMs: 200_000, artists: []) }

/// A page source the test controls: page 1 answers at once, later pages answer when the test says so.
@MainActor private final class GatedPages {
    var pages: [[String]]
    private var gates: [Int: CheckedContinuation<Void, Never>] = [:]
    private(set) var requested: [Int] = []
    var held: Set<Int>
    init(_ pages: [[String]], hold: Set<Int>) { self.pages = pages; held = hold }
    func release(_ n: Int) { held.remove(n); gates[n]?.resume(); gates[n] = nil }
    func list() -> MusicPagedList<MusicTrack> {
        MusicPagedList<MusicTrack> { [self] page in
            let n: Int
            if case .offset(let offset, _)? = page { n = offset } else { n = 0 }
            requested.append(n)
            if held.contains(n) { await withCheckedContinuation { gates[n] = $0 } }
            return MusicPage(items: pages[n].map(song), next: n + 1 < pages.count ? .offset(offset: n + 1, limit: 1) : nil)
        }
    }
}

@MainActor private final class Recorder {
    var started: [[String]] = []
    var extended: [[String]] = []
    var order: [String] = []
}

@MainActor @Suite(.serialized) struct ProgressivePlaylistPlayTests {
    private func run(_ list: MusicPagedList<MusicTrack>, rec: Recorder, failed: Set<String> = [], playing: @escaping @MainActor (Set<String>) -> Bool = { _ in true }, superseded: @escaping @MainActor () -> Bool = { false }) async -> Bool {
        await MusicPlaylistProgressivePlay.run(list: list, failed: { failed },
                                               start: { rec.started.append($0.map(\.id)); rec.order.append("start") },
                                               extend: { rec.extended.append($0.map(\.id)); rec.order.append("extend") },
                                               stillPlaying: playing, superseded: superseded)
    }

    @Test func playbackStartsFromTheFirstPageBeforeTheNextPageIsEvenAnswered() async {
        let src = GatedPages([["1", "2"], ["3", "4"], ["5"]], hold: [1, 2])
        let list = src.list(); await list.loadIfNeeded()
        let rec = Recorder()
        let task = Task { await run(list, rec: rec) }
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(rec.started == [["1", "2"]], "it started while pages 2 and 3 are still unanswered")
        #expect(rec.extended.isEmpty)
        src.release(1); src.release(2)
        #expect(await task.value)
        #expect(rec.extended == [["3", "4", "5"]], "the rest follows in the list's own order")
        #expect(rec.order == ["start", "extend"])
    }

    @Test func aSongRepeatedOnALaterPageIsNotQueuedTwice() async {
        let src = GatedPages([["1", "2"], ["2", "3"]], hold: [])
        let list = src.list(); await list.loadIfNeeded()
        let rec = Recorder()
        _ = await run(list, rec: rec)
        #expect(rec.started == [["1", "2"]] && rec.extended == [["3"]])
    }

    @Test func aNewerPressStopsTheOlderOneFromAddingSongs() async {
        let src = GatedPages([["1"], ["2"]], hold: [1])
        let list = src.list(); await list.loadIfNeeded()
        let rec = Recorder()
        var newer = false
        let task = Task { await run(list, rec: rec, superseded: { newer }) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        newer = true; src.release(1)
        _ = await task.value
        #expect(rec.started == [["1"]] && rec.extended.isEmpty)
    }

    @Test func nothingIsAddedWhenThePlaylistIsNoLongerWhatIsPlaying() async {
        let src = GatedPages([["1"], ["2"]], hold: [])
        let list = src.list(); await list.loadIfNeeded()
        let rec = Recorder()
        _ = await run(list, rec: rec, playing: { _ in false })
        #expect(rec.started == [["1"]] && rec.extended.isEmpty)
    }

    @Test func aFirstPageThatCannotPlayLooksFurtherBeforeGivingUp() async {
        let src = GatedPages([["1", "2"], ["3"]], hold: [])
        let list = src.list(); await list.loadIfNeeded()
        let rec = Recorder()
        let ok = await run(list, rec: rec, failed: ["pp:1", "pp:2"])
        #expect(ok && rec.started == [["3"]] && rec.extended.isEmpty)
    }

    @Test func nothingPlayableStartsNothing() async {
        let src = GatedPages([["1"]], hold: [])
        let list = src.list(); await list.loadIfNeeded()
        let rec = Recorder()
        let ok = await run(list, rec: rec, failed: ["pp:1"])
        #expect(!ok && rec.started.isEmpty)
    }
}

/// The same joins on the real player: order, shuffle membership, replacement and clearing while the rest is still arriving.
@MainActor @Suite(.serialized) struct ProgressiveQueueIntegrityTests {
    private func hub() throws -> (MusicHub, () -> Void) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("progressive-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = "progressive.\(UUID().uuidString)"
        let h = MusicHub(directory: root, defaults: UserDefaults.test(suiteName: suite)!)
        h.library.settings.consentDone = true
        h.player.stopAndClear()
        return (h, { UserDefaults.test(suiteName: suite)?.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) })
    }

    @Test func normalPlayKeepsTheListsOrderWhenTheRestJoins() throws {
        let (h, done) = try hub(); defer { done() }
        h.play(["1", "2"].map(song), at: 0, sourceName: "L", sourceID: "L")
        h.player.extendContext(["3", "4", "5"].map(song), shuffled: false)
        #expect(h.player.queue.map(\.id) == ["1", "2", "3", "4", "5"])
    }

    @Test func shuffleKeepsEverySongOnceWhenTheRestJoins() throws {
        let (h, done) = try hub(); defer { done() }
        h.playShuffled(["1", "2", "3"].map(song), sourceName: "L", sourceID: "L")
        h.player.extendContext(["4", "5", "6", "7"].map(song), shuffled: true)
        let ids = h.player.queue.map(\.id)
        #expect(Set(ids) == Set(["1", "2", "3", "4", "5", "6", "7"]) && ids.count == 7, "\(ids)")
        #expect(h.player.shuffle)
    }

    @Test func aNewPlaybackReplacesTheQueueAndTheOldTailIsRefusedByTheGuard() throws {
        let (h, done) = try hub(); defer { done() }
        let oldHead = Set(["1", "2"].map { "pp:" + $0 })
        h.play(["1", "2"].map(song), at: 0, sourceName: "A", sourceID: "A")
        h.play(["x", "y"].map(song), at: 0, sourceName: "B", sourceID: "B")          // the person started something else
        #expect(!h.player.queue.contains { oldHead.contains($0.uid) }, "the guard the helpers use reads false")
        #expect(h.player.queue.map(\.id) == ["x", "y"])
    }

    @Test func clearingTheQueueLeavesNothingForALateTailToJoin() throws {
        let (h, done) = try hub(); defer { done() }
        h.play(["1", "2"].map(song), at: 0, sourceName: "A", sourceID: "A")
        h.player.stopAndClear()
        let head = Set(["pp:1", "pp:2"])
        #expect(!h.player.queue.contains { head.contains($0.uid) })
        #expect(h.player.queue.isEmpty)
    }

    @Test func aSongQueuedByHandSurvivesAndIsNotDuplicatedWhenTheRestJoins() throws {
        let (h, done) = try hub(); defer { done() }
        h.play(["1", "2"].map(song), at: 0, sourceName: "A", sourceID: "A")
        h.player.enqueue([song("manual")])
        h.player.extendContext(["3", "4"].map(song), shuffled: false)
        let ids = h.player.queue.map(\.id)
        #expect(ids.filter { $0 == "manual" }.count == 1 && Set(ids).count == ids.count && Set(ids) == Set(["1", "2", "3", "4", "manual"]), "\(ids)")
    }
}
