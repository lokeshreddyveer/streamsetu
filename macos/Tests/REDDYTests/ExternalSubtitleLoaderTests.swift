import Testing
import Foundation
@testable import REDDY

@MainActor
private final class StandIn {
    var session = 1
    var supported = true
    var addResult = true
    var reloadResult = true
    var added: [URL] = []
    var reloaded: [URL] = []
    var refreshed = 0
    var dir: URL
    var root: URL
    init() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("loader-\(UUID().uuidString)", isDirectory: true)
        root = FileManager.default.temporaryDirectory.appendingPathComponent("loader-copies-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: root) }
    func file(_ name: String = "film.srt", text: String = "Привет, как дела у тебя сегодня", encoding: String.Encoding = .windowsCP1251) -> URL {
        let url = dir.appendingPathComponent(name)
        try? "1\n00:00:01,000 --> 00:00:02,000\n\(text)\n".data(using: encoding)!.write(to: url)
        return url
    }
    func loader() -> ExternalSubtitleLoader {
        ExternalSubtitleLoader(host: .init(
            supported: { self.supported }, session: { self.session }, hint: { nil },
            add: { self.added.append($0); return self.addResult },
            reload: { self.reloaded.append($0); return self.reloadResult },
            refreshTracks: { self.refreshed += 1 }),
            store: SubtitleCopies(root: root), settleNanoseconds: 0)
    }
}

@MainActor @Suite struct ExternalSubtitleLoaderTests {
    @Test func aLoadedFileIsAddedAsItsUtf8CopyAndRemembered() async {
        let t = StandIn(), l = t.loader()
        var result: Bool?
        #expect(l.load(t.file(), completion: { result = $0 }))
        await l.settled()
        #expect(result == true)
        #expect(t.added.count == 1)
        #expect(l.current?.encoding == .cyrillic)
        #expect(l.current?.copy == t.added.first)
        #expect(t.refreshed == 1)
    }

    @Test func aPlayerWithoutSubtitleFilesStartsNothing() async {
        let t = StandIn(); t.supported = false
        #expect(t.loader().load(t.file()) == false)
    }

    @Test func anAnswerAfterTheTitleChangedIsDropped() async {
        let t = StandIn(), l = t.loader()
        var result: Bool?
        l.load(t.file(), completion: { result = $0 })
        t.session += 1                                   // another title starts before the file has been read
        await l.settled()
        #expect(result == false)
        #expect(t.added.isEmpty)
        #expect(l.current == nil)
    }

    @Test func clearingStopsAPendingLoad() async {
        let t = StandIn(), l = t.loader()
        var result: Bool?
        l.load(t.file(), completion: { result = $0 })
        l.clear()
        await l.settled()
        for _ in 0..<500 where result == nil { try? await Task.sleep(nanoseconds: 10_000_000) }          // the cancelled task still has to report back
        #expect(t.added.isEmpty)
        #expect(result == false)
    }

    @Test func aFileThePlayerRejectsLeavesNoState() async {
        let t = StandIn(); t.addResult = false
        let l = t.loader()
        var result: Bool?
        l.load(t.file(), completion: { result = $0 })
        await l.settled()
        #expect(result == false)
        #expect(l.current == nil)
        #expect(t.refreshed == 0)
    }

    @Test func anOversizedTextFileIsRefusedWithAMessageAndNeverReachesThePlayer() async throws {
        let t = StandIn(), l = t.loader()
        let big = t.dir.appendingPathComponent("big.srt"); try Data(repeating: 0x61, count: SubtitleCopies.maxBytes + 1).write(to: big)
        var note: String?, result: Bool?
        l.onNotice = { note = $0 }
        l.load(big, completion: { result = $0 }); await l.settled()
        for _ in 0..<500 where result == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        #expect(result == false)
        #expect(t.added.isEmpty)
        #expect(note?.contains("MB") == true)
    }

    @Test func anUnreadableFileNeverReachesThePlayer() async {
        let t = StandIn(), l = t.loader()
        var result: Bool?
        l.load(t.dir.appendingPathComponent("gone.srt"), completion: { result = $0 })
        await l.settled()
        #expect(result == false)
        #expect(t.added.isEmpty)
    }

    @Test func theSameFileLoadedAgainIsReloadedNotListedTwice() async {
        let t = StandIn(), l = t.loader(), url = t.file()
        l.load(url); await l.settled()
        l.load(url); await l.settled()
        #expect(t.added.count == 1)
        #expect(t.reloaded.count == 1)
        #expect(l.current?.source == url)
    }

    @Test func aPickedEncodingReloadsTheSameCopy() async {
        let t = StandIn(), l = t.loader()
        l.load(t.file()); await l.settled()
        let copy = l.current?.copy
        l.setEncoding(.western); await l.settled()
        #expect(t.reloaded == [copy].compactMap { $0 })
        #expect(l.current?.encoding == .western)
        #expect(l.current?.chosen == true)
    }

    @Test func onlyTheLastOfTwoQuickPicksIsApplied() async {
        let t = StandIn(), l = t.loader()
        l.load(t.file()); await l.settled()
        l.setEncoding(.western)
        l.setEncoding(.cyrillicKOI8)
        await l.settled()
        #expect(t.reloaded.count == 1)
        #expect(l.current?.encoding == .cyrillicKOI8)
    }

    @Test func aPickThatArrivesAfterTheTitleChangedIsDropped() async {
        let t = StandIn(), l = t.loader()
        l.load(t.file()); await l.settled()
        l.setEncoding(.western)
        t.session += 1
        await l.settled()
        #expect(t.reloaded.isEmpty)
        #expect(l.current?.encoding == .cyrillic)
    }

    @Test func aFailedReloadPutsTheEarlierReadingBack() async {
        let t = StandIn(), l = t.loader()
        l.load(t.file()); await l.settled()
        t.reloadResult = false
        l.setEncoding(.western); await l.settled()
        #expect(t.added.count == 2)                      // the track was added again
        #expect(l.current?.encoding == .cyrillic)         // the menu still shows what the file was read as
        #expect(l.current?.chosen == false)
    }

    @Test func aFailedReloadAndAFailedReAddClearsTheState() async {
        let t = StandIn(), l = t.loader()
        l.load(t.file()); await l.settled()
        t.reloadResult = false; t.addResult = false
        l.setEncoding(.western); await l.settled()
        #expect(l.current == nil)
    }

    @Test func loadingTwentyFilesAtOnceFinishesThemAll() async {
        let t = StandIn(), l = t.loader()
        var done = 0
        for i in 0..<20 { l.load(t.file("f\(i).srt", text: "hello there everyone", encoding: .utf8), completion: { _ in done += 1 }) }
        await l.settled()
        #expect(done == 20)
        #expect(l.pending == 0)
    }
}
