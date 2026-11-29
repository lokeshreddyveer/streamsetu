import SwiftUI
import Observation

/// Where the choices that are not the country are kept (the country is the app-wide `MusicRegionChoice`, shared with Listen Now). A damaged value gives the defaults.
struct ExploreStateStore: @unchecked Sendable {
    static let key = "music.explore.state"
    var defaults: UserDefaults = .standard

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
}

@MainActor @Observable final class ExploreModel {
    private(set) var selection: ExploreSelection
    private(set) var pins: ExplorePins
    private(set) var preferences: ExplorePreferences
    private(set) var chart: ExploreChartState = .idle
    private(set) var preview: ExploreChartState = .idle

    @ObservationIgnored let hub: MusicHub
    @ObservationIgnored private let stateStore: ExploreStateStore
    @ObservationIgnored private let pinStore: ExplorePinStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let choice: MusicRegionChoice
    @ObservationIgnored private let orchestrator: ExploreOrchestrator
    @ObservationIgnored private var chartTask: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var previewGeneration = 0

    /// How long a new choice waits for the next one before anything is asked (a person clicking through countries asks for the last one only).
    static let debounce: UInt64 = 150_000_000

    init(hub: MusicHub, defaults: UserDefaults = .standard, choice: MusicRegionChoice = .shared, fetcher: any ExploreFetching = ExploreLiveFetcher()) {
        self.hub = hub; self.defaults = defaults; self.choice = choice
        stateStore = ExploreStateStore(defaults: defaults); pinStore = ExplorePinStore(defaults: defaults)
        var s = ExploreStateStore(defaults: defaults).load()
        // First time: the country the device is set to, when there is one (the person can change it and it is remembered).
        if defaults.object(forKey: MusicDiscoveryRegion.defaultsKey) == nil { choice.set(MusicDiscoveryRegion.systemDefault()) }
        s.region = choice.region
        selection = s.normalized()
        pins = ExplorePinStore(defaults: defaults).load()
        preferences = ExplorePreferences(defaults: defaults)
        orchestrator = ExploreOrchestrator(fetcher: fetcher, capabilities: .builtIn())
    }

    // MARK: what the sources that are on can do

    /// Only the sources the person has switched on are asked.
    var capabilities: ExploreCapabilityRegistry {
        let all = ExploreCapabilityRegistry.builtIn()
        return ExploreCapabilityRegistry(capabilities: all.capabilities.filter { cap in
            hub.registry.isEnabled(cap.providerID == ExploreCapabilityRegistry.spotifyEmbedID ? ExploreCapabilityRegistry.spotifyRegistryID : cap.providerID)
        })
    }

    var plan: ExplorePlan { ExploreResolver.plan(for: selection, registry: capabilities) }

    // MARK: choices

    func choose(tab: ExploreTab) { apply { $0.tab = tab }; reloadForTab() }
    func choose(region code: String) { choice.set(code); apply { $0.region = choice.region }; reload() }
    func choose(languages: [String]) { apply { $0.languages = languages }; reload() }
    func toggle(language raw: String) {
        var list = selection.languages
        if let i = list.firstIndex(of: raw) { list.remove(at: i) } else { list.append(raw) }
        choose(languages: list)
    }
    func choose(window: ExploreTimeWindow) { apply { $0.window = window }; reload() }
    func choose(type: ExploreChartType) { apply { $0.type = type }; reload() }
    func choose(genre: String?) { apply { $0.genre = genre }; reload() }

    /// Applies an alternative the person pressed: the only way a result other than the one they chose is shown.
    func apply(_ alternative: ExploreAlternative) {
        let s = alternative.selection
        choice.set(s.region)
        apply { $0.region = choice.region; $0.languages = s.languages }
        reload()
    }

    func reset() {
        choice.set(MusicDiscoveryRegion.systemDefault())
        apply { $0 = ExploreSelection(tab: $0.tab, region: choice.region) }
        reload()
    }

    /// The country was changed outside Explore (Listen Now's picker): follow it.
    func syncRegion() {
        guard selection.region != choice.region else { return }
        apply { $0.region = choice.region }
        reload()
    }

