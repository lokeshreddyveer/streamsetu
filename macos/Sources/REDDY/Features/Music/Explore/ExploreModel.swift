import SwiftUI
import Observation

/// Where the choices that are not the country are kept (the country is the app-wide `MusicRegionChoice`, shared with Listen Now). A damaged value gives the defaults.
struct ExploreStateStore: @unchecked Sendable {
    static let key = "music.explore.state"
    var defaults: UserDefaults = .app

    func load() -> ExploreSelection {
        guard let data = defaults.data(forKey: Self.key), let s = try? JSONDecoder().decode(ExploreSelection.self, from: data) else { return ExploreSelection() }
        return s.normalized()
    }

    func save(_ selection: ExploreSelection) {
        var s = selection.normalized()
        s.region = MusicDiscoveryRegion.worldwide      // the country lives in `MusicRegionChoice`
        if let data = try? JSONEncoder().encode(s) { defaults.set(data, forKey: Self.key) }
    }
}

enum ExploreChartState {
    case idle
    /// Loading; the answer of the choice before this one is kept (dimmed) until the new one arrives, so the page does not jump.
    case loading(previous: ExploreResolver.Result<MusicBrowseItem>?)
    case loaded(ExploreResolver.Result<MusicBrowseItem>)

    var result: ExploreResolver.Result<MusicBrowseItem>? {
        switch self { case .idle: nil; case .loading(let p): p; case .loaded(let r): r }
    }
    var isLoading: Bool { if case .loading = self { true } else { false } }
    /// What stays when a load was cancelled: the answer that was kept, no longer marked as loading.
    var settled: ExploreChartState { if case .loading(let p) = self { p.map { .loaded($0) } ?? .idle } else { self } }
}

enum ExploreReleaseState {
    case idle
    case loading(previous: ExploreReleaseList?)
    case loaded(ExploreReleaseList)
    /// No source has releases for the choice (said on the page).
    case none
    /// The sources could not be reached; this is not the same as having none.
    case failed

    var list: ExploreReleaseList? { switch self { case .loaded(let l): l; case .loading(let p): p; default: nil } }
    var isLoading: Bool { if case .loading = self { true } else { false } }
    var settled: ExploreReleaseState { if case .loading(let p) = self { p.map { .loaded($0) } ?? .idle } else { self } }
}

/// How far the language check of a chart has got: songs handled of songs to check.
struct ExploreVerification: Equatable, Sendable { var done: Int; var total: Int }

enum ExploreLanguageSupport: Sendable, Equatable {
    /// A source that is on has a list of its own for the language.
    case ownList
    /// No list of its own: the songs of a chart are checked one by one against MusicBrainz.
    case checkedFromCharts
}

/// One chart a person can open: a place and the source that gives its songs.
struct ExploreFeaturedChart: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var source: String
    var region: String
    var provider: String
}

/// A page inside Explore, above the tab it was opened from. Back returns to that tab as it was left.
/// What kind of chart the Charts screen is showing. Each has its own context and none inherits another's: a global chart has no country or language, a country's chart has no language, a language's chart
/// has no country, a genre's chart has neither.
enum ExploreBrowseSection: String, CaseIterable, Sendable { case all, languages, genres, moods, eras, soundtracks, classical, instrumental, cultures }

enum ExploreChartMode: String, CaseIterable, Sendable { case global, country, language, genre }

enum ExploreRoute: Hashable {
    case languages, language(String), genres, genre(String), moods, eras, country(String)
    case newReleases
    /// One language's charts (Charts > Languages, and the language pages): the kinds of chart a source can answer for it, in one page.
    case languageCharts(String)
    /// One genre, mood, activity or decade (`ExploreCategoryKind.rawValue`, `ExploreCategory.key`): the same page from Discover and from Browse.
    case category(String, String)
    /// A genre, decade or year inside one language: (language raw value, `ExploreCategoryKind.rawValue`, key). Language context only; no country is involved.
    case languageCategory(String, String, String)
    /// A specialty hub (soundtracks, classical, traditional, instruments, cultures …) by id, optionally inside one language ("" for none).
    case specialty(String, String)
    /// One chart in full: the shared Chart Detail, whichever screen opens it. The choice names the chart (place or language, kind, period, genre, source).
    case chart(ExploreSelection)
    /// A composer (MusicBrainz id, name), a musical work or movement (id, title) and an instrument (id, name).
    case composer(String, String)
    case work(String, String)
    case instrument(String, String)
    /// The directory of every category of one kind.
    case categoryDirectory(String)
    /// The directory of one shelf's collections (featured collections, featured playlists, more collections), opened on one facet (`ExploreCollectionFacet.key`; "overview" for the whole directory).
    case collectionDirectory(ExploreCollectionShelf, String)
    /// One collection's page, by its stable id.
    case collection(String)
}

typealias ExploreReleaseLoader = @Sendable ([MusicLanguage], String) async throws -> ExploreReleaseList

final class ExploreLearnedBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: ExploreLearnedTables
    init(_ t: ExploreLearnedTables) { stored = t }
    var value: ExploreLearnedTables { get { lock.withLock { stored } } set { lock.withLock { stored = newValue } } }
}

private final class ExploreProviderBox: @unchecked Sendable {
    let youTube: YouTubeMusicFullProvider?
    init(_ y: YouTubeMusicFullProvider?) { youTube = y }
}

@MainActor @Observable final class ExploreModel {
    private(set) var selection: ExploreSelection
    private(set) var pins: ExplorePins
    private(set) var preferences: ExplorePreferences
    private(set) var chart: ExploreChartState = .idle
    private(set) var preview: ExploreChartState = .idle
    /// What ListenBrainz's listeners play most this week: one worldwide list, whatever country or language is chosen (said on the page).
    private(set) var community: ExploreChartState = .idle
    /// Audius's trending songs: independent music, by Audius's own measure.
    private(set) var independent: ExploreChartState = .idle
    private(set) var releases: ExploreReleaseState = .idle
    /// The period of the community and independent lists (only the periods their sources give are offered).
    private(set) var communityWindow: ExploreTimeWindow = .week
    private(set) var independentWindow: ExploreTimeWindow = .week
    private(set) var learned: ExploreLearnedTables
    /// The albums and the artists charts of the chosen place, for Discover (always without a language or a genre: neither can be checked on them).
    private(set) var albums: ExploreChartState = .idle
    private(set) var artists: ExploreChartState = .idle
    /// The moods and genres of the browsing source, for Discover and Browse.
    private(set) var categories: [MusicCategory]?
    /// How far the language check of the chart on the Charts tab has got; nil when nothing is being checked.
    private(set) var verification: ExploreVerification?
    /// The countries last chosen here, newest first (for the region picker).
    private(set) var recentRegions: [String]

    @ObservationIgnored let hub: MusicHub
    @ObservationIgnored private let stateStore: ExploreStateStore
    @ObservationIgnored private let pinStore: ExplorePinStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let choice: MusicRegionChoice
    @ObservationIgnored private let orchestrator: ExploreOrchestrator
    /// The one orchestrator (and so the one chart cache and request sharing) that the Charts tab and every Chart Detail page ask through.
    var chartOrchestrator: ExploreOrchestrator { orchestrator }
    @ObservationIgnored private let verifier: ExploreLanguageVerifier?
    @ObservationIgnored private let learnedStore: ExploreLearnedStore
    @ObservationIgnored private let learnedBox: ExploreLearnedBox
    @ObservationIgnored private let providers: ExploreProviderBox
    @ObservationIgnored private let releaseLoader: ExploreReleaseLoader
    @ObservationIgnored private let collectionLoader: any ExploreCollectionLoading
    @ObservationIgnored let catalogueLoader: ExploreCatalogueLoader
    /// One catalogue memory for the app: disk-backed, shared by every model.
    static let sharedCatalogueCache = ExploreCatalogueCache()
    /// One chart memory for the app: persisted chart answers and their earlier readings, shared by every model.
    static let sharedChartCache = ExploreChartCache(file: ExploreChartCache.defaultFile)
    /// Counts the charts that were refreshed in the background, so a page showing a stored answer reloads when the new one arrives.
    private(set) var chartRefreshes = 0
    @ObservationIgnored private let genreRegistryLoader: ExploreGenreRegistryLoader
    /// The genres MusicBrainz names with Wikidata's verified relationships; nil until read (the app keeps a week's copy on disk).
    private(set) var genreRegistry: ExploreGenreRegistry?
    @ObservationIgnored private var registryLoading = false
    /// The first decade the catalogue has content for (asked of it, kept 30 days); nil until known.
    private(set) var eraStart: Int?
    #if DEBUG
    /// Set by the Debug test driver to open a catalogue tab (albums, songs, artists, new); the catalogue section reads and clears it.
    var debugCatalogueTab: String?
    /// Set by the Debug test driver: a catalogue filter to apply ("type:live", "era:1990", "instrumental", "window:7").
    var debugCatalogueFilter: String?
    #endif
    @ObservationIgnored private var eraLoading = false
    @ObservationIgnored private let eraProbe: @Sendable () async -> Int?

