import Testing
import Foundation
@testable import REDDY

@MainActor @Suite("Explore: presentation state (layout, routes, customize, sources)", .serialized)
struct ExploreUIStateTests {
    private struct Rig { let model: ExploreModel; let hub: MusicHub; let defaults: UserDefaults; let cleanup: () -> Void }

    private func rig(region: String = "us", enable: [String] = [ITunesChartsDiscoveryProvider.id], fetcher: (any ExploreFetching)? = nil, defaults existing: UserDefaults? = nil) -> Rig {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("uistate-\(UUID().uuidString)", isDirectory: true)
        let suite = "uistate.\(UUID().uuidString)"
        let defaults = existing ?? UserDefaults.test(suiteName: suite)!
        defaults.set(region, forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        for id in enable { hub.registry.setEnabled(true, id: id) }
        let model = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults), fetcher: fetcher ?? StubFetcher(songs: 12), retryPause: 0)
        return Rig(model: model, hub: hub, defaults: defaults) { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    }

    // MARK: the layout follows the width the page really has

    @Test func theLayoutBreakpointsAreTheSpecsAndEveryWidthHasOne() {
        #expect(ExploreLayout(contentWidth: 699).size == .compact && ExploreLayout(contentWidth: 700).size == .medium)
        #expect(ExploreLayout(contentWidth: 1049).size == .medium && ExploreLayout(contentWidth: 1050).size == .wide)
        #expect(ExploreLayout(contentWidth: 640).rankedPreviewColumns == 1 && ExploreLayout(contentWidth: 1100).rankedPreviewColumns == 2)
        #expect(!ExploreLayout(contentWidth: 700).showsAlbumColumn && ExploreLayout(contentWidth: 1100).showsAlbumColumn, "the album column appears only when there is room for it")
        for w in stride(from: 200.0, through: 3000.0, by: 50.0) {
            let l = ExploreLayout(contentWidth: w)
            #expect(l.cards(minimum: 150) >= 1, "at least one card fits at \(w)")
            #expect(l.cardSpacing > 0 && l.sectionSpacing > 0)
        }
    }

    // MARK: customize Discover

