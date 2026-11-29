import Testing
import Foundation
@testable import REDDY

@Suite("The language picker's list")
struct MusicLanguagePickTests {
    private let all = MusicLanguage.allCases

    @Test func theCommonOnesShowFirstAndEveryLanguageWhenAsked() {
        let c = MusicLanguagePick.list(all: all, selected: [], query: "", expanded: false)
        let e = MusicLanguagePick.list(all: all, selected: [], query: "", expanded: true)
        #expect(c.count == MusicLanguagePick.commonCount && e.count == all.filter { $0 != .latin }.count && e.count > 150)
        #expect(!c.contains(.latin) && Set(e).count == e.count)
    }

    @Test func pickedLanguagesLeadEvenWhenRare() throws {
        let rare = try #require(MusicLanguage(rawValue: "bho"))
        let l = MusicLanguagePick.list(all: all, selected: [rare.rawValue], query: "", expanded: false)
        #expect(l.first == rare && Set(l).count == l.count)
    }

    @Test(arguments: [("tel", "telugu"), ("TELUGU", "telugu"), ("bho", "bho"), ("kore", "korean"), ("తెలుగు", "telugu"), ("tagalog", "fil"), ("hind", "hindi")])
    func aTypedWordFindsTheLanguageInAnyWriting(_ typed: String, _ raw: String) {
        let l = MusicLanguagePick.list(all: all, selected: [], query: typed, expanded: false)
        #expect(l.contains { $0.rawValue == raw }, "\(typed) did not find \(raw): \(l.map(\.rawValue))")
    }

    @Test func nonsenseFindsNothingAndNeverCrashes() {
        for q in ["zzzzqq", "🎵", String(repeating: "x", count: 500), "  ", "%%%", "\n"] { _ = MusicLanguagePick.list(all: all, selected: ["telugu"], query: q, expanded: false) }
        #expect(MusicLanguagePick.list(all: all, selected: ["telugu"], query: "zzzzqq", expanded: false).isEmpty)
    }

    @Test func aPickedLanguageThatDoesNotMatchTheWordIsNotInTheWay() {
        let l = MusicLanguagePick.list(all: all, selected: ["telugu"], query: "korean", expanded: false)
        #expect(l.contains { $0.rawValue == "korean" } && !l.contains { $0.rawValue == "telugu" })
    }
}
