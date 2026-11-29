import Testing
import Foundation
@testable import REDDY

/// "Singers you play" and "Music directors you play" on Listen Now, built from the person's own affinity (made-up listeners, any language or script).
@Suite("Listen Now: singers and music directors you play")
struct ConnectedHomeSingersTests {
    private func person(_ g: MusicInMemoryGraph, _ name: String) async throws -> MusicEntityID {
        try await g.upsert(MusicEntityDraft(kind: .person, name: name)).id
    }
    private func build(singers: [(String, Double)], directors: [(String, Double)] = [], seed: UInt64 = 9) async throws -> MusicFillResult {
        let g = MusicInMemoryGraph()
        var aff = MusicAffinityVector()
        for (n, w) in singers { aff.singer[try await person(g, n)] = w }
        for (n, w) in directors { aff.composer[try await person(g, n)] = w }
        aff.eventCount = 40
        return await MusicConnectedHome.build(MusicConnectedHomeInput(affinity: aff, region: "IN", language: nil, preferredLanguages: [], seed: seed), store: g)
    }
    private func shelf(_ r: MusicFillResult, _ id: String) -> MusicFillShelf? { r.shelves.first { $0.id == id } }

    @Test(arguments: [
        ["Arijit Singh", "Shreya Ghoshal", "Atif Aslam", "Neha Kakkar"],
        ["ఎస్. పి. బాలసుబ్రహ్మణ్యం", "చిత్ర", "సిద్ శ్రీరామ్", "శ్రేయా ఘోషాల్"],
        ["방탄소년단", "블랙핑크", "아이유", "에스파"],
        ["Rosalía", "Bad Bunny", "Shakira", "Karol G"],
        ["أم كلثوم", "فيروز", "عمرو دياب", "نانسي عجرم"]])
    func aSingersShelfAppearsForAnyLanguageOrScript(_ names: [String]) async throws {
        let r = try await build(singers: names.enumerated().map { ($0.element, Double(10 - $0.offset)) })
        let s = try #require(shelf(r, "fill.personal.singers"), "no singers shelf for \(names)")
        #expect(s.scope == .personal)
        #expect(Set(s.tiles.map(\.title)) == Set(names), "every singer played is shown")
        #expect(Set(s.tiles.map(\.title)).count == s.tiles.count, "a singer twice")
    }

    @Test func fewerThanThreeSingersIsNotAShelf() async throws {
        let r = try await build(singers: [("A", 5), ("B", 4)])
        #expect(shelf(r, "fill.personal.singers") == nil)
        #expect(MusicConnectedHome.minimumTiles == 3)
    }

    @Test func theMostPlayedSingersAreTheOnesShownWhenThereAreMoreThanFit() async throws {
        let many = (0..<60).map { ("Singer \($0)", Double(60 - $0)) }
        let r = try await build(singers: many)
        let s = try #require(shelf(r, "fill.personal.singers"))
        #expect(s.tiles.count == MusicConnectedHome.shelfLimit)
        let shown = Set(s.tiles.map(\.title))
        #expect(shown.isSubset(of: Set(many.prefix(MusicConnectedHome.shelfLimit * 3).map(\.0))), "a singer from outside the strongest ones")
    }

    @Test func aNewSeedMayReorderButNeverChangesTheShelvesThatExist() async throws {
        let names = (0..<20).map { ("Singer \($0)", Double(20 - $0)) }, dirs = (0..<20).map { ("Director \($0)", Double(20 - $0)) }
        let a = try await build(singers: names, directors: dirs, seed: 1), b = try await build(singers: names, directors: dirs, seed: 2)
        #expect(a.shelves.map(\.id) == b.shelves.map(\.id))
        #expect(shelf(a, "fill.personal.musicDirectors") != nil && shelf(a, "fill.personal.singers") != nil)
        let again = try await build(singers: names, directors: dirs, seed: 1)
        #expect(a.shelves == again.shelves, "the same seed gives the same page")
    }

    @Test func aListenerWithNoHistoryHasNoPersonalShelves() async {
        let r = await MusicConnectedHome.build(MusicConnectedHomeInput(affinity: .empty, region: "IN", language: nil, preferredLanguages: [], seed: 1), store: MusicInMemoryGraph())
        #expect(!r.shelves.contains { $0.scope == .personal })
    }
}