    @Test func theDiscoverLayoutIsKeptAndAShelfAddedLaterStillAppears() {
        let suite = "uilayout.\(UUID().uuidString)"; let d = UserDefaults.test(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        var l = ExploreDiscoverLayout()
        l.hidden.insert("communityFavorites"); l.move("exploreByLanguage", by: -1); l.save(d)
        let back = ExploreDiscoverLayout.load(d)
        #expect(back.hidden == ["communityFavorites"] && back.order.firstIndex(of: "exploreByLanguage")! < back.order.firstIndex(of: "chartsAroundTheWorld")!)
        // an older stored layout that lacks a newer shelf: the shelf is still there
        let old = ExploreDiscoverLayout(order: ["songs", "featured"], hidden: [])
        #expect(Set(old.completed().order) == Set(DiscoverRegistry.defaultOrder), "an order saved before sections had ids is carried over, and every section is there")
        #expect(old.completed().order.prefix(2) == ["topSongsWorldwide", "chartsAroundTheWorld"])
        d.set(Data("not json".utf8), forKey: ExploreDiscoverLayout.key)
        #expect(ExploreDiscoverLayout.load(d) == ExploreDiscoverLayout(), "a damaged value gives the defaults")
        var edge = ExploreDiscoverLayout(); edge.move(edge.order[0], by: -1); edge.move(edge.order.last!, by: 1)
        #expect(edge.order == DiscoverRegistry.defaultOrder, "moving past an end changes nothing")
    }

    @Test func onlyShelvesASourceCanFillAreOfferedAndHiddenOnesAreNotDrawn() {
        let r = rig(enable: [ITunesChartsDiscoveryProvider.id]); defer { r.cleanup() }
        #expect(!r.model.isAvailable("communityFavorites"), "ListenBrainz is off: no community shelf")
        #expect(r.model.isAvailable("chartsAroundTheWorld"), "Apple serves every approved country: country charts exist without any pinned country")
        #expect(!r.model.isAvailable("topSongsWorldwide"), "Discover is worldwide and Apple publishes per country only: no worldwide songs shelf")
        let full = rig(enable: [ITunesChartsDiscoveryProvider.id, ListenBrainzDiscoveryProvider.id]); defer { full.cleanup() }
        #expect(full.model.isAvailable("communityFavorites") && full.model.isAvailable("topSongsWorldwide"))
        var draft = full.model.discoverLayout
        draft.hidden.insert("topSongsWorldwide"); draft.move("newReleases", by: -3)
        full.model.commitDiscoverLayout(draft)
        #expect(!full.model.visibleShelves.contains("topSongsWorldwide") && full.model.visibleShelves.contains("exploreByLanguage"))
        #expect(full.model.visibleShelves.firstIndex(of: "newReleases")! < full.model.visibleShelves.firstIndex(of: "exploreByLanguage")!)
        full.model.commitDiscoverLayout(ExploreDiscoverLayout())
        #expect(full.model.visibleShelves.contains("topSongsWorldwide"))
        let again = ExploreModel(hub: full.hub, defaults: full.defaults, choice: MusicRegionChoice(defaults: full.defaults), fetcher: StubFetcher(), retryPause: 0)
        #expect(again.discoverLayout == ExploreDiscoverLayout(), "what was restored is what is kept")
    }

    @Test func dragReorderMovesOnlyTheVisibleSectionsAndLeavesHiddenOnesInPlace() {
        var l = ExploreDiscoverLayout()
        let hiddenID = l.order[2]
        l.hidden.insert(hiddenID)
        let visible = l.order.filter { !l.hidden.contains($0) }
        l.reorder(visible: Array(visible.prefix(4)), from: IndexSet(integer: 0), to: 4)
        #expect(l.order[2] == hiddenID, "a hidden section keeps its place")
        #expect(Set(l.order) == Set(DiscoverRegistry.defaultOrder) && l.order.count == DiscoverRegistry.defaultOrder.count, "nothing is lost or repeated")
        #expect(l.order.filter { !l.hidden.contains($0) }.prefix(4).last == visible[0], "the dragged section moved after the others")
    }

    @Test func everyRegisteredSectionIsCustomizableAndSavedPreferencesReconcileWithNewSections() {
        #expect(DiscoverRegistry.all.allSatisfy { $0.isCustomizable && $0.isBuilt })
        #expect(Set(DiscoverRegistry.defaultOrder).count == DiscoverRegistry.all.count, "no duplicate section identity")
        let saved = ExploreDiscoverLayout(order: ["topSongsWorldwide", "newReleases"], hidden: ["musicCultures", "notASectionAnyMore"])
        let done = saved.completed()
        #expect(done.order.prefix(2) == ["topSongsWorldwide", "newReleases"] && Set(done.order) == Set(DiscoverRegistry.defaultOrder))
        #expect(done.hidden.contains("musicCultures"))
    }

    @Test func aHiddenSectionStartsNoLoadingOfItsOwn() {
        let r = rig(enable: [ITunesChartsDiscoveryProvider.id, ListenBrainzDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id]); defer { r.cleanup() }
        var draft = r.model.discoverLayout
        draft.hidden.formUnion(["newReleases", "trendingNow", "topSongsWorldwide"])
        r.model.commitDiscoverLayout(draft)
        r.model.reload()
        #expect(r.model.releases.list == nil && !r.model.releases.isLoading && !r.model.independent.isLoading && !r.model.preview.isLoading)
        r.model.commitDiscoverLayout(ExploreDiscoverLayout())
        r.model.reload()
        #expect(r.model.releases.isLoading || r.model.releases.list != nil, "restored, the section asks again")
    }

    // MARK: routes

    @Test func aPageOpenedAboveATabCloseswithBackAndTheTabIsAsItWasLeft() {
        let r = rig(); defer { r.cleanup() }
        r.model.choose(tab: .browse); r.model.choose(languages: ["telugu"])
        let before = r.model.selection
        r.model.push(.languages); r.model.push(.genres)
        #expect(r.model.routes == [.languages, .genres])
        r.model.pop(); #expect(r.model.routes == [.languages])
        r.model.pop(); #expect(r.model.routes.isEmpty && r.model.selection == before, "back returns to the tab with every choice kept")
        r.model.push(.moods); r.model.choose(tab: .charts)
        #expect(r.model.routes.isEmpty, "choosing another destination closes the pages above")
    }

    @Test func aCountryPageSetsTheCountryAndNeverAChangeOfLanguage() {
        let r = rig(region: "us"); defer { r.cleanup() }
        r.model.choose(languages: ["korean"])
        r.model.push(.country("jp"))
        #expect(r.model.selection.region == "jp" && r.model.selection.languages == ["korean"], "the country changed, the language did not")
    }

    // MARK: sources

    @Test func aChosenSourceReplacesTheChartAndResetGivesAutomaticBack() {
        let r = rig(region: "us", enable: [ITunesChartsDiscoveryProvider.id, ExploreCapabilityRegistry.spotifyRegistryID]); defer { r.cleanup() }
        r.model.choose(tab: .charts)
        let automatic = r.model.plan.plans.map(\.providerID)
        #expect(automatic.count >= 2, "two sources serve the United States")
        r.model.choose(provider: ITunesChartsDiscoveryProvider.id)
        #expect(r.model.plan.plans.map(\.providerID) == [ITunesChartsDiscoveryProvider.id], "the chosen source replaces the others, it does not add a list")
        r.model.reset()
        #expect(r.model.selection.provider == nil)
    }

    @Test func aSelectionStoredBeforeSourcesExistedStillDecodes() throws {
        let old = Data(#"{"tab":"charts","region":"in","languages":["telugu"],"window":"week","type":"songs"}"#.utf8)
        let s = try JSONDecoder().decode(ExploreSelection.self, from: old)
        #expect(s.region == "in" && s.languages == ["telugu"] && s.provider == nil)
    }

    // MARK: what the page offers

    @Test func featuredChartsAreFromWhatIsOnAndNeverRepeat() {
        let r = rig(region: "us", enable: [ITunesChartsDiscoveryProvider.id, ExploreCapabilityRegistry.spotifyRegistryID, DeezerDiscoveryProvider.id]); defer { r.cleanup() }
        r.model.choose(tab: .charts)
        let charts = r.model.featuredCharts()
        #expect(!charts.isEmpty && charts.count <= 8 && Set(charts.map(\.id)).count == charts.count)
        #expect(charts.contains { $0.region == "us" } && charts.contains { $0.region.isEmpty }, "the place and the world")
        let own = r.model.featuredCharts(onlyChosenPlace: true)
        #expect(own.allSatisfy { $0.region == "us" })
        #expect(r.model.worldwideCharts.allSatisfy { $0.region.isEmpty })
        let provider = r.model.capabilities.capabilities.map(\.providerID)
        #expect(charts.allSatisfy { provider.contains($0.provider) }, "only sources that are on")
    }

    @Test func aSourceThatIsOnlyAskedIsNotNamedAsKnownToHaveAChart() {
        let r = rig(region: "us", enable: [ITunesChartsDiscoveryProvider.id, ExploreCapabilityRegistry.spotifyRegistryID]); defer { r.cleanup() }
        #expect(r.model.knownChartSources(region: "us") == ["Spotify"], "Spotify published a list for the country; Apple is only asked")
        let place = ExploreRegions.places().map(\.code).first { r.model.knownChartSources(region: $0).isEmpty }!
        #expect(r.model.hasChartSource(region: place), "Apple may have one (it is asked)")
    }

    @Test func aGroupingOfPlacesIsNeverAPlace() {
        for code in ["eu", "un", "ez", "qo"] { #expect(!ExploreRegions.isPlace(code), Comment(rawValue: code)) }
        #expect(ExploreRegions.isPlace("us") && ExploreRegions.isPlace("jp"))
        let continents = ExploreRegions.byContinent(ExploreRegions.places())
        #expect(continents.count >= 5 && continents.allSatisfy { !$0.places.isEmpty })
    }

    @Test func recentRegionsAreNewestFirstOnceEachAndAtMostSix() {
        let r = rig(); defer { r.cleanup() }
        for c in ["fr", "de", "jp", "br", "mx", "it", "es", "fr"] { r.model.choose(region: c) }
        #expect(r.model.recentRegions.first == "fr" && r.model.recentRegions.count == 6 && Set(r.model.recentRegions).count == 6)
    }

    // MARK: refresh keeps what was shown if the source is down

    @Test func refreshAsksAgainButKeepsTheOldCopyWhenTheSourceIsDown() async throws {
        final class Switchable: ExploreFetching, @unchecked Sendable {
            let l = NSLock(); var down = false; var calls = 0
            func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
                let isDown = l.withLock { calls += 1; return down }
                if isDown { throw MusicError.network("down") }
                return (0..<6).map { .track(MusicTrack(id: "\($0)", providerID: plan.providerID, title: "S\($0)", durationMs: 0, artists: [MusicArtistRef(id: "a", name: "A")])) }
            }
            func sourceName(_ providerID: String) -> String { providerID }
        }
        let f = Switchable()
        let o = ExploreOrchestrator(fetcher: f, capabilities: .builtIn(spotifyCountries: []), observations: ExploreObservations(file: nil), retryPause: 0)
        let plan = ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: "us"), registry: .builtIn(spotifyCountries: []))
        _ = await o.load(plan)
        let first = f.l.withLock { f.calls }
        _ = await o.load(plan)
        #expect(f.l.withLock { f.calls } == first, "a second look is from the cache")
        f.l.withLock { f.down = true }
        await o.refresh(plan)
        let r = await o.load(plan)
        #expect(f.l.withLock { f.calls } > first, "refresh asked again")
        #expect(r.primary?.count == 6, "the source is down: the copy that was shown is still shown")
    }