    func loadEraRange() {
        guard eraStart == nil, !eraLoading else { return }
        if let d = defaults.dictionary(forKey: "explore.eraStart"), let v = d["v"] as? Int, let t = d["t"] as? Date, Date().timeIntervalSince(t) < 30 * 86_400 { eraStart = v; return }
        eraLoading = true
        let store = defaults
        Task { [weak self] in
            let v = await self?.eraProbe()
            await MainActor.run { if let v { self?.eraStart = v; store.set(["v": v, "t": Date()], forKey: "explore.eraStart") }; self?.eraLoading = false }
        }
    }

    func loadGenreRegistry() {
        guard genreRegistry == nil || !registryLoading, !registryLoading else { return }
        let file = ExploreGenreRegistry.cacheFile(), loader = genreRegistryLoader
        let cached = ExploreGenreRegistry.cached(file)
        if let cached { genreRegistry = cached.registry; if cached.fresh { return } }
        registryLoading = true
        Task { [weak self] in
            let r = try? await UIActivity.asBackground { try? await loader() }   // optional enrichment: the page does not wait for it
            if let r { ExploreGenreRegistry.save(r, to: file) }
            await MainActor.run { if let r { self?.genreRegistry = r }; self?.registryLoading = false }
        }
    }
    @ObservationIgnored private var chartTask: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var communityTask: Task<Void, Never>?
    @ObservationIgnored private var independentTask: Task<Void, Never>?
    @ObservationIgnored private var releasesTask: Task<Void, Never>?
    @ObservationIgnored private var verifyTask: Task<Void, Never>?
    @ObservationIgnored private var albumsTask: Task<Void, Never>?
    @ObservationIgnored private var artistsTask: Task<Void, Never>?
    @ObservationIgnored private var categoriesTask: Task<Void, Never>?
    @ObservationIgnored private var asideKey = ""
    @ObservationIgnored private var communityGeneration = 0
    @ObservationIgnored private var independentGeneration = 0
    @ObservationIgnored private var albumsGeneration = 0
    @ObservationIgnored private var artistsGeneration = 0
    @ObservationIgnored private var categoriesSource: String?
    @ObservationIgnored private var learnTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var previewGeneration = 0
    @ObservationIgnored private var releaseGeneration = 0
    /// What each part of the page was last loaded for: opening a tab loads again when the choice has changed since.
    @ObservationIgnored private var chartKey = ""
    @ObservationIgnored private var previewKey = ""
    @ObservationIgnored private var releasesKey = ""

    /// How long a new choice waits for the next one before anything is asked (a person clicking through countries asks for the last one only).
    /// How long the page waits for a person's next choice before asking. A test run keeps the same coalescing with a short wait.
    static let debounce: UInt64 = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil ? 10_000_000 : 150_000_000
    /// How many songs are checked between two refreshes of the page.
    static let verifyBatch = 8

    /// A model with no `fetcher` is the app's: persisted observations and evidence, tables learned from the services, real sources. A model given a `fetcher` (a test) keeps everything in memory and learns nothing.
    init(hub: MusicHub, defaults: UserDefaults = .app, choice: MusicRegionChoice = .shared, fetcher: (any ExploreFetching)? = nil, verifier: ExploreLanguageVerifier? = nil,
         releaseLoader: ExploreReleaseLoader? = nil, collectionLoader: (any ExploreCollectionLoading)? = nil, catalogueLoader: ExploreCatalogueLoader? = nil, genreRegistryLoader: ExploreGenreRegistryLoader? = nil, retryPause: TimeInterval = 0.6, learned seededTables: ExploreLearnedTables? = nil) {
        let live = fetcher == nil
        self.hub = hub; self.defaults = defaults; self.choice = choice
        stateStore = ExploreStateStore(defaults: defaults); pinStore = ExplorePinStore(defaults: defaults)
        var s = ExploreStateStore(defaults: defaults).load()
        // First time: the country the device is set to, when there is one (the person can change it and it is remembered).
        if defaults.object(forKey: MusicDiscoveryRegion.defaultsKey) == nil { choice.set(MusicDiscoveryRegion.systemDefault()) }
        s.region = choice.region
        if let raw = defaults.string(forKey: Self.chartModeKey), let m = ExploreChartMode(rawValue: raw) { chartMode = m }
        // the app opens on Discover, which is worldwide: the country is Charts' own, kept for when Charts is opened
        if s.tab != .charts { var charts = s; charts.tab = .charts; charts.languages = []; tabFilters[.charts] = charts; s.region = ""; s.languages = []; s.genre = nil; s.provider = nil }
        selection = s.normalized()
        pins = ExplorePinStore(defaults: defaults).load()
        preferences = ExplorePreferences(defaults: defaults)
        recentRegions = (defaults.stringArray(forKey: Self.recentKey) ?? []).filter { !$0.isEmpty }
        recentGenres = defaults.stringArray(forKey: Self.recentGenresKey) ?? []
        recentMoods = defaults.stringArray(forKey: Self.recentMoodsKey) ?? []
        discoverLayout = ExploreDiscoverLayout.load(defaults)

        learnedStore = live ? ExploreLearnedStore() : ExploreLearnedStore(file: nil)
        let tables = seededTables ?? learnedStore.load()
        learned = tables; learnedBox = ExploreLearnedBox(tables)
        providers = ExploreProviderBox(hub.registry.provider(id: YTM.providerID) as? YouTubeMusicFullProvider)

        let box = learnedBox, yt = providers
        let verifierToUse: ExploreLanguageVerifier? = verifier ?? (live ? Self.makeVerifier() : nil)
        self.verifier = verifierToUse
        let source = fetcher ?? ExploreLiveFetcher(learned: { box.value }, youTube: { yt.youTube })
        orchestrator = ExploreOrchestrator(fetcher: source, cache: live ? Self.sharedChartCache : ExploreChartCache(), capabilities: Self.registry(tables), observations: live ? ExploreObservations() : ExploreObservations(file: nil), verifier: verifierToUse,
                                           genreName: { id in ExploreGenreNames.name(id, learned: box.value) }, retryPause: retryPause)
        self.releaseLoader = releaseLoader ?? Self.liveReleaseLoader
        self.collectionLoader = collectionLoader ?? (live ? ExploreLiveCollectionLoader(registry: Self.registry(tables), fetcher: source, releaseSearch: self.releaseLoader, governor: .shared) : ExploreNoCollectionLoader())
        self.catalogueLoader = catalogueLoader ?? (live ? Self.sharedCatalogueCache.loader(over: ExploreCatalogue.live(transport: MusicGovernedTransport(governor: .shared, background: false, priority: .foreground))) : { @Sendable _, _ in throw MusicError.notFound })
        self.eraProbe = live ? Self.liveEraProbe : Self.noEraProbe
        if let genreRegistryLoader { self.genreRegistryLoader = genreRegistryLoader }
        else if live { self.genreRegistryLoader = Self.liveGenreRegistryLoader }
        else { self.genreRegistryLoader = Self.noGenreRegistry }
        if live {
            learn(force: false)
            Task { [weak self] in
                await self?.orchestrator.configure(staleWhileRevalidate: true, onRefreshed: { [weak self] in Task { @MainActor in self?.chartWasRefreshed() } })
            }
        }
    }

    private static let liveGenreRegistryLoader: ExploreGenreRegistryLoader = { @Sendable in
        let transport = MusicGovernedTransport(governor: .shared, background: true, priority: .background)
        return try await ExploreGenreRegistry.fetch(transport: transport)
    }
    private static let liveEraProbe: @Sendable () async -> Int? = { @Sendable in await ExploreCatalogue.earliestDecade(transport: MusicGovernedTransport(governor: .shared, background: true, priority: .background)) }
    private static let noEraProbe: @Sendable () async -> Int? = { @Sendable in nil }
    private static let noGenreRegistry: ExploreGenreRegistryLoader = { @Sendable in throw MusicError.notFound }

    private static func registry(_ learned: ExploreLearnedTables) -> ExploreCapabilityRegistry { .builtIn(learned: learned) }

    /// The verifier of the app: one request per recording to MusicBrainz through the shared governor, only while the app may enrich (consent given, not locked or a kids profile, online).
    private static func makeVerifier() -> ExploreLanguageVerifier {
        let governor = MusicRequestGovernor.shared
        let transport = MusicGovernedTransport(governor: governor, background: true, priority: .background)
        let identity = ExploreDeezerIdentity(transport: MusicGovernedTransport(governor: governor, background: true, priority: .background))
        return ExploreLanguageVerifier(transport: transport, identity: identity,
                                       allowed: { MusicEnrichmentFlags.shared.consentGiven && !MusicEnrichmentFlags.shared.kidsOrLocked && !MusicEnrichmentFlags.shared.offline })
    }

