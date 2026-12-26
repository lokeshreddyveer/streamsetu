import Testing
import Foundation
@testable import REDDY

/// What's New comes from Resources/WhatsNew.json: one entry per release, newest first, and an update shows everything since the version last opened.
@Suite("What's New")
struct WhatsNewContentTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/WhatsNew.json")

    private func r(_ v: String, _ titles: String...) -> WhatsNewContent.Release {
        WhatsNewContent.Release(version: v, rows: titles.map { .init(symbol: "sparkles", title: $0, text: $0) })
    }

    @Test func theFileHasNotesForEveryPlatformNewestFirst() {
        for platform in ["mac", "ios"] {
            let list = WhatsNewContent.releases(fromFileAt: Self.file, platform: platform)
            #expect(!list.isEmpty, "\(platform) has notes")
            #expect(list.allSatisfy { !$0.rows.isEmpty && $0.rows.allSatisfy { !$0.title.isEmpty && !$0.text.isEmpty && !$0.symbol.isEmpty } })
            let versions = list.map(\.version)
            #expect(versions == versions.sorted { WhatsNewContent.compare($0, $1) == .orderedDescending }, "\(platform): newest first, each version once")
            #expect(Set(versions).count == versions.count)
        }
        let raw = (try? JSONSerialization.jsonObject(with: Data(contentsOf: Self.file))) as? [String: Any]
        #expect((raw?["android"] as? [[String: Any]])?.isEmpty == false, "Android reads the same file")
    }

    @Test func anUpdateShowsEverythingSinceTheVersionLastOpened() {
        let list = [r("2.21.0", "c"), r("2.20.1", "b"), r("2.20.0", "a"), r("2.19.0", "old")]
        #expect(WhatsNewContent.rows(since: "2.20.0", current: "2.21.0", in: list).map(\.title) == ["c", "b"], "skipped 2.20.1: both are shown")
        #expect(WhatsNewContent.rows(since: "2.20.1", current: "2.21.0", in: list).map(\.title) == ["c"])
        #expect(WhatsNewContent.rows(since: nil, current: "2.20.1", in: list).map(\.title) == ["b"], "no earlier version known: this release")
        #expect(WhatsNewContent.rows(since: "2.20.0", current: "2.20.1", in: list).map(\.title) == ["b"], "a release newer than the app is never shown")
        #expect(WhatsNewContent.rows(since: "2.21.0", current: "2.21.0", in: list).map(\.title) == ["c"], "nothing newer: the current release")
    }

    @Test func versionsCompareByNumber() {
        #expect(WhatsNewContent.compare("2.20.0", "2.9.0") == .orderedDescending)
    }

    @Test func manyReleasesAreCappedSoTheScreenStaysShort() {
        let list = (0..<6).map { r("3.\($0).0", "x\($0)a", "x\($0)b") }.reversed()
        #expect(WhatsNewContent.rows(since: "1.0.0", current: "9.0.0", in: Array(list)).count == WhatsNewContent.maxRows)
    }
}