    // MARK: pages that change the choice give it back

    @Test func aLanguagePageSetsOnlyTheLanguageAndBackGivesTheScreenBack() {
        let r = rig(region: "us"); defer { r.cleanup() }
        r.model.choose(tab: .browse)
        let before = r.model.selection
        #expect(before.region.isEmpty && before.languages.isEmpty, "Browse has no country and no language")
        r.model.push(.language("telugu"))
        #expect(r.model.selection.languages == ["telugu"] && r.model.selection.region.isEmpty, "the language is the page's subject; there is no country")
        r.model.pop()
        #expect(r.model.selection == before && r.model.routes.isEmpty)
    }

    @Test func aGenrePageSetsTheGenreWithNoCountryAndBackGivesTheScreenBack() {
        let r = rig(region: "us"); defer { r.cleanup() }
        r.model.choose(tab: .browse)
        let before = r.model.selection
        r.model.push(.genres); r.model.push(.genre("g:pop"))
        #expect(r.model.selection == before, "a genre page keeps its own context and leaves the screen's choice alone")
        r.model.pop(); #expect(r.model.routes == [.genres])
        r.model.pop(); #expect(r.model.selection == before && r.model.routes.isEmpty)
    }

    @Test func nestedPagesUnwindOneAtATimeAndTheTabKeepsItsOwnChoice() {
        let r = rig(region: "us"); defer { r.cleanup() }
        r.model.choose(tab: .worldwide)
        #expect(r.model.selection.region.isEmpty, "Worldwide starts with no country")
        r.model.push(.languages); r.model.push(.country("ca"))
        #expect(r.model.selection.region == "ca")
        r.model.pop()
        #expect(r.model.routes == [.languages] && r.model.selection.region.isEmpty, "back from a country gives the screen back")
        r.model.pop(); #expect(r.model.routes.isEmpty && r.model.selection.tab == .worldwide)
    }