    private static let liveReleaseLoader: ExploreReleaseLoader = { languages, region in
        let governor = MusicRequestGovernor.shared
        if languages.isEmpty && region.isEmpty {
            return ExploreReleaseList(scope: .worldwide, providerID: ListenBrainzDiscoveryProvider.id, albums: try await ExploreReleases.worldwide(http: MusicHTTP()), asOf: Date())
        }
        let transport = MusicGovernedTransport(governor: governor, background: false, priority: .foreground)
        let albums = try await ExploreReleases.search(languages: languages, region: region, transport: transport)
        return ExploreReleaseList(scope: .search(region: region, languages: languages.map(\.rawValue)), providerID: ListenBrainzDiscoveryProvider.id, albums: albums, asOf: Date())
    }

    // MARK: what the sources that are on can do

    /// The id a source has in the app's registry (the capability table's ids are Explore's own for two of them).
    private func registryID(_ providerID: String) -> String {
        switch providerID {
        case ExploreCapabilityRegistry.spotifyEmbedID: ExploreCapabilityRegistry.spotifyRegistryID
        case ExploreCapabilityRegistry.youTubeChartsID: YTM.providerID
        default: providerID
        }
    }

    /// Only the sources the person has switched on are asked, with the tables learned so far.
    var capabilities: ExploreCapabilityRegistry {
        // Built once for the same learned tables and the same switched-on sources (the page asks for it hundreds of times per draw).
        let enabled = hub.registry.enabled
        if let m = capabilitiesMemo, m.learned == learned, m.enabled == enabled { return m.registry }
        let all = Self.registry(learned)
        let built = ExploreCapabilityRegistry(capabilities: all.capabilities.filter { hub.registry.isEnabled(registryID($0.providerID)) })
        capabilitiesMemo = (learned, enabled, built)
        return built
    }
    @ObservationIgnored private var capabilitiesMemo: (learned: ExploreLearnedTables, enabled: Set<String>, registry: ExploreCapabilityRegistry)?

    var plan: ExplorePlan { ExploreResolver.plan(for: selection, registry: capabilities) }

    /// What the page offers for the place and chart type chosen: a control that no source supports is not drawn.
    var availableTypes: [ExploreChartType] {
        [ExploreChartType.songs, .albums, .artists].filter { type in
            var s = selection; s.type = type; s.languages = []; s.genre = nil
            return !ExploreResolver.plan(for: s, registry: capabilities).plans.isEmpty
        }
    }

    /// The periods some source that serves the place and type can give; empty when every source gives one list only.
    var availableWindows: [ExploreTimeWindow] {
        let caps = capabilities.capabilities.filter { $0.serves(region: selection.region) && $0.types(forRegion: selection.region).contains(selection.type) }
        let all = Set(caps.flatMap(\.windows))
        return ExploreTimeWindow.allCases.filter { all.contains($0) }
    }

    /// The genres a chart of the place and kind can be cut to, top level first (a genre is offered only where a source will really apply it).
    var genres: [ExploreGenre] { genres(for: selection) }
    var topGenres: [ExploreGenre] { genres.filter { $0.parent == nil } }
    func subgenres(of id: String) -> [ExploreGenre] { genres.filter { $0.parent == id } }
    func genreName(_ id: String?) -> String? {
        guard let id else { return nil }
        if let key = ExploreGenreID.key(of: id) { return genreGraph.name(key) }
        return learned.allGenres.first { $0.id == id }?.name
    }

