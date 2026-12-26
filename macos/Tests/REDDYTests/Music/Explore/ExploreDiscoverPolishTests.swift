import Testing
import Foundation
@testable import REDDY

/// Discover's empty shelves, and the words its tile covers are looked up by.
@MainActor @Suite("Explore: Discover polish")
struct ExploreDiscoverPolishTests {
    @Test func aShelfWithItemsShowsThemWhateverItsSectionSays() {
        for s in [DiscoverSectionState.idle, .loading, .content, .partial, .empty, .failed] {
            #expect(DiscoverSectionState.shelf(hasItems: true, section: s) == .content)
        }
    }

    @Test func anEmptyShelfWaitsWhileItsSectionIsComingAndIsNotDrawnOnceItAnswered() {
        #expect(DiscoverSectionState.shelf(hasItems: false, section: .idle) == .loading)
        #expect(DiscoverSectionState.shelf(hasItems: false, section: .loading) == .loading)
        #expect(DiscoverSectionState.shelf(hasItems: false, section: .partial) == .loading, "the directory is still being completed")
        #expect(DiscoverSectionState.shelf(hasItems: false, section: .content) == .unavailable, "the directory answered and has nothing for this shelf: no title over an empty row")
        #expect(DiscoverSectionState.shelf(hasItems: false, section: .empty) == .unavailable)
        #expect(DiscoverSectionState.shelf(hasItems: false, section: .unavailable) == .unavailable)
        #expect(DiscoverSectionState.shelf(hasItems: false, section: .failed) == .failed, "a failure still offers Try again")
    }

    @Test func anEmptyPreviewShelfFollowsTheCollectionItPreviews() {
        let notAsked: ExploreModel.CollectionContent?? = .some(nil)
        #expect(DiscoverSectionState.shelf(hasItems: false, section: .content, content: notAsked) == .loading)
        #expect(DiscoverSectionState.shelf(hasItems: false, section: .content, content: .some(ExploreModel.CollectionContent.loading)) == .loading)
        #expect(DiscoverSectionState.shelf(hasItems: false, section: .content, content: .some(ExploreModel.CollectionContent.failed)) == .failed)
        #expect(DiscoverSectionState.shelf(hasItems: false, section: .content, content: .some(ExploreModel.CollectionContent.none)) == .unavailable, "a collection with nothing in it is not a shelf")
        #expect(DiscoverSectionState.shelf(hasItems: false, section: .content, content: .some(ExploreModel.CollectionContent.loaded([], Date()))) == .unavailable)
    }

    @Test func aChartCardIsLookedUpByItsPlaceName() {
        #expect(ExploreChartCard.placeWords("gb") == "United Kingdom")
        #expect(ExploreChartCard.placeWords("IN") == "India")
        #expect(ExploreChartCard.placeWords("global") == "global", "a region that is not a country code is used as it is")
    }

    @Test func aCardWithNoCategoryIsLookedUpByItsOwnWords() {
        let era = ExploreCardArt.category(title: "1990s", seed: "decade-1990", kind: .era)
        #expect(era.coverQuery == "1990s hits" && era.thumbnails.isEmpty)
        let chart = ExploreCardArt.category(title: "Top songs · Japan", seed: "x", kind: .generic, coverWords: "Japan")
        #expect(chart.coverQuery == "Japan hits" && chart.name == "Top songs · Japan")
        if let l = MusicLanguage.allCases.first {
            let card = ExploreCardArt.category(title: "anything", seed: l.rawValue, kind: .language)
            #expect(card.kind == .language && card.language == l, "a language card asks by its language, not by the words shown")
        }
    }
}