    // MARK: Customize Discover is a draft until Done

    @Test func aDraftLayoutIsKeptOnlyWhenCommittedAndSurvivesARestart() {
        let r = rig(enable: [ITunesChartsDiscoveryProvider.id, ListenBrainzDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id]); defer { r.cleanup() }
        var draft = r.model.discoverLayout
        draft.hidden.insert("topAlbumsWorldwide"); draft.move("exploreByLanguage", by: -2)
        #expect(!r.model.discoverLayout.hidden.contains("topAlbumsWorldwide"), "a draft changes nothing until Done")
        r.model.commitDiscoverLayout(draft)
        #expect(r.model.discoverLayout.hidden.contains("topAlbumsWorldwide") && !r.model.visibleShelves.contains("topAlbumsWorldwide"))
        let again = ExploreModel(hub: r.hub, defaults: r.defaults, choice: MusicRegionChoice(defaults: r.defaults), fetcher: StubFetcher(), retryPause: 0)
        #expect(again.discoverLayout == r.model.discoverLayout, "kept across a restart")
    }

    @Test func independentMusicIsOfferedOnlyWhenItsSourceIsOn() {
        let off = rig(enable: [ITunesChartsDiscoveryProvider.id]); defer { off.cleanup() }
        #expect(!off.model.isAvailable("trendingNow") && !off.model.visibleShelves.contains("trendingNow"))
        let on = rig(enable: [ITunesChartsDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id]); defer { on.cleanup() }
        #expect(on.model.isAvailable("trendingNow") && on.model.visibleShelves.contains("trendingNow"))
    }