    /// The genres of every source that serves the place and can cut a chart of this kind to a genre: a genre is offered only where a source will really apply it. A country has none (no source cuts a country's chart to a genre).
    func genres(for s: ExploreSelection) -> [ExploreGenre] {
        let caps = capabilities.capabilities
        let graph = genreGraph
        return graph.chartKeys.compactMap { key -> ExploreGenre? in
            let id = ExploreGenreID.id(key: key)
            guard caps.contains(where: { $0.serves(region: s.region) && $0.appliesGenre(id, type: s.type, region: s.region) && $0.gives(s.type, region: s.region, genre: id) }) else { return nil }
            return ExploreGenre(id: id, name: graph.name(key), parent: graph.parents(of: key).first { graph.isNavigable($0) }.map(ExploreGenreID.id(key:)))
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The genre hierarchy Charts navigates: the registry's verified relationships, over the genres some source can cut a chart to. Rebuilt only when the registry or the sources' genres change.
    var genreGraph: ExploreGenreGraph {
        let caps = capabilities.capabilities.filter(\.supportsGenre)
        let key = "\(genreRegistry?.savedAt.timeIntervalSince1970 ?? 0)|\(genreRegistry?.genres.count ?? 0)|" + caps.map { $0.providerID + String($0.genreIDs.count) }.joined(separator: ",")
        if let c = graphCache, c.key == key { return c.graph }
        var labels: [String: String] = [:], keys = Set<String>()
        for c in caps { for (k, n) in c.genreLabels where c.genreIDs[k] != nil { labels[k] = labels[k] ?? n }; keys.formUnion(c.genreIDs.keys) }
        let graph = ExploreGenreGraph(registry: genreRegistry, labels: labels, chartKeys: keys)
        graphCache = (key, graph)
        return graph
    }
    @ObservationIgnored private var graphCache: (key: String, graph: ExploreGenreGraph)?

    private func chartGenre(_ key: String, graph: ExploreGenreGraph) -> ExploreGenre {
        ExploreGenre(id: ExploreGenreID.id(key: key), name: graph.name(key), parent: graph.parents(of: key).first { graph.isNavigable($0) }.map(ExploreGenreID.id(key:)))
    }
    /// Every genre a person can open a chart page for (a chart of its own, or a subgenre with one), whatever the place (for Browse).
    var chartGenres: [ExploreGenre] { let g = genreGraph; return g.all.map { chartGenre($0, graph: g) } }
    var topChartGenres: [ExploreGenre] { let g = genreGraph; return g.parents.map { chartGenre($0, graph: g) } }
    func chartSubgenres(of id: String) -> [ExploreGenre] {
        guard let key = ExploreGenreID.key(of: id) else { return [] }
        let g = genreGraph
        return g.children(of: key).map { chartGenre($0, graph: g) }
    }

    func languageSupport(_ raw: String) -> ExploreLanguageSupport { capabilities.collections(for: raw).isEmpty ? .checkedFromCharts : .ownList }

    /// The languages that have a list of their own somewhere that is on.
    var languagesWithOwnList: [MusicLanguage] {
        Set(capabilities.capabilities.flatMap(\.languageCollections)).sorted().compactMap { MusicLanguage(rawValue: $0) }
    }

    // MARK: choices

    /// What each tab had chosen when it was left (the language, genre, source, kind and period; the place is the app's one choice and is shared). A tab comes back as it was left.
    @ObservationIgnored private var tabFilters: [ExploreTab: ExploreSelection] = [:]
    static let chartModeKey = "music.explore.chartMode"
    /// Which kind of chart Charts shows (kept on this Mac). Changing it clears what the new kind does not use.
    private(set) var chartMode: ExploreChartMode = .country
    /// Which page of Global charts is open (Overview, Songs, Albums, Artists, Playlists); kept while the app runs.
    var globalSection: ExploreGlobalSection = .overview
    /// Which section of Browse is open (kept while the app runs).
    var browseSection: ExploreBrowseSection = .all
    /// Which part of Worldwide is open (Global or Countries).
    var worldwideSection: ExploreWorldwideSection = .global
    /// Which page of Charts > Countries is open, and which page each country was left on (kept while the app runs, so Back returns to it).
    var countriesSection: ExploreCountriesSection = .overview
    private var countrySections: [String: ExploreCountrySection] = [:]
    func countrySection(_ region: String) -> ExploreCountrySection { countrySections[region] ?? .overview }
    /// The kind of chart (songs, albums ...) each language or genre page was left on, so Back returns to it.
    private var pageKinds: [String: ExploreChartType] = [:]
    func pageKind(_ memory: String) -> ExploreChartType? { pageKinds[memory] }
    func setPageKind(_ t: ExploreChartType, for memory: String) { pageKinds[memory] = t }

    /// Opens a genre's chart page. The same page from Charts, Browse and Discover. A genre already open above (its own subgenre pointing back to it) is returned to, never opened again: no walk goes in a circle.
    func openGenre(_ key: String) {
        let id = ExploreGenreID.id(key: key)
        if let i = routes.firstIndex(of: .genre(id)) { while routes.count > i + 1 { pop() }; return }
        push(.genre(id))
    }

    func setCountrySection(_ s: ExploreCountrySection, region: String) { countrySections[region] = s }

    func choose(chartMode mode: ExploreChartMode) {
        chartMode = mode; defaults.set(mode.rawValue, forKey: Self.chartModeKey)
        apply { s in
            switch mode {
            case .global: s.region = ""; s.languages = []
            case .country: s.languages = []; if s.region.isEmpty { s.region = self.choice.region }
            case .language: s.region = ""
            case .genre: s.region = ""; s.languages = []
            }
            s.provider = nil
        }
        if mode == .country { choice.set(selection.region) }
        reload()
    }

    /// The choices a kind of chart keeps and the ones it drops, applied whenever the Charts selection changes.
    private func enforceChartMode(_ s: inout ExploreSelection) {
        guard s.tab == .charts, routes.isEmpty else { return }
        switch chartMode {
        case .global, .genre: s.region = ""; s.languages = []
        case .country: s.languages = []
        case .language: s.region = ""
        }
    }

    func choose(tab: ExploreTab) {
        // pages above the tab (a language, a genre, a country) change the choice only while they are open: leaving them by another tab gives it back
        if let first = routeSelections.first {
            var back = first; back.tab = selection.tab
            if back != selection { apply { $0 = back } }
        }
        if tab != selection.tab {
            tabFilters[selection.tab] = selection
            // what the tab being left was still loading is stopped: it would otherwise keep the sources' paced capacity busy while the new tab waits behind it (the new tab's own load starts right after)
            suspend()
        }
        routes = []; routeSelections = []
        let saved = tabFilters[tab]
        // Each screen has its own state. A screen not visited before starts blank (Charts: the country this Mac is set to); the place is not carried over from another screen.
        apply { s in
            if let saved { s.region = saved.region; s.languages = saved.languages; s.genre = saved.genre; s.provider = saved.provider; s.type = saved.type; s.window = saved.window }
            else if tab == .charts { s.region = self.choice.region; s.languages = []; s.genre = nil; s.provider = nil }
            else { s.region = ""; s.languages = []; s.genre = nil; s.provider = nil }
            s.tab = tab
        }
        reloadForTab()
    }
    static let recentKey = "music.explore.recentRegions"
    static let recentGenresKey = "music.explore.recentGenres"
    static let recentMoodsKey = "music.explore.recentMoods"
    /// The genres and moods the person opened most recently (newest first, once each, twelve at most): what "Recently explored" lists.
    private(set) var recentGenres: [String] = []
    private(set) var recentMoods: [String] = []
    /// Set by the More menu so the page it opens starts on its Preferred list (read once, then cleared).
    var worldwideStartsPreferred = false
    var languagesStartPreferred = false

    func noteRecent(genre id: String) { recentGenres = Array(([id] + recentGenres.filter { $0 != id }).prefix(12)); defaults.set(recentGenres, forKey: Self.recentGenresKey) }
    func noteRecent(mood id: String) { recentMoods = Array(([id] + recentMoods.filter { $0 != id }).prefix(12)); defaults.set(recentMoods, forKey: Self.recentMoodsKey) }

    func choose(region code: String) {
        choice.set(code); apply { $0.region = choice.region }; dropGenreIfNothingCutsToIt()
        dropProviderIfItDoesNotServeThePlace()
        noteRecent(choice.region)
        reload()
    }

    /// A source chosen for one place is not carried to a place it does not serve (it would leave the new place with no list): the choice goes back to automatic.
    private func dropProviderIfItDoesNotServeThePlace() {
        guard let chosen = selection.provider else { return }
        if capabilities.capability(chosen)?.serves(region: selection.region) != true { apply { $0.provider = nil } }
    }

    /// A place the person chose, kept (newest first, once each, six at most) however it was chosen.
    private func noteRecent(_ code: String) {
        guard !code.isEmpty else { return }
        recentRegions = Array(([code] + recentRegions.filter { $0 != code }).prefix(6)); defaults.set(recentRegions, forKey: Self.recentKey)
    }

    /// The sources that are known to have a chart for the place: those that published a list of the places they serve (Deezer's national charts, Spotify's lists, YouTube Music's countries). A source that is only
    /// asked (Apple: any storefront) is not named here: whether it has a chart is known only when it has been asked.
    func knownChartSources(region code: String) -> [String] {
        capabilities.sources(for: .songs, region: code).filter { if case .anyCountry = $0.regions { false } else { true } }.map(\.name)
    }

    /// True when some source that is on has a chart for the place (the region picker says so for the rest).
    func hasChartSource(region code: String) -> Bool { !capabilities.sources(for: .songs, region: code).isEmpty }

    /// A person's Refresh: what the page shows is asked again (the old copies stay if a source is down), nothing else is.
    func refresh() {
        let plans = [plan, ExploreResolver.plan(for: { var s = selection; s.type = .songs; s.genre = nil; return s }(), registry: capabilities)]
        Task { [weak self] in
            guard let self else { return }
            for p in plans { await self.orchestrator.refresh(p) }
            self.reload(); if self.selection.tab == .discover { self.loadCommunity(); self.loadIndependent() }
            // the collections too: the directory, and the collection page open now
            if self.selection.tab == .discover || !self.routes.isEmpty {
                self.loadCollections(force: true)
                if case .collection(let raw)? = self.routes.last { self.loadContent(of: ExploreCollectionID(raw: raw), force: true) }
            }
        }
    }

    func clearPins() { pins = ExplorePins(); pinStore.save(pins) }
    func choose(languages: [String]) { apply { $0.languages = languages }; reload() }
    func toggle(language raw: String) {
        var list = selection.languages
        if let i = list.firstIndex(of: raw) { list.remove(at: i) } else { list.append(raw) }
        choose(languages: list)
    }
    func choose(window: ExploreTimeWindow) { apply { $0.window = window }; reload() }
    func choose(type: ExploreChartType) { apply { $0.type = type }; dropGenreIfNothingCutsToIt(); reload() }
    func choose(genre: String?) { apply { $0.genre = genre }; reload() }
    func choose(provider: String?) { apply { $0.provider = provider }; reload() }

    /// The sources that can give the chart of the place and type chosen (what the Source control offers).
    var availableSources: [ExploreCapability] {
        capabilities.capabilities.filter { $0.serves(region: selection.region) && $0.types(forRegion: selection.region).contains(selection.type) && (selection.genre == nil || $0.appliesGenre(selection.genre, type: selection.type)) }
    }

    /// Applies an alternative the person pressed: the only way a result other than the one they chose is shown.
    func apply(_ alternative: ExploreAlternative) {
        let s = alternative.selection
        choice.set(s.region)
        apply { $0.region = choice.region; $0.languages = s.languages; $0.genre = s.genre }
        noteRecent(choice.region)
        reload()
    }

    /// Resets the screen that is shown, and only that one: Charts goes back to its country chart for the country this Mac is set to; every other screen goes back to its blank, worldwide start.
    func reset() {
        let tab = selection.tab
        if tab == .charts { chartMode = .country; defaults.set(chartMode.rawValue, forKey: Self.chartModeKey); choice.set(MusicDiscoveryRegion.systemDefault()) }
        apply { $0 = ExploreSelection(tab: tab, region: tab == .charts ? choice.region : "") }
        tabFilters[tab] = nil
        reload()
    }

    /// The country was changed outside Explore (Listen Now's picker): follow it.
    func syncRegion() {
        // the app's country is the default of Charts only; no other screen follows it
        guard selection.tab == .charts, chartMode == .country, routes.isEmpty, selection.region != choice.region else { return }
        apply { $0.region = choice.region }
        reload()
    }

    func togglePin(region code: String) { var p = pins; _ = p.toggle(region: code); pins = p; pinStore.save(p) }
    func togglePin(language raw: String) { var p = pins; _ = p.toggle(language: raw); pins = p; pinStore.save(p) }

    func set(hideExplicit: Bool) { var p = preferences; p.hideExplicit = hideExplicit; preferences = p; p.save(to: defaults); reload() }
    /// Clears the optional filters of the page shown (explicit, playable, source, genre; languages only where they are optional) in one change. The place or language the page is about stays.
    func clearOptionalFilters(includingLanguages: Bool) {
        var p = preferences; p.hideExplicit = false; p.playableOnly = false; preferences = p; p.save(to: defaults)
        apply { $0.provider = nil; $0.genre = nil; if includingLanguages { $0.languages = [] } }
        reload()
    }
    func set(playableOnly: Bool) { var p = preferences; p.playableOnly = playableOnly; preferences = p; p.save(to: defaults); reload() }

    /// A genre stays chosen only while a source can cut the chosen place and type to it; otherwise the page would show "no chart" with no control left to clear it.
    private func dropGenreIfNothingCutsToIt() {
        guard let genre = selection.genre else { return }
        let still = capabilities.capabilities.contains { $0.appliesGenre(genre, type: selection.type) && $0.serves(region: selection.region) && $0.types(forRegion: selection.region).contains(selection.type) }
        if !still { apply { $0.genre = nil } }
    }

    private func apply(_ change: (inout ExploreSelection) -> Void) {
        var s = selection; change(&s); enforceChartMode(&s)
        selection = s.normalized()
        stateStore.save(selection)
    }

    // MARK: learning what the services publish about themselves

    /// Reads the tables the services publish (Deezer's national charts, Apple's genres, YouTube Music's chart countries) when they are older than a week.
    /// When tables were last asked for in this run (one attempt per ten minutes, so a service that is down is not asked at every page open).
    private static var lastLearnAttempt = Date.distantPast

    func learn(force: Bool) {
        guard force || learned.deezerGenres.isEmpty || Date().timeIntervalSince(learned.updated) > ExploreLearning.lifetime else { return }
        guard force || Date().timeIntervalSince(Self.lastLearnAttempt) > 600 else { return }
        Self.lastLearnAttempt = Date()
        learnTask?.cancel()
        // Any country's chart page lists every country the service charts; the device's own country is asked.
        let old = learned, yt = providers.youTube, store = learnedStore, seed = MusicDiscoveryRegion.systemDefault().uppercased()
        learnTask = Task { [weak self] in
            let countries: (@Sendable () async -> Set<String>)? = yt.map { y in
                let box = ExploreProviderBox(y)
                return { @Sendable in
                    guard let page = try? await box.youTube?.client.browse("FEmusic_charts", selectedValues: [seed]).root else { return [] }
                    return Set(YTMHomeParser.chartCountries(page).map { $0.lowercased() })
                }
            }
            let fresh = await ExploreLearning.refresh(old: old, youTubeCountries: countries)
            guard !Task.isCancelled, let self else { return }
            store.save(fresh)
            guard fresh != self.learned else { return }
            self.learned = fresh; self.learnedBox.value = fresh
            await self.orchestrator.update(capabilities: self.capabilities)
            self.reload()
        }
    }

    // MARK: loading

    private var preferencesKey: String { "\(preferences.hideExplicit)|\(preferences.playableOnly)" }
    private var chartKeyNow: String { [selection.region, selection.languages.joined(separator: ","), selection.window.rawValue, selection.type.rawValue, selection.genre ?? "", preferencesKey].joined(separator: "|") }
    private var previewKeyNow: String { [selection.region, selection.languages.joined(separator: ","), preferencesKey].joined(separator: "|") }
    private var releasesKeyNow: String { [selection.region, selection.languages.joined(separator: ",")].joined(separator: "|") }

    private func reloadForTab() {
        switch selection.tab {
        case .charts: if chart.result == nil || chartKey != chartKeyNow { loadChart() }
        case .discover:
            // what is above the fold; the shelves below ask for their own answers when they come into view (see `ensureLoaded`)
            if !isHidden("topSongsWorldwide"), preview.result == nil || previewKey != previewKeyNow { loadPreview() }
            if !isHidden("newReleases"), releases.list == nil || releasesKey != releasesKeyNow { loadReleases() }
            loadCollections()
            // trending sits beside the top songs: asked too, whichever tab Discover was reached from
            if !isHidden("trendingNow"), hasIndependent, independent.result == nil, !independent.isLoading { loadIndependent() }
            for shelf in activatedShelves { ensureLoaded(shelf) }
        default: break
        }
    }

    /// A stored chart was replaced by a fresh answer in the background: the page that shows it asks again (the answer is fresh now, so nothing is fetched).
    private func chartWasRefreshed() {
        chartRefreshes += 1
        guard routes.isEmpty else { return }
        switch selection.tab {
        case .charts: loadChart()
        case .discover: loadPreview()
        default: break
        }
    }

    func reload() {
        // a language's page shows its songs, its releases and its chart whatever tab it was opened from
        if case .language = routes.last { loadPreview(); loadChart(); loadReleases(); return }
        if case .genre = routes.last { loadChart(); return }
        // a country's page is that place's overview: a change in what the sources can serve (their tables arriving late) asks again
        if case .country = routes.last { loadDiscoverContext(); return }
        switch selection.tab {
        case .charts: loadChart()
        case .discover:
            if !isHidden("topSongsWorldwide") { loadPreview() }
            if !isHidden("newReleases") { loadReleases() }
            if !isHidden("trendingNow") { loadIndependent() }
            loadCollections()
            // the shelves further down are asked again only if they have been in view
            for shelf in activatedShelves { force(shelf) }
        default: break
        }
    }

    /// Shelves of Discover whose answers are asked for only when the shelf comes into view, not when the page opens.
    enum DeferredShelf: Hashable, Sendable { case community, asides, categories }
    @ObservationIgnored private(set) var activatedShelves: Set<DeferredShelf> = []

    /// A shelf came into view: ask for its answer if it has none for the choice now.
    func ensureLoaded(_ shelf: DeferredShelf) {
        activatedShelves.insert(shelf)
        switch shelf {
        case .community: if community.result == nil && !community.isLoading { loadCommunity() }
        case .asides: if (albums.result == nil || artists.result == nil || asideKey != previewKeyNow) && !albums.isLoading && !artists.isLoading { loadAsides() }
        case .categories: if categories == nil || categoriesSource != hub.registry.activeMetadata?.id { loadCategories() }
        }
    }

    private func force(_ shelf: DeferredShelf) {
        switch shelf { case .community: loadCommunity(); case .asides: loadAsides(); case .categories: loadCategories() }
    }

    private var offline: Bool { !MusicNetwork.watch.isOnline }

    /// The chart of the choice, for the Charts tab. A newer choice cancels the one before it, and an answer to an old choice is never shown.
    func loadChart() {
        chartTask?.cancel(); verifyTask?.cancel(); verification = nil
        chartKey = chartKeyNow
        generation += 1
        let mine = generation
        let plan = self.plan, prefs = preferences, off = offline, caps = capabilities
        chart = .loading(previous: chart.result)
        chartTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.debounce)
            guard !Task.isCancelled, let self else { return }
            await self.orchestrator.update(capabilities: caps)
            let result = await self.orchestrator.load(plan, preferences: prefs, offline: off)
            guard !Task.isCancelled, mine == self.generation else { return }
            self.chart = .loaded(result)
            if result.pendingCheck > 0 { self.startVerification(plan: plan, prefs: prefs, offline: off, generation: mine, forChart: true) }
        }
    }

