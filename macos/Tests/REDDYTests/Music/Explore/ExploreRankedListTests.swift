import Testing
import Foundation
@testable import REDDY

@Suite("Explore: a chart keeps its ranks")
struct ExploreRankedListTests {
    private func chart(_ explicit: Set<Int> = [], n: Int = 12) -> ExploreRankedList<MusicTrack> {
        let tracks = (1...n).map { i -> MusicTrack in var t = HomePersona.track("t\(i)", "Song \(i)", artist: "Artist \(i)"); t.explicit = explicit.contains(i); return t }
        return ExploreRankedList(providerID: "p", title: "Top songs", scope: .region("in"), items: tracks)
    }

    @Test func ranksAreThePlacesTheSourceGaveInItsOrder() {
        let c = chart()
        #expect(c.rows.map(\.rank) == Array(1...12) && c.rows.map(\.item.id) == (1...12).map { "t\($0)" })
        #expect(c.sourceLength == 12 && c.count == 12 && c.hiddenByFilters == 0)
    }

    @Test func aFilterHidesRowsButTheRowsThatStayKeepTheirNumbers() {
        let c = chart().filtered { Int($0.id.dropFirst())! % 3 != 0 }
        #expect(c.rows.map(\.rank) == [1, 2, 4, 5, 7, 8, 10, 11], "ranks have gaps, they are not renumbered")
        #expect(c.hiddenByFilters == 4 && c.sourceLength == 12)
        #expect(c.rows.map(\.item.id) == ["t1", "t2", "t4", "t5", "t7", "t8", "t10", "t11"], "the order is the source's")
    }

    @Test func filtersAddUpAndNeverReorder() {
        let c = chart().filtered { $0.id != "t1" }.filtered { $0.id != "t5" }
        #expect(c.hiddenByFilters == 2 && c.rows.first?.rank == 2)
    }

    @Test func thePageShowsTheFirstFewAndOpeningShowsAll() {
        let c = chart(n: 50)
        #expect(c.preview(5).map(\.rank) == [1, 2, 3, 4, 5])
        #expect(c.preview(10).count == 10 && c.preview(1000).count == 50 && c.preview(0).isEmpty && c.preview(-3).isEmpty)
    }

    @Test func aPreviewAfterAFilterIsTheFirstRowsThatAreShown() {
        let c = chart().filtered { $0.id != "t2" }
        #expect(c.preview(3).map(\.rank) == [1, 3, 4])
    }

    // MARK: the person's switches

    @Test func byDefaultExplicitSongsAreShownAndNothingIsHidden() {
        let p = ExplorePreferences()
        #expect(!p.hideExplicit && !p.playableOnly)
        let c = chart([2, 5])
        #expect(p.apply(c).count == 12, "shown, with their badge on the row")
    }

    @Test func hidingExplicitKeepsTheOtherRanksAndSaysHowManyWereHidden() {
        let c = ExplorePreferences(hideExplicit: true).apply(chart([2, 5]))
        #expect(c.rows.map(\.rank) == [1, 3, 4, 6, 7, 8, 9, 10, 11, 12] && c.hiddenByFilters == 2)
    }

    @Test func playableOnlyUsesWhatTheResolverSaysAndKeepsRanks() {
        let c = ExplorePreferences(playableOnly: true).apply(chart()) { $0.id != "t3" && $0.id != "t4" }
        #expect(c.rows.map(\.rank).prefix(4) == [1, 2, 5, 6] && c.hiddenByFilters == 2)
        #expect(ExplorePreferences(playableOnly: false).apply(chart()) { _ in false }.count == 12, "off: not asked, nothing hidden")
    }

    @Test func bothSwitchesTogether() {
        let c = ExplorePreferences(hideExplicit: true, playableOnly: true).apply(chart([1])) { $0.id != "t2" }
        #expect(c.rows.map(\.rank).first == 3 && c.hiddenByFilters == 2)
    }

    @Test func theSwitchesAreKeptInTheSettings() {
        let d = UserDefaults.test(suiteName: "explore.prefs.\(UUID().uuidString)")!
        #expect(ExplorePreferences(defaults: d) == ExplorePreferences(), "nothing saved: the defaults")
        ExplorePreferences(hideExplicit: true, playableOnly: true).save(to: d)
        #expect(ExplorePreferences(defaults: d) == ExplorePreferences(hideExplicit: true, playableOnly: true))
        ExplorePreferences(hideExplicit: false, playableOnly: true).save(to: d)
        #expect(ExplorePreferences(defaults: d).hideExplicit == false)
    }
}