    // MARK: names of languages

    @Test func aLanguageIsNamedInItselfWhenTheSystemKnowsHowAndNeverTwice() {
        let telugu = MusicLanguage(rawValue: "telugu")!
        let native = ExploreTabs.nativeName(telugu)
        #expect(native != nil && native != "Telugu", "the name written in the language")
        let others = ExploreTabs.nativeAndEnglish(telugu)
        #expect(others != nil && !(others ?? "").contains(telugu.displayName + " · " + telugu.displayName))
    }

    @Test func theEraDirectoryReachesBackFromTodayAndNamesNoFixedYear() {
        let thisYear = Calendar.current.component(.year, from: Date())
        #expect(ExploreEraDirectory.spanYears > 0 && thisYear - ExploreEraDirectory.spanYears < thisYear)
    }

    // MARK: each tab keeps its own choices

    @Test func eachScreenKeepsItsOwnStateAndStartsBlank() {
        let r = rig(region: "us"); defer { r.cleanup() }
        #expect(r.model.selection.tab == .discover && r.model.selection.region.isEmpty && r.model.selection.languages.isEmpty, "Discover is worldwide")
        r.model.choose(tab: .charts)
        #expect(r.model.selection.region == "us" && r.model.chartMode == .country, "Charts starts on the country this Mac is set to")
        r.model.choose(chartMode: .language); r.model.choose(languages: ["hindi"])
        r.model.choose(tab: .browse)
        #expect(r.model.selection.region.isEmpty && r.model.selection.languages.isEmpty, "Browse has no country and no language")
        r.model.choose(tab: .worldwide)
        #expect(r.model.selection.region.isEmpty && r.model.selection.languages.isEmpty, "Worldwide has no language")
        r.model.choose(tab: .charts)
        #expect(r.model.selection.languages == ["hindi"] && r.model.selection.region.isEmpty && r.model.chartMode == .language, "Charts comes back as it was left")
        r.model.choose(tab: .discover)
        #expect(r.model.selection.languages.isEmpty && r.model.selection.region.isEmpty, "what Charts chose did not reach Discover")
    }

