import Testing
import Foundation
@testable import REDDY

/// Worldwide (Phase 4): Global and Countries, a country's pages, and that a country is never mixed with a language, a continent page or a city.
@Suite @MainActor struct ExploreWorldwideTests {
    private struct Rig { let model: ExploreModel; let cleanup: () -> Void }
    private func makeRig() -> Rig {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("worldwide-\(UUID().uuidString)", isDirectory: true)
        let suite = "worldwide.\(UUID().uuidString)"
        let defaults = UserDefaults.test(suiteName: suite)!
        defaults.set("us", forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        hub.registry.setEnabled(true, id: ITunesChartsDiscoveryProvider.id)
        let model = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults), fetcher: StubFetcher(songs: 12), retryPause: 0)
        return Rig(model: model) { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    }
    private let registry = ExploreCapabilityRegistry.builtIn(spotifyCountries: ["us", "in"], learned: ExploreLearnedTables(deezerCharts: ["us": "1"]))

    @Test func aCountryHasOverviewTheKindsASourceGivesAndNewReleasesAndNothingElse() {
        let sections = ExploreGeography.sections(for: "us", registry: registry)
        #expect(sections.first == .overview && sections.last == .newReleases)
        #expect(Set(sections).isSubset(of: [.overview, .songs, .albums, .artists, .playlists, .newReleases]))
        #expect(!sections.contains(.playlists), "no source ranks playlists for a country, so the page is not offered")
        #expect(ExploreCountrySection.allCases.count == 6, "Overview, Songs, Albums, Artists, Playlists, New releases")
        for c in ExploreScope.countryCodes { #expect(ExploreGeography.sections(for: c, registry: registry).contains(.newReleases)) }
    }

    @Test func worldwideIsGlobalAndCountriesAndRemembersWhichIsOpen() {
        #expect(ExploreWorldwideSection.allCases == [.global, .countries])
        let r = makeRig()
        defer { r.cleanup() }
        r.model.choose(tab: .worldwide)
        #expect(r.model.worldwideSection == .global && r.model.selection.languages.isEmpty && r.model.selection.region.isEmpty)
        r.model.worldwideSection = .countries
        r.model.push(.country("jp")); r.model.pop()
        #expect(r.model.worldwideSection == .countries, "Back returns to the part that was open")
    }

    @Test func openingACountryNeverCarriesALanguageAndLeavingGivesTheScreenBack() {
        let r = makeRig()
        defer { r.cleanup() }
        r.model.choose(tab: .charts); r.model.choose(chartMode: .language); r.model.choose(languages: ["telugu"])
        r.model.choose(tab: .worldwide)
        let before = r.model.selection
        r.model.push(.country("in"))
        #expect(r.model.selection.region == "in" && r.model.selection.languages.isEmpty, "a country and a language are never combined")
        r.model.pop()
        #expect(r.model.selection == before)
    }

    @Test func aCountryChartAndTheChartOpenedFromItAreOneChart() {
        let countryShelf = ExploreGlobalShelf.shelves(for: .songs, registry: registry, region: "us").first { $0.kind == .top }
        #expect(countryShelf?.selection() == ExploreSelection(tab: .charts, region: "us", type: .songs), "View charts opens this chart")
        #expect(ExploreChartID(ExploreSelection(tab: .charts, region: "us", type: .songs)) != ExploreChartID(ExploreSelection(tab: .charts, region: "in", type: .songs)))
    }

    @Test func playlistCaptionsDropViewCountsAndKeepTheMaker() {
        #expect(MusicPlaylistCaption.withoutViewCounts("Yagna Teja Reddy • 43M views") == "Yagna Teja Reddy")
        #expect(MusicPlaylistCaption.withoutViewCounts("Mango Music • 2M views • Updated today") == "Mango Music • Updated today")
        #expect(MusicPlaylistCaption.withoutViewCounts("1.2K views") == "")
        #expect(MusicPlaylistCaption.withoutViewCounts("A mix of views and sounds") == "A mix of views and sounds")
        #expect(MusicPlaylistCaption.line(MusicPlaylist(id: "1", providerID: "p", name: "x", summary: "Maker • 43M views")) == "Maker")
    }
}
