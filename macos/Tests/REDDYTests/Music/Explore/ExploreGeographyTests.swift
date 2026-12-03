import Testing
import Foundation
@testable import REDDY

/// Geographic charts (Section 2.3): continents and regions from the system's data, the country directory, what a country really has, and that nothing worldwide or invented stands in for a missing ranking.
@Suite struct ExploreGeographyTests {
    private let registry = ExploreCapabilityRegistry.builtIn(spotifyCountries: ["us", "gb"], learned: ExploreLearnedTables(deezerCharts: ["us": "1", "in": "2"]))

    // MARK: continents and regions

    @Test func theAmericasAreSplitIntoNorthAndSouthAndEveryApprovedCountryHasOneContinent() {
        #expect(ExploreRegions.continent(of: "us") == ExploreRegions.northAmerica && ExploreRegions.continent(of: "mx") == ExploreRegions.northAmerica && ExploreRegions.continent(of: "ca") == ExploreRegions.northAmerica)
        #expect(ExploreRegions.continent(of: "br") == ExploreRegions.southAmerica)
        for p in ExploreScope.places() { #expect(ExploreRegions.continent(of: p.code) != nil, "\(p.code) sits in a continent") }
        let continents = Set(ExploreScope.places().compactMap { ExploreRegions.continent(of: $0.code) })
        #expect(continents.count == 6, "Asia, Europe, North America, South America, Africa and Oceania")
        #expect(continents.allSatisfy { ExploreRegions.isContinent($0) })
    }

    @Test func regionsComeFromTheSystemAndAreNotContinents() {
        #expect(ExploreRegions.subregion(of: "in") == "034" && !ExploreRegions.isContinent("034"))
        #expect(ExploreRegions.subregion(of: "br") == nil, "South America has no smaller part here")
        let india = ExploreRegions.places(in: "034", from: ExploreScope.places()).map(\.code)
        #expect(india == ["in"])
        #expect(ExploreRegions.places(in: "142", from: ExploreScope.places()).count > ExploreRegions.places(in: "034", from: ExploreScope.places()).count)
    }

    // MARK: the directory

    @Test func theDirectoryFiltersByTextContinentRegionAndKindAndKeepsTheRegistryOrder() {
        let all = ExploreGeography.directory(registry: registry).map(\.code)
        #expect(all == ExploreScope.countryCodes, "the default order is the approved registry's")
        #expect(ExploreGeography.directory(query: "ind", registry: registry).map(\.code).contains("in"))
        let europe = ExploreGeography.directory(continent: "150", registry: registry).map(\.code)
        #expect(Set(europe).isSuperset(of: ["gb", "de", "fr"]) && !europe.contains("us"))
        #expect(ExploreGeography.directory(region: "034", registry: registry).map(\.code) == ["in"])
        let names = ExploreGeography.directory(order: .alphabetical, registry: registry).map(\.name)
        #expect(names == names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        #expect(ExploreGeography.directory(type: .playlists, registry: registry).isEmpty, "no source ranks playlists for a country, so no country is listed for it")
    }

    // MARK: what a country has

    @Test func aCountryOnlyHasWhatASourceGivesForACountryAndNeverTheWorldsCharts() {
        let sources = registry.regionalSources(for: .songs, region: "us").map(\.providerID)
        #expect(!sources.contains(ListenBrainzDiscoveryProvider.id) && !sources.contains(AudiusTrendingDiscoveryProvider.id), "worldwide sources are not country charts")
        #expect(!sources.contains(JioSaavnDiscoveryProvider.id), "a list that follows a language is not a country chart")
        #expect(registry.regionalSources(for: .playlists, region: "us").isEmpty, "Deezer's national charts are songs only")
        #expect(ExploreGeography.types(for: "us", registry: registry).contains(.songs))
        #expect(!ExploreGeography.types(for: "us", registry: registry).contains(.playlists))
    }

    @Test func aPageForAKindNoSourceGivesIsNotOffered() {
        let sections = ExploreGeography.sections(for: "us", registry: registry)
        #expect(sections.contains(.overview) && sections.contains(.songs) && sections.contains(.newReleases))
        #expect(!sections.contains(.playlists))
    }

    @Test func aCountrysShelvesAreItsOwnChartsWithTheSameIdentityTheChartDetailOpens() {
        let shelves = ExploreGlobalShelf.shelves(for: .overview, registry: registry, region: "in")
        #expect(!shelves.isEmpty && shelves.allSatisfy { $0.region == "in" })
        #expect(!shelves.contains { $0.kind == .mostListened || $0.kind == .trending }, "no worldwide measure on a country page")
        let top = shelves.first { $0.kind == .top && $0.type == .songs }
        #expect(top != nil)
        if let top {
            #expect(ExploreChartID(top.selection()) == ExploreChartID(ExploreSelection(tab: .charts, region: "in", type: .songs)), "the shelf and the page that opens are one chart")
            #expect(top.selection().region == "in" && top.selection().languages.isEmpty)
            #expect(top.title.contains(MusicDiscoveryRegion.name("in")))
        }
        let world = ExploreGlobalShelf.shelves(for: .overview, registry: registry)
        #expect(world.allSatisfy { $0.region.isEmpty }, "the world's shelves are unchanged")
    }

    @Test func chartCardsAreOnlyForCountriesThatHaveThatKindAndNeedNoRequest() {
        let songs = ExploreGeography.chartCards(type: .songs, registry: registry)
        #expect(songs.count == ExploreScope.countryCodes.count || !songs.isEmpty)
        #expect(Set(songs.map(\.id)).count == songs.count)
        #expect(ExploreGeography.chartCards(type: .playlists, registry: registry).isEmpty)
    }
}