    @Test func chartModesNeverCombineACountryAndALanguage() {
        let r = rig(region: "us"); defer { r.cleanup() }
        r.model.choose(tab: .charts)
        r.model.choose(chartMode: .country); r.model.choose(languages: ["tamil"])
        #expect(r.model.selection.languages.isEmpty && r.model.selection.region == "us", "a country's chart has no language")
        r.model.choose(chartMode: .language); r.model.choose(languages: ["tamil"])
        #expect(r.model.selection.region.isEmpty && r.model.selection.languages == ["tamil"], "a language's chart has no country")
        r.model.choose(chartMode: .global)
        #expect(r.model.selection.region.isEmpty && r.model.selection.languages.isEmpty, "a global chart has neither")
        r.model.choose(chartMode: .country)
        #expect(r.model.selection.region == "us" && r.model.selection.languages.isEmpty, "back to the country: the Mac's own")
    }

    @Test func trendingIsItsOwnPageOverDiscoverAndBackReturnsThere() {
        let r = rig(enable: [ITunesChartsDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id]); defer { r.cleanup() }
        r.model.push(.collectionDirectory(.trending, "overview"))
        #expect(r.model.routes == [.collectionDirectory(.trending, "overview")] && r.model.selection.tab == .discover)
        r.model.pop(); #expect(r.model.routes.isEmpty)
    }

    // MARK: found by the independent review

    private func releaseRig(_ loader: @escaping ExploreReleaseLoader) -> Rig {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("uistate-\(UUID().uuidString)", isDirectory: true)
        let suite = "uistate.\(UUID().uuidString)"; let defaults = UserDefaults.test(suiteName: suite)!
        defaults.set("us", forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        hub.registry.setEnabled(true, id: ITunesChartsDiscoveryProvider.id)
        let model = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults), fetcher: StubFetcher(songs: 6), releaseLoader: loader, retryPause: 0)
        return Rig(model: model, hub: hub, defaults: defaults) { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    }

    @Test func anOutageOfTheReleaseSourcesIsNotSaidToBeNoReleases() async {
        let down = releaseRig { _, _ in throw MusicError.network("down") }; defer { down.cleanup() }
        down.model.loadReleases()
        await ExploreReviewFixesTests.waitFor { if case .failed = down.model.releases { true } else { false } }
        if case .failed = down.model.releases {} else { Issue.record("the sources could not be reached, which is not the same as having no releases") }
        let none = releaseRig { _, _ in throw MusicError.notFound }; defer { none.cleanup() }
        none.model.loadReleases()
        await ExploreReviewFixesTests.waitFor { if case .none = none.model.releases { true } else { false } }
        if case .none = none.model.releases {} else { Issue.record("a source that answered 'none' is none") }
    }

    @Test func aPlaceOpenedFromAChartIsKeptAmongTheRecentOnes() {
        let r = rig(region: "us"); defer { r.cleanup() }
        r.model.togglePin(region: "jp")
        let chart = r.model.featuredCharts().first { $0.region == "jp" }
        #expect(chart != nil)
        if let chart { r.model.open(chart) }
        #expect(r.model.recentRegions.first == "jp", "however the place was chosen, it is one of the recent")
    }

    @Test func leavingAPageByAnotherTabGivesBackWhatThePageChanged() {
        let r = rig(region: "us"); defer { r.cleanup() }
        r.model.choose(tab: .browse)
        let before = r.model.selection
        r.model.push(.language("tamil"))
        r.model.choose(tab: .charts)
        #expect(r.model.selection.languages == before.languages, "Tamil was the page's subject, not a choice made for Charts")
        r.model.choose(tab: .browse)
        #expect(r.model.selection.languages == before.languages)
    }

    @Test func leavingExploreDoesNotLeaveAChartDimmedAsLoading() {
        let r = rig(region: "us"); defer { r.cleanup() }
        r.model.choose(tab: .charts)
        #expect(r.model.chart.isLoading)
        r.model.suspend()
        #expect(!r.model.chart.isLoading && !r.model.preview.isLoading && !r.model.releases.isLoading)
    }

