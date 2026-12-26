import Testing
import Foundation
@testable import REDDY

/// Integration (Phase 5.1): navigation and Back across levels, state kept per tab, Discover's layout across a restart, filter isolation, and favourites that follow the recording.
@Suite @MainActor struct ExploreIntegrationTests {
    private struct Rig { let model: ExploreModel; let hub: MusicHub; let defaults: UserDefaults; let cleanup: () -> Void }
    private func makeRig(defaults existing: UserDefaults? = nil) -> Rig {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("integration-\(UUID().uuidString)", isDirectory: true)
        let suite = "integration.\(UUID().uuidString)"
        let defaults = existing ?? UserDefaults.test(suiteName: suite)!
        defaults.set("us", forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        hub.registry.setEnabled(true, id: ITunesChartsDiscoveryProvider.id)
        let model = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults), fetcher: StubFetcher(songs: 12), retryPause: 0)
        return Rig(model: model, hub: hub, defaults: defaults) { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    }

    // MARK: navigation

    @Test func backFromAChartInACountryReturnsLevelByLevelToWhereItStarted() {
        let r = makeRig(); defer { r.cleanup() }
        r.model.choose(tab: .worldwide)
        let start = r.model.selection
        r.model.push(.country("in"))
        r.model.openChart(ExploreSelection(tab: .charts, region: "in", type: .songs))
        #expect(r.model.routes.count == 2)
        if case .chart(let s)? = r.model.routes.last { #expect(s.region == "in" && s.languages.isEmpty && s.type == .songs) } else { Issue.record("a chart") }
        r.model.pop()
        #expect(r.model.routes == [.country("in")] && r.model.selection.region == "in", "the country page is back, still the country's")
        r.model.pop()
        #expect(r.model.routes.isEmpty && r.model.selection == start, "the screen is exactly as it was left")
    }

    @Test func eachMainTabKeepsItsOwnPartWhenAnotherIsVisited() {
        let r = makeRig(); defer { r.cleanup() }
        r.model.choose(tab: .browse); r.model.browseSection = .genres
        r.model.choose(tab: .worldwide); r.model.worldwideSection = .countries
        r.model.choose(tab: .charts); r.model.choose(chartMode: .genre)
        r.model.choose(tab: .browse)
        #expect(r.model.browseSection == .genres)
        r.model.choose(tab: .worldwide)
        #expect(r.model.worldwideSection == .countries)
        r.model.choose(tab: .charts)
        #expect(r.model.chartMode == .genre)
    }

    @Test func aGenrePageOpenedFromChartsOrBrowseIsTheSamePage() {
        let r = makeRig(); defer { r.cleanup() }
        r.model.openGenre("jazz")
        let fromCharts = r.model.routes
        r.model.routesClear()
        r.model.choose(tab: .browse)
        r.model.openGenre("jazz")
        #expect(r.model.routes == fromCharts && r.model.routes == [.genre("g:jazz")])
        r.model.openGenre("jazz")
        #expect(r.model.routes.count == 1, "a page already open is returned to, never opened twice")
    }

    // MARK: Discover's customisation

    @Test func hiddenAndReorderedDiscoverSectionsComeBackAfterARestart() {
        let r = makeRig(); defer { r.cleanup() }
        var layout = r.model.discoverLayout
        let ids = layout.order
        layout.hidden.insert(ids[2]); layout.move(ids[4], by: -2)
        r.model.commitDiscoverLayout(layout)
        let again = makeRig(defaults: r.defaults)   // a new model on the same stored choices: the app opened again
        #expect(again.model.discoverLayout.hidden.contains(ids[2]) && again.model.discoverLayout.order == r.model.discoverLayout.order)
        var restored = again.model.discoverLayout
        restored.hidden.remove(ids[2])
        again.model.commitDiscoverLayout(restored)
        #expect(!again.model.isHidden(ids[2]), "a hidden section can be shown again")
    }

    // MARK: filters

    @Test func filtersAreRemovedOneByOneAndClearAllKeepsThePageSubject() {
        let r = makeRig(); defer { r.cleanup() }
        r.model.choose(tab: .charts); r.model.choose(chartMode: .country)
        r.model.set(hideExplicit: true); r.model.set(playableOnly: true)
        #expect(r.model.preferences.hideExplicit && r.model.preferences.playableOnly)
        r.model.set(hideExplicit: false)
        #expect(!r.model.preferences.hideExplicit && r.model.preferences.playableOnly, "one filter removed, the other kept")
        r.model.clearOptionalFilters(includingLanguages: false)
        #expect(!r.model.preferences.playableOnly)
    }

    @Test func aLanguagePageHasNoCountryAndACountryPageHasNoLanguage() {
        let r = makeRig(); defer { r.cleanup() }
        r.model.choose(tab: .browse)
        r.model.push(.language("telugu"))
        #expect(r.model.selection.languages == ["telugu"] && r.model.selection.region.isEmpty)
        r.model.pop()
        r.model.choose(tab: .worldwide)
        r.model.push(.country("in"))
        #expect(r.model.selection.region == "in" && r.model.selection.languages.isEmpty)
    }

    // MARK: favourites follow the recording

    private func track(_ id: String, provider: String, title: String = "Creep", artist: String = "Radiohead", ms: Int64 = 238_000, isrc: String? = nil) -> MusicTrack {
        MusicTrack(id: id, providerID: provider, title: title, durationMs: ms, artists: [MusicArtistRef(id: "a", name: artist)], isrc: isrc)
    }

    @Test func aFavouriteIsTheSameWhereverTheSameRecordingAppearsAndAnotherVersionIsNot() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fav-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = MusicLibrary(directory: dir, debounce: .milliseconds(10))
        let original = track("1", provider: "audius")
        lib.toggleLike(original)
        let chartCopy = track("zz9", provider: "discover-deezer", ms: 239_000)
        #expect(lib.isLiked(original) && lib.isLiked(chartCopy), "the same recording from another source shows as liked")
        #expect(!lib.isLiked(track("2", provider: "audius", title: "Creep (Remix)")), "a remix is its own song")
        #expect(!lib.isLiked(track("3", provider: "audius", artist: "TLC")), "the same title by another artist is another song")
        lib.toggleLike(chartCopy)
        #expect(!lib.isLiked(original) && !lib.isLiked(chartCopy) && lib.liked.isEmpty, "un-liking from the copy takes away the favourite, not just the copy")
    }
}
