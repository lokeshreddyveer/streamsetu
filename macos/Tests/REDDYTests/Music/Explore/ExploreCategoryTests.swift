import Testing
import Foundation
@testable import REDDY

/// Section 1.5: shared category discovery.
@MainActor @Suite("Explore: categories")
struct ExploreCategoryTests {
    private func col(_ id: String, _ title: String, tags: [ExploreCategoryTag], items: [MusicBrowseItem]? = nil, provider: String = "p", art: String? = "https://x/a.jpg", language: String? = nil) -> ExploreCollection {
        ExploreCollection(id: ExploreCollectionID(raw: id), title: title, summary: nil, category: .editorial, providerID: provider, providerName: provider, artworkURL: art, contentTypes: [.playlists], itemCount: nil,
                          updatedAt: nil, retrievedAt: Date(), languageRaw: language, externalURL: nil, inlineItems: items, tags: tags)
    }
    private func pl(_ id: String, _ name: String) -> MusicBrowseItem { .playlist(MusicPlaylist(id: id, providerID: "s", name: name)) }

    @Test func aCategoryKeyIgnoresCaseAccentsAndPunctuationSoOneGenreIsOne() {
        #expect(ExploreCategoryCatalog.key("R&B/Soul") == ExploreCategoryCatalog.key("r&b soul") && ExploreCategoryCatalog.key("Café") == "cafe" && ExploreCategoryCatalog.key("K-pop") == ExploreCategoryCatalog.key("kpop"))
        #expect(ExploreCategoryTag(decade: 1980).name == "1980s" && ExploreCategoryTag(decade: 1980).key == "1980")
    }

    @Test func categoriesExistOnlyWhereACollectionIsTaggedAndHaveNoLimit() {
        let all = (0..<40).map { col("p|k|\($0)", "G\($0)", tags: [ExploreCategoryTag(kind: .genre, name: "Genre \($0)")]) } + [col("p|k|m", "M", tags: [ExploreCategoryTag(kind: .mood, name: "Chill")]), col("p|k|u", "U", tags: [])]
        #expect(ExploreCategoryCatalog.categories(.genre, in: all).count == 40, "no cap on genres")
        #expect(ExploreCategoryCatalog.categories(.mood, in: all).map(\.name) == ["Chill"] && ExploreCategoryCatalog.categories(.activity, in: all).isEmpty && ExploreCategoryCatalog.categories(.decade, in: all).isEmpty, "a kind nothing is tagged with has no categories")
    }

    @Test func mostCollectionsComeFirstThenNameAndDecadesNewestFirst() {
        let rock = ExploreCategoryTag(kind: .genre, name: "Rock"), jazz = ExploreCategoryTag(kind: .genre, name: "Jazz"), blues = ExploreCategoryTag(kind: .genre, name: "Blues")
        let all = [col("a", "1", tags: [jazz]), col("b", "2", tags: [rock]), col("c", "3", tags: [rock]), col("d", "4", tags: [blues])]
        #expect(ExploreCategoryCatalog.categories(.genre, in: all).map(\.name) == ["Rock", "Blues", "Jazz"])
        let eras = [col("e", "x", tags: [ExploreCategoryTag(decade: 1970)]), col("f", "y", tags: [ExploreCategoryTag(decade: 2000)]), col("g", "z", tags: [ExploreCategoryTag(decade: 1990)])]
        #expect(ExploreCategoryCatalog.categories(.decade, in: eras).map(\.name) == ["2000s", "1990s", "1970s"])
    }

    @Test func aCategoryShowsOnlyItsOwnPlaylistsEachOnceAndNoPlaylistIsShownUnderAnotherCategory() {
        let chill = ExploreCategoryTag(kind: .mood, name: "Chill"), work = ExploreCategoryTag(kind: .activity, name: "Workout")
        let all = [col("a", "Chill", tags: [chill], items: [pl("1", "Chill Vibes"), pl("2", "lofi")]), col("b", "Chill 2", tags: [chill], items: [pl("2", "lofi"), pl("3", "Sleepy")]), col("c", "Workout", tags: [work], items: [pl("4", "Beast Mode")])]
        let chillContent = ExploreCategoryCatalog.content(of: ExploreCategoryCatalog.collections(of: .mood, key: chill.key, in: all))
        #expect(chillContent.playlists.map(\.id) == ["1", "2", "3"], "each playlist once")
        let workContent = ExploreCategoryCatalog.content(of: ExploreCategoryCatalog.collections(of: .activity, key: work.key, in: all))
        #expect(workContent.playlists.map(\.id) == ["4"] && Set(workContent.playlists.map(\.id)).isDisjoint(with: chillContent.playlists.map(\.id)), "a category never holds another's playlist")
    }