    /// The songs chart of the chosen country (or the world) for the Discover page: the same choice as the Charts tab, always songs, never another country's.
    func loadPreview() {
        previewTask?.cancel()
        previewKey = previewKeyNow
        previewGeneration += 1
        let mine = previewGeneration
        var s = selection; s.type = .songs; s.genre = nil
        let caps = capabilities
        let plan = ExploreResolver.plan(for: s, registry: caps), prefs = preferences, off = offline
        preview = .loading(previous: preview.result)
        previewTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.debounce)
            guard !Task.isCancelled, let self else { return }
            await self.orchestrator.update(capabilities: caps)
            let result = await self.orchestrator.load(plan, preferences: prefs, offline: off)
            guard !Task.isCancelled, mine == self.previewGeneration else { return }
            self.preview = .loaded(result)
        }
    }

    var hasCommunity: Bool { capabilities.capability(ListenBrainzDiscoveryProvider.id) != nil }
    var hasIndependent: Bool { capabilities.capability(AudiusTrendingDiscoveryProvider.id) != nil }

    /// One source's own worldwide list, asked of that source alone (it is not part of the chosen country's chart and never fills one).
    private func singleSource(_ providerID: String, window: ExploreTimeWindow) -> ExplorePlan {
        let selection = ExploreSelection(tab: .discover, region: MusicDiscoveryRegion.worldwide, window: window, type: .songs)
        let source = ExploreSourcePlan(providerID: providerID, region: MusicDiscoveryRegion.worldwide, languageMode: .none, type: .songs, window: window,
                                       genre: nil, genreNotApplied: false, limit: ExploreResolver.defaultLimit, scope: .region(MusicDiscoveryRegion.worldwide))
        return ExplorePlan(selection: selection, plans: [source], unavailable: nil, alternatives: [])
    }

    func loadCommunity() {
        communityTask?.cancel()
        guard hasCommunity else { community = .idle; return }
        let plan = singleSource(ListenBrainzDiscoveryProvider.id, window: communityWindow), prefs = preferences, off = offline
        communityGeneration += 1; let mine = communityGeneration
        community = .loading(previous: community.result)
        communityTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.orchestrator.load(plan, preferences: prefs, offline: off)
            guard !Task.isCancelled, mine == self.communityGeneration else { return }
            self.community = .loaded(result)
        }
    }

    func choose(communityWindow w: ExploreTimeWindow) { communityWindow = w; loadCommunity() }
    func choose(independentWindow w: ExploreTimeWindow) { independentWindow = w; loadIndependent() }
    /// The periods a source gives.
    func windows(of providerID: String) -> [ExploreTimeWindow] { let all = capabilities.capability(providerID)?.windows ?? []; return ExploreTimeWindow.allCases.filter { all.contains($0) } }

    func loadIndependent() {
        independentTask?.cancel()
        guard hasIndependent else { independent = .idle; return }
        let plan = singleSource(AudiusTrendingDiscoveryProvider.id, window: independentWindow), prefs = preferences, off = offline
        independentGeneration += 1; let mine = independentGeneration
        independent = .loading(previous: independent.result)
        independentTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.orchestrator.load(plan, preferences: prefs, offline: off)
            guard !Task.isCancelled, mine == self.independentGeneration else { return }
            self.independent = .loaded(result)
        }
    }

    /// New releases for the choice: worldwide from ListenBrainz; with a country and/or a language, releases of that country and tagged with that RELEASE language from MusicBrainz.
    func loadReleases() {
        releasesTask?.cancel()
        releaseGeneration += 1
        let mine = releaseGeneration
        let languages = selection.languageSet, region = selection.region, loader = releaseLoader
        releasesKey = releasesKeyNow
        let previous = releases.list
        releases = .loading(previous: previous)
        releasesTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.debounce)
            guard !Task.isCancelled else { return }
            var list: ExploreReleaseList?
            var failed = false
            do { list = try await loader(languages, region) }
            catch is CancellationError { return }
            catch { if case MusicError.notFound = error { list = nil } else { failed = true } }
            guard !Task.isCancelled, let self, mine == self.releaseGeneration else { return }
            if let list, !list.albums.isEmpty { self.releases = .loaded(list) }
            else if failed { self.releases = previous.map { .loaded($0) } ?? .failed }   // an outage is not "no releases": what was shown stays, or the page says the sources could not be reached
            else { self.releases = .none }
        }
    }

    // MARK: featured collections

    /// The directory of featured collections, and the content of each collection opened. Independent of country, language, chart mode and every other screen's choice.
    enum CollectionsState: Equatable {
        case idle, loading(previous: [ExploreCollection]), loaded([ExploreCollection]), failed, none
        var list: [ExploreCollection] { switch self { case .loaded(let l): l; case .loading(let p): p; default: [] } }
    }
    enum CollectionContent: Equatable { case loading, loaded([MusicBrowseItem], Date), failed, none }
    private(set) var collectionsDirectory: CollectionsState = .idle
    private(set) var collectionContent: [ExploreCollectionID: CollectionContent] = [:]
    @ObservationIgnored private var collectionsTask: Task<Void, Never>?
    @ObservationIgnored private var collectionTasks: [ExploreCollectionID: Task<Void, Never>] = [:]
    @ObservationIgnored private var collectionsLoadedAt: Date?
    static let collectionsFreshFor: TimeInterval = 15 * 60

    /// What a directory was left showing (facet, source, sort, search), so Back from a collection returns to exactly that. Kept for the session, one per shelf.
    struct DirectoryView: Equatable { var facet = ExploreCollectionFacet.overview; var provider: String?; var period: String?; var releaseType: String?; var dateWindow: String?; var genre: String?; var sort = ExploreCollectionCatalog.Sort.featured; var query = "" }
    /// What a catalogue was showing (tab and filters), kept so Back returns to it. Keyed by the category or language.
    struct CatalogueView { var kind: String; var showArtists: Bool; var type: String?; var genre: String?; var era: Int?; var window: Int = 90; var instrumental: Bool? }
    @ObservationIgnored var catalogueViews: [String: CatalogueView] = [:]
    /// What a Chart Detail was showing (its choice, search and movement filter), by the chart it was opened for, so Back returns to it.
    struct ChartView { var selection: ExploreSelection; var query: String; var only: ExploreChartMovementFilter; var order: ExploreChartOrder = .chart; var releaseType: ExploreAlbumKind? = nil }

    /// Opens a chart in the shared Chart Detail, optionally already narrowed (new entries, rising, biggest climbers...). The chart is the same one whichever way it is opened; only how it is shown differs.
    func openChart(_ s: ExploreSelection, only: ExploreChartMovementFilter = .all, order: ExploreChartOrder = .chart) {
        let n = s.on(.charts)
        if only != .all || order != .chart { chartViews[ExploreChartID(n).raw] = ChartView(selection: n, query: "", only: only, order: order) }
        else if var remembered = chartViews[ExploreChartID(n).raw] { remembered.only = .all; remembered.order = .chart; chartViews[ExploreChartID(n).raw] = remembered }
        push(.chart(n))
    }
    @ObservationIgnored var chartViews: [String: ChartView] = [:]
    @ObservationIgnored var directoryViews: [ExploreCollectionShelf: DirectoryView] = [:]

    var collections: [ExploreCollection] { collectionsDirectory.list }
    func collections(in shelf: ExploreCollectionShelf) -> [ExploreCollection] { collections.filter { $0.shelf == shelf || $0.alsoIn.contains(shelf) } }
    func collection(_ id: ExploreCollectionID) -> ExploreCollection? { collections.first { $0.id == id } }

    /// Reads the directory unless a fresh one is held (`force` asks again for it alone).
    func loadCollections(force: Bool = false) {
        if !force, case .loaded = collectionsDirectory, let at = collectionsLoadedAt, Date().timeIntervalSince(at) < Self.collectionsFreshFor { return }
        if case .loading = collectionsDirectory { return }
        collectionsTask?.cancel()
        let previous = collectionsDirectory.list, loader = collectionLoader
        collectionsDirectory = .loading(previous: previous)
        if force { collectionContent = [:] }
        collectionsTask = Task { [weak self] in
            var list: [ExploreCollection]?
            do {
                // the collection directory fills shelves as sources answer (the first page is published early): for the readiness signal it is background work, not the page's data
                let owner = self
                list = try await UIActivity.asBackground { try await loader.directory(early: { first in
                    await MainActor.run { if let owner, case .loading = owner.collectionsDirectory, !first.isEmpty { owner.collectionsDirectory = .loading(previous: first) } }
                }) }
            } catch is CancellationError { return } catch { list = nil }
            guard !Task.isCancelled, let self else { return }
            if let list, !list.isEmpty { self.collectionsDirectory = .loaded(list); self.collectionsLoadedAt = Date() }
            else if !previous.isEmpty { self.collectionsDirectory = .loaded(previous) }   // an outage keeps what was shown
            else { self.collectionsDirectory = .failed }
        }
    }

    /// Reads one collection's content (cached for the session, asked again by `force`).
    func loadContent(of id: ExploreCollectionID, force: Bool = false) {
        guard let collection = collection(id) else { return }
        if !force { switch collectionContent[id] { case .loading?, .loaded?: return; default: break } }
        collectionTasks[id]?.cancel()
        collectionContent[id] = .loading
        let loader = collectionLoader
        collectionTasks[id] = Task { [weak self] in
            var items: [MusicBrowseItem]?, failed = false
            do { items = try await loader.items(of: collection) } catch is CancellationError { return } catch { if case MusicError.notFound = error { items = nil } else { failed = true } }
            guard !Task.isCancelled, let self else { return }
            if let items, !items.isEmpty { self.collectionContent[id] = .loaded(items, Date()) } else { self.collectionContent[id] = failed ? .failed : CollectionContent.none }
        }
    }

    // MARK: checking languages

    /// Checks the songs of the chart that no language is known for, a few at a time, refreshing the page after each few so the songs that are verified appear as they are. Stops when the choice changes,
    /// when nothing more can be checked (offline, not allowed, or a recording MusicBrainz does not know), or when the page is left.
    private func startVerification(plan: ExplorePlan, prefs: ExplorePreferences, offline: Bool, generation mine: Int, forChart: Bool) {
        guard let verifier else { return }
        verifyTask?.cancel()
        let orchestrator = self.orchestrator
        verifyTask = Task { [weak self] in
            var total = 0, handled = 0
            while !Task.isCancelled {
                var batch: [MusicTrack] = []
                for p in plan.plans { if case .verifyRows = p.languageMode { batch += await orchestrator.unchecked(p) } }
                if total == 0 { total = batch.count }
                if batch.isEmpty { break }
                let chunk = Array(batch.prefix(Self.verifyBatch))
                await verifier.verify(chunk)
                handled += chunk.count
                guard !Task.isCancelled, let self, mine == self.generation else { return }
                let result = await orchestrator.load(plan, preferences: prefs, offline: offline)
                guard !Task.isCancelled, mine == self.generation else { return }
                self.chart = .loaded(result)
                // nothing more can be handled this time: stop instead of asking again
                var after: [MusicTrack] = []
                for p in plan.plans { if case .verifyRows = p.languageMode { after += await orchestrator.unchecked(p) } }
                self.verification = ExploreVerification(done: min(handled, max(total, 1)), total: max(total, 1))
                if after.count >= batch.count { break }
            }
            guard let self, mine == self.generation else { return }
            self.verification = nil
        }
    }

    /// The albums and artists charts of the chosen place: asked of the sources that give them for it, with no language and no genre.
    func loadAsides() {
        asideKey = previewKeyNow
        for type in [ExploreChartType.albums, .artists] {
            var s = selection; s.type = type; s.languages = []; s.genre = nil
            let caps = capabilities, plan = ExploreResolver.plan(for: s, registry: caps), prefs = preferences, off = offline
            // the answer of the place before is kept (dimmed) until the new one arrives, and an answer to an older place is never shown
            let mine: Int
            if type == .albums { albumsGeneration += 1; mine = albumsGeneration; albums = .loading(previous: albums.result) } else { artistsGeneration += 1; mine = artistsGeneration; artists = .loading(previous: artists.result) }
            let task = Task { [weak self] in
                guard let self else { return }
                await self.orchestrator.update(capabilities: caps)
                let result = await self.orchestrator.load(plan, preferences: prefs, offline: off)
                guard !Task.isCancelled, mine == (type == .albums ? self.albumsGeneration : self.artistsGeneration) else { return }
                if type == .albums { self.albums = .loaded(result) } else { self.artists = .loaded(result) }
            }
            if type == .albums { albumsTask?.cancel(); albumsTask = task } else { artistsTask?.cancel(); artistsTask = task }
        }
    }

    /// The moods and genres the browsing source offers (the same as Browse shows).
    func loadCategories() {
        categoriesTask?.cancel()
        guard let source = hub.registry.activeMetadata, !hub.gated else { return }
        // another browsing source gives other moods and genres: the old ones are not kept for it
        if categoriesSource != source.id { categories = nil; categoriesSource = source.id }
        categoriesTask = Task { [weak self] in
            var found: [MusicCategory] = []
            if let yt = source as? YouTubeMusicFullProvider, let moods = try? await yt.moodSections() {
                for sec in moods { let kind = MusicCategoryCatalogue.kind(forSection: sec.title); for t in sec.tiles { found.append(MusicCategory(name: t.title, kind: kind, target: .genre(MusicBrowseGenre(id: t.params, name: t.title)))) } }
            } else if let genres = try? await source.genres() {
                found = genres.map { MusicCategory(name: $0.name, kind: .genre, target: .genre($0), thumbnails: $0.thumbnails) }
            }
            found = MusicCategory.unique(found)
            guard !Task.isCancelled, let self, !found.isEmpty else { return }
            self.categories = found
        }
    }

    /// The chart of each approved country (`ExploreScope`), in priority order, from the first source that is on and serves it. Nothing here reads a pinned or chosen country: Discover works the same for everyone.
    var countryCharts: [ExploreFeaturedChart] {
        ExploreScope.countryCodes.compactMap { code in
            guard let source = capabilities.sources(for: .songs, region: code).first else { return nil }
            return ExploreFeaturedChart(id: code + "|" + source.providerID, title: ExploreTitles.chartName(type: .songs, region: code), source: source.name, region: code, provider: source.providerID)
        }
    }

    /// The charts a person might want to open from Discover: the chosen place, the pinned places and the world, each from the sources that give its songs (data from the capabilities, nothing listed here).
    func featuredCharts(onlyChosenPlace: Bool = false) -> [ExploreFeaturedChart] {
        var out: [ExploreFeaturedChart] = [], seen = Set<String>()
        let places = onlyChosenPlace ? [selection.region] : [selection.region] + pins.regions.prefix(2) + [MusicDiscoveryRegion.worldwide]
        for place in places {
            for cap in capabilities.sources(for: .songs, region: place).prefix(place == selection.region ? 4 : 1) {
                let id = place + "|" + cap.providerID
                guard seen.insert(id).inserted else { continue }
                out.append(ExploreFeaturedChart(id: id, title: ExploreTitles.chartName(type: .songs, region: place), source: cap.name, region: place, provider: cap.providerID))
            }
        }
        return Array(out.prefix(8))
    }

    /// The charts of the world, one for each source that gives them (nothing is blended).
    var worldwideCharts: [ExploreFeaturedChart] {
        capabilities.sources(for: .songs, region: MusicDiscoveryRegion.worldwide).map { ExploreFeaturedChart(id: "|" + $0.providerID, title: ExploreTitles.chartName(type: .songs, region: MusicDiscoveryRegion.worldwide), source: $0.name, region: MusicDiscoveryRegion.worldwide, provider: $0.providerID) }
    }

    /// Opens the full chart of a kind for the place chosen (the Charts tab).
    func openCharts(type: ExploreChartType) {
        apply { $0.type = type; $0.provider = nil; $0.genre = nil; $0.tab = .charts }
        reload()
    }

    /// What Discover needs that is not loaded yet or was loaded for another choice.
    func reloadDiscoverIfNeeded() { reloadForTab() }

    /// Opens a chart in full: the Charts tab with that place and that source. One path: the destination, then the source the card named.
    func open(_ chart: ExploreFeaturedChart) {
        navigate(chart.region.isEmpty ? .globalCharts(.songs) : .countryCharts(chart.region))
        if !chart.region.isEmpty {
            // the country's songs chart itself: the chart identity the country page's own shelf opens (the default source is not named, so the two are one chart)
            let first = capabilities.regionalSources(for: .songs, region: chart.region).first?.providerID
            openChart(ExploreSelection(tab: .charts, region: chart.region, type: .songs, provider: chart.provider == first ? nil : chart.provider))
        }
        noteRecent(chart.region.isEmpty ? choice.region : chart.region)
    }

    /// Stops what is loading (the page was left).
    func suspend() {
        chartTask?.cancel(); previewTask?.cancel(); communityTask?.cancel(); independentTask?.cancel(); releasesTask?.cancel(); verifyTask?.cancel(); learnTask?.cancel(); albumsTask?.cancel(); artistsTask?.cancel(); categoriesTask?.cancel()
        verification = nil
        // what was being loaded is not marked as loading any more, and the next visit asks again
        collectionsTask?.cancel(); collectionTasks.values.forEach { $0.cancel() }; collectionTasks = [:]
        if case .loading(let p) = collectionsDirectory { collectionsDirectory = p.isEmpty ? .idle : .loaded(p) }
        collectionContent = collectionContent.filter { if case .loading = $0.value { false } else { true } }
        chart = chart.settled; preview = preview.settled; community = community.settled; independent = independent.settled; albums = albums.settled; artists = artists.settled; releases = releases.settled
        chartKey = ""; previewKey = ""; releasesKey = ""; asideKey = ""
    }

    // MARK: what the page offers

    /// Which Discover shelves are shown and in what order.
    private(set) var discoverLayout: ExploreDiscoverLayout

    /// Keeps a layout the person finished editing (a draft until then).
    func commitDiscoverLayout(_ layout: ExploreDiscoverLayout) {
        discoverLayout = layout.completed(); discoverLayout.save(defaults)
        // a section that was hidden and is shown again asks for the answer it did not ask for while hidden
        if selection.tab == .discover, routes.isEmpty { reloadForTab() }
    }
    /// A hidden section starts no loading of its own.
    func isHidden(_ id: String) -> Bool { discoverLayout.hidden.contains(id) }
    /// The sections shown now, in the order the person left them: registered, built, available and not hidden.
    var visibleShelves: [String] { discoverLayout.order.filter { !discoverLayout.hidden.contains($0) && isAvailable($0) } }

    /// True when the section is built and a source that is on can fill it. A section that is not is neither drawn nor offered (no empty placeholder).
    func isAvailable(_ id: String) -> Bool {
        guard let d = DiscoverRegistry.descriptor(id), d.isBuilt else { return false }
        switch id {
        case "newReleases", "exploreByLanguage": return true
        case "musicThroughTheYears": if case .loaded(let l) = collectionsDirectory { return l.contains { $0.tags.contains { $0.kind == .decade } } }; return collectionsDirectory != .none
        case "emergingArtists", "independentMusic", "featuredCollections", "featuredPlaylists", "moreCollections":
            // available while the directory is loading, and afterwards only if the shelf has something
            switch collectionsDirectory { case .loaded(let l): return l.contains { $0.shelf.sectionID == id }; case .none: return false; default: return true }
        case "chartsAroundTheWorld": return !countryCharts.isEmpty
        case "soundtracksAndScores", "classicalAndTraditional", "musicCultures": return hub.registry.activeMetadata != nil
        case "topSongsWorldwide": return !capabilities.sources(for: .songs, region: selection.region).isEmpty
        case "trendingNow": return hasIndependent
        case "topAlbumsWorldwide": return !capabilities.sources(for: .albums, region: selection.region).isEmpty
        case "popularArtists": return !capabilities.sources(for: .artists, region: selection.region).isEmpty
        case "exploreByGenre": return !chartGenres.isEmpty || hub.registry.activeMetadata != nil
        case "moodsAndActivities": return hub.registry.activeMetadata != nil
        case "communityFavorites": return hasCommunity
        default: return false
        }
    }

    // MARK: each section's own state and refresh

    /// Where a section is now, from what its loader holds. Every section has its own; none reads another's.
    func sectionState(_ id: String) -> DiscoverSectionState {
        guard isAvailable(id) else { return .unavailable }
        func chart(_ s: ExploreChartState) -> DiscoverSectionState {
            switch s {
            case .idle: return .idle
            case .loading(let previous): return previous?.primary != nil ? .partial : .loading
            case .loaded(let r):
                if r.primary != nil { return r.pendingCheck > 0 ? .partial : .content }
                switch r.noData { case .some(.sourcesFailed), .some(.offline): return .failed; default: return .empty }
            }
        }
        switch id {
        case "topSongsWorldwide": return chart(preview)
        case "trendingNow": return chart(independent)
        case "topAlbumsWorldwide": return chart(albums)
        case "popularArtists": return chart(artists)
        case "communityFavorites": return chart(community)
        case "newReleases":
            switch releases { case .idle: return .idle; case .loading(let p): return p == nil ? .loading : .partial; case .loaded: return .content; case .none: return .empty; case .failed: return .failed }
        case "musicThroughTheYears":
            switch collectionsDirectory { case .idle: return .idle; case .loading(let p): return p.isEmpty ? .loading : .partial; case .loaded: return .content; case .failed: return .failed; case .none: return .empty }
        case "emergingArtists", "independentMusic", "featuredCollections", "featuredPlaylists", "moreCollections":
            switch collectionsDirectory { case .idle: return .idle; case .loading(let p): return p.isEmpty ? .loading : .partial; case .loaded(let l): return l.contains { $0.shelf.sectionID == id } ? .content : .empty; case .failed: return .failed; case .none: return .empty }
        case "exploreByGenre", "moodsAndActivities": return (categories == nil && chartGenres.isEmpty) ? .loading : .content
        case "chartsAroundTheWorld": return countryCharts.isEmpty ? .empty : .content
        default: return .content
        }
    }

    /// The order, the hidden sections and each shown section's state, in one value.
    var discoverPresentation: DiscoverPresentationState {
        DiscoverPresentationState(sectionOrder: discoverLayout.order, hiddenSections: discoverLayout.hidden, sectionStates: Dictionary(uniqueKeysWithValues: visibleShelves.map { ($0, sectionState($0)) }))
    }

    /// Asks again for one section only: its answers are dropped and it loads; no other section is touched.
    func refresh(section id: String) {
        Task { [weak self] in
            guard let self else { return }
            func again(_ s: ExploreSelection) async { await self.orchestrator.refresh(ExploreResolver.plan(for: s, registry: self.capabilities)) }
            var songs = self.selection; songs.type = .songs; songs.genre = nil
            switch id {
            case "topSongsWorldwide": await again(songs); self.loadPreview()
            case "trendingNow": await self.orchestrator.refresh(self.singleSource(AudiusTrendingDiscoveryProvider.id, window: self.independentWindow)); self.loadIndependent()
            case "communityFavorites": await self.orchestrator.refresh(self.singleSource(ListenBrainzDiscoveryProvider.id, window: self.communityWindow)); self.loadCommunity(); self.loadCollections(force: true)
            case "topAlbumsWorldwide", "popularArtists": var s = self.selection; s.languages = []; s.genre = nil; s.type = id == "popularArtists" ? .artists : .albums; await again(s); self.loadAsides()
            case "newReleases": self.loadReleases(); self.loadCollections(force: true)
            case "emergingArtists", "independentMusic", "featuredCollections", "featuredPlaylists", "moreCollections": self.loadCollections(force: true)
            case "exploreByGenre", "moodsAndActivities": self.loadCategories()
            default: break
            }
        }
    }

    /// Opens a destination. One implementation for every screen that links to it: Discover, Browse, Charts and Worldwide call this and nothing else opens these pages.
    func navigate(_ destination: ExploreDestination) {
        switch destination {
        case .route(let r): push(r)
        case .language(let raw): push(.language(raw))
        case .tab(let t): choose(tab: t)
        case .countryChartsDirectory:
            choose(tab: .charts); choose(chartMode: .country)
        case .soundtracks: hub.open(collection: .soundtracks)
        case .collectionDirectory(let shelf, let facet): push(.collectionDirectory(shelf, facet))
        case .collection(let id): push(.collection(id))
        case .globalCharts(let type):
            // the worldwide chart of this kind, in full: the shared Chart Detail (the same chart, with the same identity, as the Charts tab's Global view)
            push(.chart(ExploreSelection(tab: .charts, region: MusicDiscoveryRegion.worldwide, window: selection.window, type: type)))
        case .countryCharts(let code):
            // the country's own chart pages (Songs, Albums, ...): the same pages whether reached from Discover, Charts or Worldwide
            choose(tab: .charts); choose(chartMode: .country); choose(region: code); push(.country(code))
        }
    }

    /// The pages opened above the tab (a directory, a continent, a country), the last one shown.
    private(set) var routes: [ExploreRoute] = []

    /// What was chosen when each page above the tab was opened, so Back returns to exactly that.
    @ObservationIgnored private var routeSelections: [ExploreSelection] = []

    /// Drops every page above the tab (a script going to another tab).
    func routesClear() { while !routes.isEmpty { pop() } }

    func push(_ route: ExploreRoute) {
        routeSelections.append(selection)
        routes.append(route)
        switch route {
        case .country(let code): choose(region: code)   // the page asks for its own sections (charts as they come into view, releases when opened)
        case .language(let raw):
            // the language is the page's subject; the place and the rest are kept
            apply { $0.languages = [raw]; $0.region = ""; $0.genre = nil; $0.provider = nil }   // a language's page has no country
            loadPreview(); loadChart(); loadReleases()
        case .genre(let id):
            // a genre's page keeps its own context (it asks for its own charts, as they come into view); the Charts choice is not touched
            noteRecent(genre: id)
        default: break
        }
    }

    func pop() {
        _ = routes.popLast()
        guard let before = routeSelections.popLast() else { return }
        // a page that changed the choice (a country, a language) gives it back; the tab is the one shown now
        var back = before; back.tab = selection.tab
        guard back != selection else { return }
        choice.set(back.region)
        apply { $0 = back }
        if routes.isEmpty { reloadForTab() } else { reload() }
    }

    /// Everything Discover shows, asked again for the place now chosen (a country page is that place's overview).
    func loadDiscoverContext() { loadPreview(); loadReleases(); loadAsides() }

    /// The languages Discover offers as tiles: the pinned ones, the chosen ones, then the languages of the chosen country from the language table, and for the world the languages
    /// some source has a list of its own for. Never the person's plays (Explore is catalogue-driven, the same for everyone who chooses the same).
    var languageTiles: [MusicLanguage] {
        var seen = Set<String>(), out: [MusicLanguage] = []
        func add(_ l: MusicLanguage) { if l != .latin, seen.insert(l.rawValue).inserted { out.append(l) } }
        pins.languages.compactMap { MusicLanguage(rawValue: $0) }.filter(ExploreScope.contains(language:)).forEach(add)
        selection.languageSet.filter(ExploreScope.contains(language:)).forEach(add)
        if !selection.isWorldwide { MusicLanguageCatalog.languages(ofCountry: selection.region).filter(ExploreScope.contains(language:)).forEach(add) }
        else { Self.balancedLanguages.forEach(add) }
        return Array(out.prefix(8))
    }

    /// The approved languages (`ExploreScope`), one continent after another in turn, so the first shown are from across the world. Every language of the registry that is spoken somewhere on the country table, one continent after another in turn (the continent with the most languages first, the most widely spoken
    /// first inside each), so the first languages shown are from across the world and not those a source happens to publish a list for.
    static let balancedLanguages: [MusicLanguage] = {
        var reach: [String: [String: Int]] = [:]
        for place in ExploreRegions.places() {
            guard let continent = ExploreRegions.continent(of: place.code) else { continue }
            for l in MusicLanguageCatalog.languages(ofCountry: place.code) { reach[l.rawValue, default: [:]][continent, default: 0] += 1 }
        }
        var groups: [String: [(MusicLanguage, Int)]] = [:]
        for l in ExploreScope.languages {
            guard let by = reach[l.rawValue], let home = by.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { continue }
            groups[home, default: []].append((l, by.values.reduce(0, +)))
        }
        let ordered = groups.keys.sorted { (groups[$0]!.count, $1) > (groups[$1]!.count, $0) }
        let lists = ordered.map { c in groups[c]!.sorted { ($0.1, $1.0.englishName) > ($1.1, $0.0.englishName) }.map(\.0) }
        var out: [MusicLanguage] = []; var i = 0
        while out.count < lists.reduce(0, { $0 + $1.count }) { for l in lists where i < l.count { out.append(l[i]) }; i += 1 }
        return out
    }()
}
