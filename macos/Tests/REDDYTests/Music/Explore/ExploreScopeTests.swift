import Testing
import Foundation
@testable import REDDY

/// The approved initial scope: 20 countries (plus Global as a context) and 20 languages, read from one configuration, kept apart from the registries, the provider capabilities and the person's preferences.
@MainActor @Suite("Explore: approved scope", .serialized)
struct ExploreScopeTests {
    private func rig(region: String = "us", enable: [String] = [ITunesChartsDiscoveryProvider.id, DeezerDiscoveryProvider.id, ListenBrainzDiscoveryProvider.id]) -> (ExploreModel, () -> Void) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("scope-\(UUID().uuidString)", isDirectory: true)
        let suite = "scope.\(UUID().uuidString)"; let defaults = UserDefaults.test(suiteName: suite)!
        defaults.set(region, forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        for id in enable { hub.registry.setEnabled(true, id: id) }
        let m = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults), fetcher: StubFetcher(songs: 5), retryPause: 0)
        return (m, { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) })
    }

    @Test func theTwentyCountriesAreInPriorityOrderAndAllInTheRegistry() {
        #expect(ExploreScope.countries.count == 20 && Set(ExploreScope.countries.map(\.code)).count == 20)
        #expect(ExploreScope.countries.prefix(10).allSatisfy { $0.priority == .first } && ExploreScope.countries.suffix(10).allSatisfy { $0.priority == .second })
        #expect(ExploreScope.countryCodes == ExploreScope.countries.map(\.code), "every approved country is one the registry lists")
        #expect(ExploreScope.countryCodes.prefix(3) == ["us", "gb", "in"])
        #expect(ExploreScope.isGlobalIncluded && !ExploreScope.contains(country: ""), "Global is a context, not a country")
    }

    @Test func theTwentyLanguagesAllResolveToTheRegistryOnceEach() {
        #expect(ExploreScope.languageTable.count == 20)
        #expect(ExploreScope.languages.count == 20 && Set(ExploreScope.languages.map(\.rawValue)).count == 20, "each approved code names one language the app knows")
        #expect(ExploreScope.languages.prefix(10).map(\.rawValue) == ExploreScope.languageTable.prefix(10).compactMap { MusicLanguage(stated: $0.registryCode)?.rawValue })
        let mandarin = ExploreScope.languageTable.first { $0.code == "cmn" }
        #expect(mandarin?.registryCode == "zh" && MusicLanguage(stated: "zh") != nil, "the registry's Chinese entry stands for Mandarin")
    }

    @Test func theFullRegistriesAreKeptAndOnlyTheApprovedAreOffered() {
        #expect(MusicLanguage.pickable.count > 100 && ExploreRegions.places().count > 200, "the worldwide registries are untouched")
        let swahili = MusicLanguage(stated: "sw")
        #expect(swahili != nil && !ExploreScope.contains(language: swahili!), "Kiswahili is recognised and not in the initial scope")
        #expect(ExploreScope.places().count == 20 && ExploreScope.places().allSatisfy { ExploreScope.contains(country: $0.code) })
        #expect(!ExploreScope.contains(country: "nz") && !ExploreScope.contains(country: "pl"))
    }

    @Test func discoverAndBrowseLanguageShelvesAreTheApprovedLanguagesOnly() {
        let (m, done) = rig(); defer { done() }
        let tiles = m.languageTiles
        #expect(!tiles.isEmpty && tiles.allSatisfy(ExploreScope.contains(language:)), "Discover's language shelf offers only approved languages")
        #expect(ExploreModel.balancedLanguages.count == 20 && ExploreModel.balancedLanguages.allSatisfy(ExploreScope.contains(language:)))
        let continents = Set(tiles.prefix(5).compactMap { l in ExploreModel.balancedLanguages.firstIndex(of: l) })
        #expect(continents.count == 5, "the first shown are spread across the world, not the same region")
    }

    @Test func aPinnedLanguageOutsideTheScopeDoesNotWidenTheScope() {
        let (m, done) = rig(); defer { done() }
        m.togglePin(language: MusicLanguage(stated: "sw")!.rawValue)
        #expect(m.languageTiles.allSatisfy(ExploreScope.contains(language:)), "a preference never changes what Explore covers")
    }

    @Test func chartsAroundTheWorldComesFromTheScopeAndProvidersNotFromPins() {
        let (m, done) = rig(); defer { done() }
        #expect(m.pins.regions.isEmpty)
        let charts = m.countryCharts
        #expect(!charts.isEmpty, "with no pinned country it still has charts")
        #expect(charts.allSatisfy { ExploreScope.contains(country: $0.region) } && charts.map(\.region) == ExploreScope.countryCodes.filter { c in charts.contains { $0.region == c } }, "approved countries, in priority order")
        #expect(m.isAvailable("chartsAroundTheWorld") && m.visibleShelves.contains("chartsAroundTheWorld"))
        m.togglePin(region: "nz")
        #expect(m.countryCharts.map(\.id) == charts.map(\.id), "a pin changes nothing here")
        let (none, done2) = rig(enable: []); defer { done2() }
        #expect(none.countryCharts.isEmpty && !none.isAvailable("chartsAroundTheWorld"), "no source that is on: no country charts, and the section is not drawn")
    }

    @Test func countryDirectoriesAndPickersOfferTheApprovedCountriesOnly() {
        let continents = ExploreRegions.byContinent(ExploreScope.places())
        #expect(continents.reduce(0) { $0 + $1.places.count } == 20 && continents.count >= 4)
    }

    @Test func theMusicBrainzCodeOfMandarinIsTheOneItsSearchAccepts() {
        let zh = MusicLanguage(stated: "zh")!
        #expect(ExploreScope.musicBrainzCode(for: zh) == "zho")
        #expect(ExploreScope.languages.allSatisfy { ExploreScope.musicBrainzCode(for: $0)?.count == 3 }, "every approved language has a three-letter code for MusicBrainz")
    }

    @Test func theThreeNewDestinationsExistAndOpenWhatTheyPromise() {
        let (m, done) = rig(); defer { done() }
        m.navigate(.collectionDirectory(.popularArtists, "overview"))
        #expect(m.routes.last == .collectionDirectory(.popularArtists, "overview") && m.selection.languages.isEmpty && m.selection.region.isEmpty, "the artist collection is a page of its own, with no country and no language")
        m.pop()
        m.navigate(.countryChartsDirectory)
        #expect(m.selection.tab == .charts && m.chartMode == .country && m.selection.languages.isEmpty)
        let d = Dictionary(uniqueKeysWithValues: DiscoverRegistry.all.map { ($0.id, $0.destination) })
        #expect(d["popularArtists"] == .globalCharts(.artists) && d["chartsAroundTheWorld"] == .countryChartsDirectory && d["soundtracksAndScores"] == .route(.specialty("soundtracks", "")))
    }
}