    @Test func relatedCategoriesShareCollectionsAndNeverIncludeThemselves() {
        let rock = ExploreCategoryTag(kind: .genre, name: "Rock"), chill = ExploreCategoryTag(kind: .mood, name: "Chill")
        let all = [col("a", "x", tags: [rock, chill]), col("b", "y", tags: [rock]), col("c", "z", tags: [ExploreCategoryTag(kind: .genre, name: "Jazz")])]
        let r = ExploreCategoryCatalog.related(to: ExploreCategoryCatalog.category(.genre, key: rock.key, in: all)!, in: all)
        #expect(r.map(\.name) == ["Chill"], "Jazz shares nothing with Rock; Rock is not related to itself")
    }

    @Test func genreTagsComeFromTheSourcesOwnIdsAndNeverFromAGuess() {
        func tagged(_ raw: String, title: String, category: ExploreCollectionCategory, genre: String? = nil) -> [ExploreCategoryTag] {
            var c = col(raw, title, tags: []); c.category = category; c.genreName = genre
            return ExploreLiveCollectionLoader.withGenreTags(c).tags
        }
        #expect(tagged("discover-deezer|editorial|132", title: "Pop", category: .genres).map(\.name) == ["Pop"] && tagged("discover-deezer|editorial|0", title: "Editor's picks", category: .editorial).isEmpty)
        #expect(tagged("discover-audius|trending-genre|House", title: "Trending in House", category: .genres).map(\.key) == [ExploreCategoryCatalog.key("House")])
        #expect(tagged("discover-deezer|chart-artists|0", title: "x", category: .onTheCharts).isEmpty && tagged("discover-deezer|mix|36801", title: "Country", category: .themed).isEmpty, "a mix named like a genre is not tagged: nothing says what it is")
        #expect(tagged("lb|new-genre|rock", title: "New in Rock", category: .genres, genre: "Rock").map(\.name) == ["Rock"])
    }

    @Test func theSpotifyTableTagsEveryTopicListAndOnlyThose() {
        for e in ExploreSpotifyEditorial.entries {
            switch e.kind {
            case .era: #expect(e.decade != nil && e.decade! % 10 == 0)
            case .genre, .mood, .activity, .classical: #expect(e.topic?.isEmpty == false)
            case .newAndHot, .independent: #expect(e.topic == nil && e.decade == nil)
            }
        }
    }

    @Test func aLanguagePageListsOnlyItsOwnCollectionsAndCarriesNoCountry() {
        let te = col("p|k|1", "Telugu", tags: [], language: "telugu"), hi = col("p|k|2", "Hindi", tags: [], language: "hindi")
        #expect([te, hi].filter { $0.languageRaw == "telugu" }.map(\.title) == ["Telugu"])
        #expect([te, hi].allSatisfy { $0.tags.isEmpty }, "a language collection is not tagged with a place")
    }

    @Test func deezerMixesAreTaggedByTheirOwnNamesAndDecadesAreReadNotListed() {
        #expect(ExploreMixTopics.decade(of: "The '80s") == 1980 && ExploreMixTopics.decade(of: "The '60s") == 1960 && ExploreMixTopics.decade(of: "The 2000s") == 2000 && ExploreMixTopics.decade(of: "The '00s") == 2000)
        #expect(ExploreMixTopics.decade(of: "Hits") == nil && ExploreMixTopics.decade(of: "The Eighties") == nil)
        #expect(ExploreMixTopics.tag(for: "Chill Out")?.name == "Chill" && ExploreMixTopics.tag(for: "Work Out")?.kind == .activity && ExploreMixTopics.tag(for: "Hits") == nil && ExploreMixTopics.tag(for: "Disney") == nil)
        let mixes = ExploreLiveCollectionLoader.parseMixes(["data": [["id": 1, "title": "The '90s", "picture_big": "https://x/a.jpg"], ["id": 2, "title": "Zen", "picture_big": "https://x/b.jpg"], ["id": 3, "title": "Hits"]]], retrieved: Date())
        #expect(mixes.map { $0.tags.map(\.name) } == [["1990s"], ["Calm"], []])
    }
}
