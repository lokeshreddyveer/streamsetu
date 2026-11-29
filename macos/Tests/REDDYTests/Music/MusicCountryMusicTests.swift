import Testing
import Foundation
@testable import REDDY

@Suite("A country's music on Explore")
struct MusicCountryMusicTests {
    @Test func indiaLeadsWithItsMainLanguagesInOrder() {
        let l = MusicCountryMusic.languages(region: "in").map(\.rawValue)
        #expect(Array(l.prefix(4)) == ["hindi", "telugu", "tamil", "kannada"])
        #expect(Set(l).count == l.count && !l.contains("latin") && l.count <= 10)
    }

    @Test func worldwideAndUnknownCountriesHaveNoBlock() {
        #expect(MusicCountryMusic.languages(region: "").isEmpty)
        #expect(MusicCountryMusic.languages(region: "zz").isEmpty)
        #expect(MusicCountryMusic.languages(region: "IN") == MusicCountryMusic.languages(region: "in"))
    }

    @Test func everyCountryTheTableKnowsGivesADistinctNonEmptyList() {
        for region in MusicLanguageCatalog.countryLanguages.keys {
            let l = MusicCountryMusic.languages(region: region)
            #expect(Set(l).count == l.count, "\(region)")
            #expect(l.allSatisfy { $0 != .latin }, "\(region)")
        }
    }

    @Test func theCountrysLanguagesLeadTheTilesEachOnce() {
        let tiles = ["telugu", "hindi", "korean", "tamil"].compactMap { MusicLanguage(rawValue: $0) }.map {
            MusicCategory(name: $0.displayName, kind: .language, target: .search("x"), language: $0, stableName: $0.englishName)
        }
        let out = MusicCountryMusic.leading(tiles, region: "in")
        #expect(out.prefix(3).compactMap(\.language) == [MusicLanguage(rawValue: "hindi")!, MusicLanguage(rawValue: "telugu")!, MusicLanguage(rawValue: "tamil")!])
        #expect(Set(out.map(\.id)).count == out.count)
        #expect(out.contains { $0.language == MusicLanguage(rawValue: "korean") }, "a tile that is not the country's is kept after")
        #expect(MusicCountryMusic.leading(tiles, region: "").map(\.id) == tiles.map(\.id), "worldwide changes nothing")
    }

    @MainActor @Test func theStoreKeepsOneModelPerLanguageAndLetsTheOldestGo() {
        let s = MusicCountryLanguageStore()
        let a = s.model(for: .telugu)
        #expect(s.model(for: .telugu) === a)
        let others = MusicLanguageCatalog.countryLanguages["in"]!.compactMap { MusicLanguage(stated: $0) }.filter { $0 != .telugu }
        for l in others.prefix(20) { _ = s.model(for: l) }
        #expect(s.model(for: .telugu) !== a, "past sixteen untouched, the oldest is let go")
        let b = s.model(for: others[0])
        for l in others.dropFirst().prefix(30) { _ = s.model(for: l); _ = s.model(for: others[0]) }
        #expect(s.model(for: others[0]) === b, "a language in use stays")
    }
}