    // MARK: Recently explored

    @Test func recentGenresAndMoodsAreNewestFirstOnceEachAndKept() {
        let r = rig(); defer { r.cleanup() }
        r.model.push(.genre("g:pop")); r.model.pop()
        r.model.push(.genre("g:rock")); r.model.pop()
        r.model.push(.genre("g:pop")); r.model.pop()
        #expect(r.model.recentGenres == ["g:pop", "g:rock"])
        for n in 0..<20 { r.model.noteRecent(mood: "m\(n)") }
        #expect(r.model.recentMoods.count == 12 && r.model.recentMoods.first == "m19")
        let again = ExploreModel(hub: r.hub, defaults: r.defaults, choice: MusicRegionChoice(defaults: r.defaults), fetcher: StubFetcher(), retryPause: 0)
        #expect(again.recentGenres == ["g:pop", "g:rock"] && again.recentMoods == r.model.recentMoods, "kept across a restart")
    }

    // MARK: below-the-fold shelves ask only when they come into view

    @Test func discoverAsksForWhatIsAboveTheFoldAndTheRestOnlyWhenInView() {
        let r = rig(enable: [ITunesChartsDiscoveryProvider.id, ListenBrainzDiscoveryProvider.id]); defer { r.cleanup() }
        r.model.choose(tab: .discover); r.model.reload()
        #expect(r.model.preview.isLoading, "the chosen place's songs are asked at once")
        #expect(!r.model.albums.isLoading && r.model.albums.result == nil && !r.model.artists.isLoading, "albums and artists wait for their shelf")
        #expect(!r.model.community.isLoading && r.model.community.result == nil, "the community shelf waits too")
        r.model.ensureLoaded(.asides); r.model.ensureLoaded(.community)
        #expect(r.model.albums.isLoading && r.model.artists.isLoading && r.model.community.isLoading, "in view: asked")
        r.model.choose(region: "jp")
        #expect(r.model.albums.isLoading, "a shelf that has been in view follows the new choice")
    }

    @Test func trendingIsAskedWhenDiscoverIsReachedFromAnotherTab() {
        let r = rig(enable: [ITunesChartsDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id]); defer { r.cleanup() }
        r.model.choose(tab: .charts)
        #expect(r.model.independent.result == nil && !r.model.independent.isLoading)
        r.model.choose(tab: .discover)
        #expect(r.model.independent.isLoading, "Trending now beside the top songs is asked for, not left empty")
    }

    @Test func aCountryPageAsksAgainWhenTheSourcesChange() {
        let r = rig(region: "us"); defer { r.cleanup() }
        r.model.choose(tab: .worldwide)
        r.model.push(.country("ca"))
        r.model.suspend()   // what was loading is settled
        #expect(!r.model.preview.isLoading)
        r.model.reload()    // what the model does when the learned tables arrive
        #expect(r.model.preview.isLoading, "the country page is asked for again, not left with an answer made before the tables arrived")
    }

    @Test func aChosenSourceIsNotCarriedToAPlaceItDoesNotServe() {
        let r = rig(region: "us", enable: [DeezerDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id, ExploreCapabilityRegistry.spotifyRegistryID]); defer { r.cleanup() }
        r.model.choose(tab: .charts)
        let spotify = r.model.capabilities.capabilities.first { $0.providerID != AudiusTrendingDiscoveryProvider.id && $0.providerID.contains("spotify") }!.providerID
        r.model.choose(provider: spotify); r.model.choose(region: "jp")
        #expect(r.model.selection.provider == spotify, "a source that serves the new place stays")
        r.model.choose(provider: AudiusTrendingDiscoveryProvider.id)
        r.model.choose(region: "fr")
        #expect(r.model.selection.provider == nil && !r.model.plan.plans.isEmpty, "a worldwide-only source is not carried to a country it does not serve")
    }
}