    func togglePin(region code: String) { var p = pins; _ = p.toggle(region: code); pins = p; pinStore.save(p) }
    func togglePin(language raw: String) { var p = pins; _ = p.toggle(language: raw); pins = p; pinStore.save(p) }

    func set(hideExplicit: Bool) { var p = preferences; p.hideExplicit = hideExplicit; preferences = p; p.save(to: defaults); reload() }
    func set(playableOnly: Bool) { var p = preferences; p.playableOnly = playableOnly; preferences = p; p.save(to: defaults); reload() }

    private func apply(_ change: (inout ExploreSelection) -> Void) {
        var s = selection; change(&s)
        selection = s.normalized()
        stateStore.save(selection)
    }

    // MARK: loading

    private func reloadForTab() {
        switch selection.tab {
        case .charts: if chart.result == nil { loadChart() }
        case .discover: if preview.result == nil { loadPreview() }
        default: break
        }
    }

    func reload() {
        switch selection.tab {
        case .charts: loadChart()
        case .discover: loadPreview()
        default: break
        }
    }

    /// The chart of the choice, for the Charts tab. A newer choice cancels the one before it, and an answer to an old choice is never shown.
    func loadChart() {
        chartTask?.cancel()
        generation += 1
        let mine = generation
        let plan = self.plan, prefs = preferences, offline = !MusicNetwork.watch.isOnline
        chart = .loading(previous: chart.result)
        chartTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.debounce)
            guard !Task.isCancelled, let self else { return }
            let result = await self.orchestrator.load(plan, preferences: prefs, offline: offline)
            guard !Task.isCancelled, mine == self.generation else { return }
            self.chart = .loaded(result)
        }
    }

    /// The songs chart of the chosen country (or the world) for the Discover page: the same choice as the Charts tab, always songs, never another country's.
    func loadPreview() {
        previewTask?.cancel()
        previewGeneration += 1
        let mine = previewGeneration
        var s = selection; s.type = .songs
        let plan = ExploreResolver.plan(for: s, registry: capabilities), prefs = preferences, offline = !MusicNetwork.watch.isOnline
        preview = .loading(previous: preview.result)
        previewTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.debounce)
            guard !Task.isCancelled, let self else { return }
            let result = await self.orchestrator.load(plan, preferences: prefs, offline: offline)
            guard !Task.isCancelled, mine == self.previewGeneration else { return }
            self.preview = .loaded(result)
        }
    }

    /// Stops what is loading (the page was left).
    func suspend() { chartTask?.cancel(); previewTask?.cancel() }

    // MARK: what the page offers

    /// The countries the cards of Discover show: the world, then the pinned countries, then the device's country and the chosen one; each once, at most six.
    var countryCards: [String] {
        var seen = Set<String>(), out: [String] = []
        for code in [MusicDiscoveryRegion.worldwide] + pins.regions + [MusicDiscoveryRegion.systemDefault(), selection.region] where seen.insert(code).inserted {
            if code.isEmpty || capabilities.sources(for: .songs, region: code).isEmpty == false { out.append(code) }
        }
        return Array(out.prefix(6))
    }

    /// The languages Discover offers as tiles: the pinned ones, the chosen ones, then the languages of the chosen country from the language table, and for the world the languages
    /// some source has a list of its own for. Never the person's plays (Explore is catalogue-driven, the same for everyone who chooses the same).
    var languageTiles: [MusicLanguage] {
        var seen = Set<String>(), out: [MusicLanguage] = []
        func add(_ l: MusicLanguage) { if l != .latin, seen.insert(l.rawValue).inserted { out.append(l) } }
        pins.languages.compactMap { MusicLanguage(rawValue: $0) }.forEach(add)
        selection.languageSet.forEach(add)
        if !selection.isWorldwide { MusicLanguageCatalog.languages(ofCountry: selection.region).forEach(add) }
        else { capabilities.capabilities.flatMap(\.languageCollections).sorted().compactMap { MusicLanguage(rawValue: $0) }.forEach(add) }
        return Array(out.prefix(8))
    }
}
