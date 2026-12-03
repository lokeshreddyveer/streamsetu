import Testing
import Foundation
@testable import REDDY

/// Language and genre charts (Section 2.4, simplified): one genre identity over the registry, sources' genres mapped by name, a safe recursive hierarchy, honest language availability, and no Apple genre list.
@Suite struct ExploreLanguageGenreChartsTests {
    private let deezer = [ExploreGenre(id: "deezer:132", name: "Pop", parent: nil), ExploreGenre(id: "deezer:116", name: "Rap/Hip Hop", parent: nil), ExploreGenre(id: "deezer:152", name: "Rock", parent: nil), ExploreGenre(id: "deezer:98", name: "Films/Games", parent: nil)]
    private var registry: ExploreCapabilityRegistry { .builtIn(spotifyCountries: [], learned: ExploreLearnedTables(deezerCharts: ["us": "1"], deezerGenres: deezer)) }

    private func genreRegistry(_ names: [String], pairs: [[String]]) -> ExploreGenreRegistry {
        ExploreGenreRegistry(genres: names.enumerated().map { .init(id: String($0.offset), name: $0.element) }, pairs: pairs, savedAt: Date())
    }

    // MARK: identity and mapping

    @Test func aGenreHasOneIdentityWhateverTheSourceCallsIt() {
        #expect(ExploreGenreID.key(of: "g:hiphop") == "hiphop" && ExploreGenreID.key(of: "deezer:1") == nil && ExploreGenreID.id(key: "rock") == "g:rock")
        #expect(ExploreProviderGenres.key(of: "Rap/Hip Hop") == ExploreProviderGenres.key(of: "Hip-Hop/Rap"), "two sources' words for one genre")
        let dz = registry.capability(DeezerDiscoveryProvider.id)!, au = registry.capability(AudiusTrendingDiscoveryProvider.id)!
        #expect(dz.appliesGenre("g:hiphop", type: .songs) && au.appliesGenre("g:hiphop", type: .songs))
        #expect(dz.providerGenre("g:hiphop") == "deezer:116" && au.providerGenre("g:hiphop") == "audius:Hip-Hop/Rap")
        #expect(dz.providerGenre("deezer:5") == "deezer:5", "a source's own id passes through")
    }

    @Test func aGenreChartIsCutOnlyByASourceThatHasTheGenre() {
        let songs = ExploreResolver.plan(for: ExploreSelection(tab: .charts, type: .songs, genre: "g:rock"), registry: registry)
        #expect(songs.plans.map(\.providerID) == [DeezerDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id])
        #expect(songs.plans.first?.genre == "deezer:152" && songs.plans.last?.genre == "audius:Rock")
        // a genre only Deezer names is Deezer's alone
        let films = ExploreResolver.plan(for: ExploreSelection(tab: .charts, type: .songs, genre: "g:filmsgames"), registry: registry)
        #expect(films.plans.map(\.providerID) == [DeezerDiscoveryProvider.id])
        #expect(ExploreResolver.plan(for: ExploreSelection(tab: .charts, type: .songs, genre: "g:nosuchgenre"), registry: registry).unavailable == .noSourceForGenre)
    }

    @Test func artistsPerGenreAreAudiusAloneAndThereIsNoPlainAudiusArtistChart() {
        let rock = ExploreResolver.plan(for: ExploreSelection(tab: .charts, type: .artists, genre: "g:rock"), registry: registry)
        #expect(rock.plans.map(\.providerID) == [AudiusTrendingDiscoveryProvider.id], "Deezer's artist chart is the same for every genre and is never offered as a genre's")
        let plain = ExploreResolver.plan(for: ExploreSelection(tab: .charts, type: .artists), registry: registry)
        #expect(!plain.plans.contains { $0.providerID == AudiusTrendingDiscoveryProvider.id })
        #expect(ExploreGlobalShelf.available(registry: registry, kinds: [.artists]).allSatisfy { $0.provider != AudiusTrendingDiscoveryProvider.id })
    }

    @Test func noSourceCutsACountrysChartToAGenreAndAppleHasNoGenres() {
        #expect(ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: "us", type: .songs, genre: "g:rock"), registry: registry).plans.isEmpty)
        #expect(ExploreLearnedTables().allGenres.isEmpty && registry.capability(ITunesChartsDiscoveryProvider.id)?.genreIDs.isEmpty == true)
    }

    // MARK: the hierarchy

    @Test func aGenreIsNavigableWhenItOrADescendantHasAChartAndAParentsChartIsNotASubgenres() {
        let reg = genreRegistry(["rock", "alternative rock", "indie rock", "punk"], pairs: [["1", "0"], ["2", "1"]])
        let g = ExploreGenreGraph(registry: reg, labels: [:], chartKeys: ["indierock"])
        #expect(g.isNavigable("rock") && g.isNavigable("alternativerock") && g.isNavigable("indierock") && !g.isNavigable("punk"), "intermediate genres with no chart are directories")
        #expect(g.hasOwnChart("indierock") && !g.hasOwnChart("rock"), "a parent's chart is never taken for a subgenre's")
        #expect(g.children(of: "rock") == ["alternativerock"] && g.parents == ["rock"] && g.descendantCount(of: "rock") == 2)
    }

