import Testing
import Foundation
@testable import REDDY

@Suite struct SubtitleCopiesTests {
    private func scratch() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("subcopies-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func srt(_ text: String, encoding: String.Encoding, in dir: URL, name: String = "film.srt") -> URL {
        let url = dir.appendingPathComponent(name)
        try? "1\n00:00:01,000 --> 00:00:02,000\n\(text)\n".data(using: encoding)!.write(to: url)
        return url
    }

    @Test func convertsToUtf8CopyAndLeavesTheOriginalAlone() async throws {
        let dir = scratch(), root = scratch()
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: root) }
        let src = srt("Zażółć gęślą jaźń, to jest zwykły polski tekst", encoding: .windowsCP1250, in: dir)
        let before = try Data(contentsOf: src)
        let out = await SubtitleCopies(root: root).prepare(source: src, forced: nil, hint: nil)
        guard case .text(let copy, _) = out else { Issue.record("expected a converted copy"); return }
        #expect(try String(contentsOf: copy, encoding: .utf8).contains("Zażółć"))
        #expect(try Data(contentsOf: src) == before)
        #expect(copy.lastPathComponent == "film.srt")
    }

    @Test func pictureFormatsPassThroughAndOversizedTextIsRefused() async throws {
        let dir = scratch(), root = scratch()
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: root) }
        let sup = dir.appendingPathComponent("a.sup"); try Data([0x50, 0x47, 0, 1, 2]).write(to: sup)
        let big = dir.appendingPathComponent("big.srt"); try Data(repeating: 0x61, count: SubtitleCopies.maxBytes + 1).write(to: big)
        let store = SubtitleCopies(root: root)
        #expect(await store.prepare(source: sup, forced: nil, hint: nil) == .passthrough)
        #expect(await store.prepare(source: big, forced: nil, hint: nil) == .tooLarge(bytes: SubtitleCopies.maxBytes + 1))
        #expect(await store.prepare(source: dir.appendingPathComponent("missing.srt"), forced: nil, hint: nil) == .unreadable)
    }

    @Test func aCancelledRequestWritesNothing() async throws {
        let dir = scratch(), root = scratch()
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: root) }
        let src = srt("hello there", encoding: .utf8, in: dir)
        let store = SubtitleCopies(root: root)
        let task = Task { () -> SubtitleCopies.Outcome in
            while !Task.isCancelled { await Task.yield() }
            return await store.prepare(source: src, forced: nil, hint: nil)
        }
        task.cancel()
        #expect(await task.value == .passthrough)
        #expect((try? FileManager.default.contentsOfDirectory(atPath: root.path))?.isEmpty ?? true)
    }

    @Test func aFileWithoutLineBreaksDoesNotBlowUpTheSample() async throws {
        let dir = scratch(), root = scratch()
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: root) }
        let src = dir.appendingPathComponent("flat.srt")
        try Data(repeating: 0xE9, count: 8_000_000).write(to: src)
        let start = Date()
        guard case .text = await SubtitleCopies(root: root).prepare(source: src, forced: nil, hint: nil) else { Issue.record("expected a copy"); return }
        #expect(Date().timeIntervalSince(start) < 20)
    }

    @Test func forcedEncodingChangesTheCopy() async throws {
        let dir = scratch(), root = scratch()
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: root) }
        let src = srt("Привет, как дела у тебя сегодня", encoding: .windowsCP1251, in: dir)
        let store = SubtitleCopies(root: root)
        guard case .text(let a, let ra) = await store.prepare(source: src, forced: nil, hint: nil),
              case .text(let b, let rb) = await store.prepare(source: src, forced: .western, hint: nil) else { Issue.record("expected copies"); return }
        #expect(a == b)                                   // same slot, rewritten
        #expect(ra.encoding == .cyrillic)
        #expect(rb.encoding == .western)
        #expect(try String(contentsOf: b, encoding: .utf8).contains("Ïðèâåò"))
    }

    @Test func oldCopiesOfOtherFilesArePrunedAndRecentOnesKept() async throws {
        let dir = scratch(), root = scratch()
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: root) }
        let old = root.appendingPathComponent("old", isDirectory: true), fresh = root.appendingPathComponent("fresh", isDirectory: true)
        for d in [old, fresh] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); try Data("x".utf8).write(to: d.appendingPathComponent("a.srt")) }
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-9 * 86_400)], ofItemAtPath: old.path)
        let src = srt("hello there", encoding: .utf8, in: dir)
        _ = await SubtitleCopies(root: root).prepare(source: src, forced: nil, hint: nil)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: fresh.path))
    }

    @Test func sameNameInDifferentFoldersDoesNotShareACopy() async throws {
        let d1 = scratch(), d2 = scratch(), root = scratch()
        defer { for d in [d1, d2, root] { try? FileManager.default.removeItem(at: d) } }
        let s1 = srt("first file text here", encoding: .utf8, in: d1), s2 = srt("second file text here", encoding: .utf8, in: d2)
        let store = SubtitleCopies(root: root)
        guard case .text(let a, _) = await store.prepare(source: s1, forced: nil, hint: nil),
              case .text(let b, _) = await store.prepare(source: s2, forced: nil, hint: nil) else { Issue.record("expected copies"); return }
        #expect(a != b)
        #expect(try String(contentsOf: a, encoding: .utf8).contains("first"))
    }

    @Test func manyRequestsAtOnceAllFinishAndStayBounded() async throws {
        let dir = scratch(), root = scratch()
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: root) }
        let src = srt("hello there everyone", encoding: .utf8, in: dir)
        let store = SubtitleCopies(root: root)
        let results = await withTaskGroup(of: SubtitleCopies.Outcome.self) { g in
            for _ in 0..<20 { g.addTask { await store.prepare(source: src, forced: nil, hint: nil) } }
            return await g.reduce(into: [SubtitleCopies.Outcome]()) { $0.append($1) }
        }
        #expect(results.count == 20)
        #expect((try FileManager.default.contentsOfDirectory(atPath: root.path)).count == 1)     // one slot for one source
    }

    @Test func aTenMegabyteUtf16FileIsStillConverted() async throws {
        let dir = scratch(), root = scratch()
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: root) }
        var text = ""
        var n = 1
        while text.utf16.count * 2 < 10_000_000 { text += "\(n)\n00:00:01,000 --> 00:00:02,000\nA line of subtitle text number \(n)\n\n"; n += 1 }
        let src = dir.appendingPathComponent("big.srt")
        try (Data([0xFF, 0xFE]) + text.data(using: .utf16LittleEndian)!).write(to: src)
        guard case .text(let copy, let r) = await SubtitleCopies(root: root).prepare(source: src, forced: nil, hint: nil) else { Issue.record("expected a converted copy"); return }
        #expect(r.encoding == .utf16LE)
        #expect(try Data(contentsOf: copy).count < 6_000_000)
    }

    @Test func aCopyMadeThisRunSurvivesPruningEvenWhenOld() async throws {
        let dir = scratch(), root = scratch()
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: root) }
        let a = srt("first file text here", encoding: .utf8, in: dir, name: "a.srt"), b = srt("second file text here", encoding: .utf8, in: dir, name: "b.srt")
        let store = SubtitleCopies(root: root)
        guard case .text(let ca, _) = await store.prepare(source: a, forced: nil, hint: nil) else { Issue.record("copy"); return }
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-30 * 86_400)], ofItemAtPath: ca.deletingLastPathComponent().path)
        _ = await store.prepare(source: b, forced: nil, hint: nil)
        #expect(FileManager.default.fileExists(atPath: ca.path))
    }
}
