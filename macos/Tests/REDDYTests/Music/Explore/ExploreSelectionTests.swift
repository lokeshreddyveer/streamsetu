import Testing
import Foundation
@testable import REDDY

@Suite("Explore: selection and deep links")
struct ExploreSelectionTests {
    @Test func aBadCountryBecomesWorldwideAndAGoodOneIsLowerCased() {
        #expect(ExploreSelection(region: "IN").region == "in")
        for bad in ["usa", "1x", "u", "ü!", " in", "in ", "--"] { #expect(ExploreSelection(region: bad).region == "", "\(bad)") }
        #expect(ExploreSelection().isWorldwide)
    }

    @Test func languagesAreValidatedOnceEachAndAtMostFive() {
        let all = MusicLanguage.pickable.map(\.rawValue)
        let s = ExploreSelection(languages: ["not-a-language", all[0], all[0], all[1], all[2], all[3], all[4], all[5], all[6]])
        #expect(s.languages == Array(all[0...4]))
        #expect(s.languages.count == ExploreSelection.languageLimit)
        #expect(ExploreSelection(languages: ["nope"]).hasLanguage == false)
    }

    @Test func aBlankGenreIsNone() {
        #expect(ExploreSelection(genre: "  ").genre == nil)
        #expect(ExploreSelection(genre: " rock ").genre == "rock")
    }

    @Test func switchingTabKeepsEveryOtherChoice() {
        let s = ExploreSelection(tab: .discover, region: "gb", languages: ["telugu"], window: .month, type: .albums, genre: "pop")
        let t = s.on(.charts)
        #expect(t.tab == .charts && t.region == "gb" && t.languages == ["telugu"] && t.window == .month && t.type == .albums && t.genre == "pop")
    }

    @Test func theRouteKeyChangesWithWhatChangesThePage() {
        let base = ExploreSelection(tab: .charts, region: "in")
        let keys: Set<String> = [base.routeKey, base.on(.browse).routeKey, ExploreSelection(tab: .charts, region: "us").routeKey,
                                 ExploreSelection(tab: .charts, region: "in", languages: ["telugu"]).routeKey, ExploreSelection(tab: .charts, region: "in", window: .today).routeKey,
                                 ExploreSelection(tab: .charts, region: "in", type: .albums).routeKey, ExploreSelection(tab: .charts, region: "in", genre: "pop").routeKey]
        #expect(keys.count == 7)
    }
}