    @Test func severalParentsAreKeptAndACycleNeverTraps() {
        let reg = genreRegistry(["a", "b", "c"], pairs: [["2", "0"], ["2", "1"], ["0", "2"]])
        let g = ExploreGenreGraph(registry: reg, labels: [:], chartKeys: ["c"])
        #expect(Set(g.parents(of: "c")) == ["a", "b"], "two verified parents")
        #expect(g.descendantCount(of: "a") >= 0 && g.all.contains("c"), "walking a cycle ends")
        #expect(ExploreGenreGraph.closesACycle("a", trail: ["a", "b"]) && !ExploreGenreGraph.closesACycle("c", trail: ["a", "b"]))
    }

    @Test func equivalentGenresAreOneAndRelatedMeansSharingAParent() {
        let reg = genreRegistry(["rock", "Hip Hop", "hip-hop", "indie rock", "punk rock"], pairs: [["3", "0"], ["4", "0"]])
        let g = ExploreGenreGraph(registry: reg, labels: ["hiphop": "Rap/Hip Hop"], chartKeys: ["hiphop", "indierock", "punkrock"])
        #expect(g.all.filter { $0 == "hiphop" }.count == 1, "one key is one genre")
        #expect(g.related(to: "indierock") == ["punkrock"] && !g.related(to: "indierock").contains("indierock"))
    }

    @Test func theDirectoryFiltersByTextLevelAndKindOfChart() {
        let g = ExploreGenreGraph(registry: genreRegistry(["pop", "rock", "indie rock"], pairs: [["2", "1"]]), labels: ["pop": "Pop"], chartKeys: ["pop", "rock", "indierock"])
        #expect(ExploreGenreCharts.directory(graph: g, level: .parents, registry: registry).sorted() == ["pop", "rock"])
        #expect(ExploreGenreCharts.directory(graph: g, level: .subgenres, registry: registry) == ["indierock"])
        #expect(ExploreGenreCharts.directory(graph: g, query: "indie", registry: registry) == ["indierock"])
        #expect(ExploreGenreCharts.directory(graph: g, type: .artists, registry: registry).sorted() == ["pop", "rock"].filter { !ExploreResolver.plan(for: ExploreSelection(tab: .charts, type: .artists, genre: "g:" + $0), registry: registry).plans.isEmpty })
    }

    @Test func aGenresShelvesAreItsOwnChartsWithTheSameIdentityTheDetailOpens() {
        let shelves = ExploreGlobalShelf.shelves(for: .songs, registry: registry, genre: "g:rock", contextName: "Rock")
        let top = shelves.first { $0.kind == .top }
        #expect(top?.selection() == ExploreSelection(tab: .charts, type: .songs, genre: "g:rock") && top?.title == ExploreTitles.chartName(type: .songs, place: "Rock"))
        #expect(shelves.contains { $0.kind == .trending && $0.selection().provider == AudiusTrendingDiscoveryProvider.id }, "Audius's own trending, cut to the genre")
        #expect(!shelves.contains { $0.kind == .mostListened }, "ListenBrainz has no genre cut")
    }

    // MARK: languages

    @Test func aLanguagesChartsComeFromWhatSourcesCanAnswerAndSaySoWhenChecked() {
        let types = ExploreLanguageCharts.types("telugu", registry: registry)
        #expect(types.contains(.songs) && !types.contains(.playlists) && !types.contains(.artists), "only songs can be checked for a language; artists and playlists need a list of their own")
        #expect(ExploreLanguageCharts.basis("telugu", type: .songs, registry: registry) != nil)
        let list = ExploreLanguageCharts.directory(registry: registry).map(\.rawValue)
        #expect(list == ExploreScope.languages.map(\.rawValue).filter { !ExploreLanguageCharts.types($0, registry: registry).isEmpty }, "the approved registry's order, only those with a chart")
        let az = ExploreLanguageCharts.directory(order: .alphabetical, registry: registry).map(\.displayName)
        #expect(az == az.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        #expect(ExploreLanguageCharts.directory(query: "zzzz", registry: registry).isEmpty)
    }

    @Test func aLanguageShelfHasNoCountryAndNoGenre() {
        let shelves = ExploreGlobalShelf.shelves(for: .songs, registry: registry, languages: ["telugu"], contextName: "Telugu")
        #expect(!shelves.isEmpty && shelves.allSatisfy { $0.region.isEmpty && $0.genre == nil && $0.languages == ["telugu"] && !($0.selection().isWorldwide == false) })
        #expect(!shelves.contains { $0.kind == .mostListened || $0.kind == .trending })
    }
}
