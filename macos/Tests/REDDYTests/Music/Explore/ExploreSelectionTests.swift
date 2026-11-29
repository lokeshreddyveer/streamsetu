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

    // MARK: deep links

    @Test func everyKindOfSelectionSurvivesALink() {
        let countries = Array(MusicDiscoveryRegion.supported.map(\.code).enumerated().filter { $0.offset % 17 == 0 }.map(\.element)) + [""]
        let languages = MusicLanguage.pickable.map(\.rawValue)
        var checked = 0
        for (i, region) in countries.enumerated() {
            for tab in ExploreTab.allCases {
                let s = ExploreSelection(tab: tab, region: region, languages: Array(languages.dropFirst(i).prefix(i % 4)), window: ExploreTimeWindow.allCases[i % 3],
                                         type: ExploreChartType.allCases[i % 4], genre: i % 2 == 0 ? "indian-music" : nil)
                #expect(ExploreDeepLink.selection(from: ExploreDeepLink.url(for: s)) == s.normalized(), "\(s)")
                checked += 1
            }
        }
        #expect(checked >= 40)
    }

    @Test func aLinkIsPlainIdsOnly() {
        let url = ExploreDeepLink.url(for: ExploreSelection(tab: .charts, region: "in", languages: ["telugu", "tamil"], window: .month, type: .albums, genre: "pop"))
        #expect(url.absoluteString == "streamsetu://explore?tab=charts&region=in&lang=telugu,tamil&window=month&type=albums&genre=pop")
        #expect(ExploreDeepLink.url(for: ExploreSelection()).absoluteString == "streamsetu://explore?tab=discover", "defaults are not written")
    }

    @Test func valuesThatDoNotBelongAreDroppedNotGuessedAt() throws {
        let url = try #require(URL(string: "streamsetu://explore?tab=nonsense&region=zzz&lang=telugu,klingonish&window=yearly&type=podcasts"))
        let s = try #require(ExploreDeepLink.selection(from: url))
        #expect(s.tab == .discover && s.region == "" && s.languages == ["telugu"] && s.window == .week && s.type == .songs)
    }

    @Test func onlyAnExploreLinkIsOne() throws {
        for text in ["streamsetu://open?tab=music", "https://example.com/explore?tab=charts", "streamsetu://other", "streamsetu://explore.evil/?tab=charts"] {
            #expect(ExploreDeepLink.selection(from: try #require(URL(string: text))) == nil, "\(text)")
        }
        #expect(ExploreDeepLink.selection(from: try #require(URL(string: "STREAMSETU://EXPLORE?tab=charts"))) != nil, "scheme and host are not case sensitive")
    }
}
