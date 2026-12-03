import SwiftUI
import Observation

// Global charts (Section 2.2): the worldwide rankings in one place, Overview then Songs, Albums, Artists and Playlists. Every shelf here is a view of a chart the shared Chart Detail also opens: the same chart has one identity,
// one stored answer and one history whichever way it is reached, and nothing is asked twice. A global chart has no country, no language and nothing of the person's listening in it.
//
// What the shelves are, honestly:
//  - "Top <kind>": the first source that serves the world for the kind, with that source's own ranks.
//  - "Most listened <kind>": ListenBrainz's count of what its community listens to, a different measure from the top chart (shown only when that source is on).
//  - "Trending independent songs/playlists": Audius's own trending (independent artists). Its playlists are asked only for their own shelf, so a slow answer never holds up another chart; the stored copy shows meanwhile.
//  - "New chart entries", "Rising", "Biggest climbers/fallers": views of the top chart that exist only when the chart has been read in consecutive periods (nothing here is invented).
//  - "Most streamed" is not a separate shelf: no source here publishes a stream count, and the top chart is not relabelled to look like one.

enum ExploreGlobalSection: String, CaseIterable, Sendable {
    case overview, songs, albums, artists, playlists

    var type: ExploreChartType? {
        switch self { case .overview: nil; case .songs: .songs; case .albums: .albums; case .artists: .artists; case .playlists: .playlists }
    }
    var title: String {
        switch self {
        case .overview: Localized.string("Overview")
        case .songs: Localized.string("Songs")
        case .albums: Localized.string("Albums")
        case .artists: Localized.string("Artists")
        case .playlists: Localized.string("Playlists")
        }
    }
}

/// One shelf of the Global pages, as data: what chart it reads and how it shows it. Pure, so the same plan is used by the page and by the tests.
struct ExploreGlobalShelf: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case top, mostListened, trending, newEntries, rising, climbers, fallers }
    var kind: Kind
    var type: ExploreChartType
    /// The country the shelf is for; empty for the world. The same shelves serve both: a country's top chart is the same chart the Chart Detail opens for it.
    var region: String = ""
    /// The language or the genre the shelf is for (language and genre pages, 2.4); never together with a country. The chart is the one the Chart Detail opens for the same context.
    var languages: [String] = []
    var genre: String? = nil
    /// The name of that context, for the shelf's title ("Rock", "Telugu"); empty for the world and for a country.
    var contextName: String = ""
    var id: String { kind.rawValue + "|" + type.rawValue + (region.isEmpty ? "" : "|" + region) + (languages.isEmpty ? "" : "|" + languages.joined(separator: ",")) + (genre.map { "|" + $0 } ?? "") }

    /// The chart this shelf reads. The top chart and the shelves derived from it share one selection (so one stored answer).
    func selection(window: ExploreTimeWindow = .week) -> ExploreSelection {
        switch kind {
        case .mostListened: ExploreSelection(tab: .charts, window: window, type: type, provider: ListenBrainzDiscoveryProvider.id)
        case .trending: ExploreSelection(tab: .charts, window: window, type: type, genre: genre, provider: AudiusTrendingDiscoveryProvider.id)
        default: ExploreSelection(tab: .charts, region: region, languages: languages, window: window, type: type, genre: genre)
        }
    }

    /// True for a shelf that is a view of movement: it needs a comparable earlier reading to say anything.
    var needsHistory: Bool { switch kind { case .newEntries, .rising, .climbers, .fallers: true; default: false } }

    var title: String {
        if !region.isEmpty, kind == .top { return ExploreTitles.titleOfChart(type: type, region: region) }
        if !contextName.isEmpty {
            switch kind {
            case .top: return type == .artists ? Localized.string("Top artists · %@", contextName) : ExploreTitles.chartName(type: type, place: contextName)
            case .trending: return Localized.string("Trending songs · %@", contextName)
            default: break
            }
        }
        return switch (kind, type) {
        case (.top, .songs): Localized.string("Top songs worldwide")
        case (.top, .albums): Localized.string("Top albums worldwide")
        case (.top, .artists): Localized.string("Top artists worldwide")
        case (.top, _): Localized.string("Top playlists worldwide")
        case (.mostListened, .songs): Localized.string("Most listened songs")
        case (.mostListened, .albums): Localized.string("Most listened albums")
        case (.mostListened, _): Localized.string("Most listened artists")
        case (.trending, .playlists): Localized.string("Trending independent playlists")
        case (.trending, _): Localized.string("Trending independent songs")
        case (.newEntries, _): Localized.string("New chart entries")
        case (.rising, .songs): Localized.string("Rising songs")
        case (.rising, .albums): Localized.string("Rising albums")
        case (.rising, .artists): Localized.string("Rising artists")
        case (.rising, _): Localized.string("Rising playlists")
        case (.climbers, _): Localized.string("Biggest climbers")
        case (.fallers, _): Localized.string("Biggest fallers")
        }
    }

    /// The shelves of a page, in order, for the sources that are on. A shelf whose source is off is not listed.
    static func shelves(for section: ExploreGlobalSection, registry: ExploreCapabilityRegistry, region: String = "", languages: [String] = [], genre: String? = nil, contextName: String = "") -> [ExploreGlobalShelf] {
        let contextual = !languages.isEmpty || genre != nil
        func has(_ type: ExploreChartType, provider: String? = nil) -> Bool {
            // a language or a genre is asked of the resolver, which knows what each source can cut to; the world and a country read the table
            if contextual || provider != nil { return !ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: region, languages: languages, type: type, genre: genre, provider: provider), registry: registry).plans.isEmpty }
            return registry.regionalSources(for: type, region: region).contains { provider == nil || $0.providerID == provider }
        }
        func placed(_ s: [ExploreGlobalShelf]) -> [ExploreGlobalShelf] { s.map { var x = $0; x.region = region; x.languages = languages; x.genre = genre; x.contextName = contextName; return x } }
        func top(_ type: ExploreChartType) -> [ExploreGlobalShelf] {
            guard has(type) else { return [] }
            var out = [ExploreGlobalShelf(kind: .top, type: type)]
            if !contextual, has(type, provider: ListenBrainzDiscoveryProvider.id) { out.append(ExploreGlobalShelf(kind: .mostListened, type: type)) }
            // Audius's own trending (independent artists), worldwide or for a genre (it has no language and no country)
            if languages.isEmpty, region.isEmpty, (type == .songs || (type == .playlists && genre == nil)), has(type, provider: AudiusTrendingDiscoveryProvider.id) { out.append(ExploreGlobalShelf(kind: .trending, type: type)) }
            return out
        }
        func movement(_ type: ExploreChartType, rising: Bool = true, extras: Bool = false) -> [ExploreGlobalShelf] {
            guard has(type) else { return [] }
            var out = [ExploreGlobalShelf(kind: .newEntries, type: type)]
            if rising { out.append(ExploreGlobalShelf(kind: .rising, type: type)) }
            if extras { out += [ExploreGlobalShelf(kind: .climbers, type: type), ExploreGlobalShelf(kind: .fallers, type: type)] }
            return out
        }
        switch section {
        case .overview:
            // the four top charts first; then what moved (once per kind, the new entries gathered under the kind that has them), then what listeners play most
            let types: [ExploreChartType] = [.songs, .albums, .artists, .playlists]
            return placed(types.flatMap { t in has(t) ? [ExploreGlobalShelf(kind: .top, type: t)] : [] }
                + [ExploreChartType.songs, .albums, .artists].flatMap { movement($0, rising: true).filter { $0.kind == .rising } }
                + [ExploreChartType.songs, .albums, .artists].flatMap { t in !contextual && has(t, provider: ListenBrainzDiscoveryProvider.id) ? [ExploreGlobalShelf(kind: .mostListened, type: t)] : [] }
                + (!contextual && region.isEmpty && has(.songs, provider: AudiusTrendingDiscoveryProvider.id) ? [ExploreGlobalShelf(kind: .trending, type: .songs)] : []))
        case .songs: return placed(top(.songs) + movement(.songs, extras: true))
        case .albums: return placed(top(.albums) + movement(.albums))
        case .artists: return placed(top(.artists) + movement(.artists))
        case .playlists: return placed(top(.playlists) + movement(.playlists))
        }
    }

    /// The rows a shelf shows from its chart's answer, with their original ranks; nil when the shelf has nothing to say (a movement shelf with no movement).
    func rows(from list: ExploreRankedList<MusicBrowseItem>) -> ExploreRankedList<MusicBrowseItem>? {
        let shown: ExploreRankedList<MusicBrowseItem>
        switch kind {
        case .top, .mostListened, .trending: shown = list
        case .newEntries: shown = ExploreChartPresentation.apply(list, query: "", only: .new)
        case .rising: shown = ExploreChartPresentation.apply(list, query: "", only: .rising, order: .biggestClimbers)
        case .climbers: shown = ExploreChartPresentation.apply(list, query: "", only: .all, order: .biggestClimbers)
        case .fallers: shown = ExploreChartPresentation.apply(list, query: "", only: .all, order: .biggestFallers)
        }
        return shown.isEmpty ? nil : shown
    }

    struct AvailableChart: Identifiable, Hashable { var type: ExploreChartType; var provider: String; var source: String; var title: String; var id: String { type.rawValue + "|" + provider } }

    /// The worldwide charts the registry's sources have, by kind then source (pure).
    static func available(registry: ExploreCapabilityRegistry, kinds: [ExploreChartType]) -> [AvailableChart] {
        kinds.flatMap { type in
            registry.sources(for: type, region: "").map { cap in
                AvailableChart(type: type, provider: cap.providerID, source: cap.name, title: ExploreTitles.typeName(type) + " · " + cap.name)
            }
        }
    }

    /// What Show all opens: the shared Chart Detail of the shelf's chart, already narrowed the way the shelf is.
    var detail: (only: ExploreChartMovementFilter, order: ExploreChartOrder) {
        switch kind {
        case .newEntries: (.new, .chart)
        case .rising: (.rising, .biggestClimbers)
        case .climbers: (.all, .biggestClimbers)
        case .fallers: (.all, .biggestFallers)
        default: (.all, .chart)
        }
    }
}

/// Asks for the charts of the Global pages as they come into view, never all at once: the answers are the orchestrator's (stored copy at once, one request for equal asks), and leaving the page cancels what is still waiting.
@MainActor @Observable final class ExploreGlobalLoader {
    private(set) var results: [String: ExploreResolver.Result<MusicBrowseItem>] = [:]
    private(set) var failed: Set<String> = []
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]

    static func key(_ s: ExploreSelection) -> String { ExploreChartID(s).raw }

    func result(_ s: ExploreSelection) -> ExploreResolver.Result<MusicBrowseItem>? { results[Self.key(s)] }
    func isLoading(_ s: ExploreSelection) -> Bool { tasks[Self.key(s)] != nil }

    func ensure(_ s: ExploreSelection, model: ExploreModel, force: Bool = false) {
        let key = Self.key(s)
        selections[key] = s
        if !force, results[key] != nil || tasks[key] != nil { return }
        tasks[key]?.cancel()
        let plan = ExploreResolver.plan(for: s, registry: model.capabilities), prefs = model.preferences, off = !MusicNetwork.watch.isOnline
        let orchestrator = model.chartOrchestrator, capabilities = model.capabilities
        failed.remove(key)
        tasks[key] = Task { [weak self] in
            await orchestrator.update(capabilities: capabilities)
            let r = await orchestrator.load(plan, preferences: prefs, offline: off)
            guard !Task.isCancelled, let self else { return }
            self.tasks[key] = nil
            if r.primary != nil { self.results[key] = r } else { self.failed.insert(key) }
        }
    }

    /// Asks again for the charts already shown (a new stored answer arrived, or the person refreshed).
    func reload(model: ExploreModel) {
        for key in Array(results.keys) { if let s = selections[key] { ensure(s, model: model, force: true) } }
    }
    @ObservationIgnored private var selections: [String: ExploreSelection] = [:]

    func cancelAll() { for t in tasks.values { t.cancel() }; tasks = [:] }
}

struct ExploreGlobalHub: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    @State private var loader = ExploreGlobalLoader()
    @Environment(\.exploreLayout) private var layout

    private var section: ExploreGlobalSection { model.globalSection }

    /// Only the kinds a source that serves the world has: a page that no source can fill is not offered.
    private var sections: [ExploreGlobalSection] {
        ExploreGlobalSection.allCases.filter { s in
            guard let t = s.type else { return true }
            return !model.capabilities.sources(for: t, region: "").isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            if sections.count > 2 {
                ExploreSegmented(items: sections, selection: section, title: { $0.title }) { model.globalSection = $0 }
            }
            let shelves = ExploreGlobalShelf.shelves(for: section, registry: model.capabilities)
            LazyVStack(alignment: .leading, spacing: MusicSpace.xl) {
                ForEach(shelves) { shelf in ExploreGlobalShelfView(shelf: shelf, model: model, hub: hub, loader: loader) }
                if let type = section.type { genreShelf(type) }
                if section == .artists { artistsOnTheCharts }
                availableCharts
            }
            .id(section)
        }
        .onChange(of: model.chartRefreshes) { _, _ in loader.reload(model: model) }
        .onChange(of: model.preferences) { _, _ in loader.reload(model: model) }
        .onDisappear { loader.cancelAll() }
    }

    // MARK: genre charts

    /// Each genre a source that serves the world can cut this kind of chart to; a genre opens the same Chart Detail with that genre applied.
    @ViewBuilder private func genreShelf(_ type: ExploreChartType) -> some View {
        let genres = model.genres(for: ExploreSelection(tab: .charts, type: type))
        if !genres.isEmpty {
            ExploreShelf(title: genreTitle(type), state: .content) {
                ExploreCardRow {
                    ForEach(genres) { g in
                        ExploreCategoryCard(title: g.name, subtitle: nil, seed: g.id) { model.openChart(ExploreSelection(tab: .charts, type: type, genre: g.id)) }
                    }
                }
            }
        }
    }

    private func genreTitle(_ type: ExploreChartType) -> String {
        switch type {
        case .songs: Localized.string("Genre charts")
        case .albums: Localized.string("Genre album charts")
        case .artists: Localized.string("Genre artist charts")
        default: Localized.string("Genre playlist charts")
        }
    }

    // MARK: derived artists

    /// Artists with songs on the top chart: a collection derived from the chart, kept apart from the artist ranking above (it opens the existing Artists on the charts collection).
    @ViewBuilder private var artistsOnTheCharts: some View {
        let dz = DeezerDiscoveryProvider.id
        if model.capabilities.capability(dz) != nil {
            ExploreShelf(title: Localized.string("Artists on the charts"), subtitle: Localized.string("Artists with songs on a chart. This is not a ranking of artists."), onShowAll: { model.navigate(.collectionDirectory(.popularArtists, ExploreCollectionFacet.overview.key)) }, state: .content) {
                ExploreCardRow {
                    ExploreCategoryCard(title: Localized.string("Artists from top songs"), subtitle: nil, seed: "chart-artists") { model.navigate(.collection(ExploreCollectionID(provider: dz, kind: "chart-artists", key: "0").raw)) }
                }
            }
        }
    }

    // MARK: available charts

    /// Every worldwide chart a source that is on really has, one card each (kind and source), so a chart that is not on a shelf can still be opened.
    @ViewBuilder private var availableCharts: some View {
        let charts = ExploreGlobalShelf.available(registry: model.capabilities, kinds: section.type.map { [$0] } ?? [.songs, .albums, .artists, .playlists])
        if !charts.isEmpty {
            ExploreShelf(title: Localized.string("Available global charts"), state: .content) {
                ExploreCardRow {
                    ForEach(charts) { c in
                        ExploreChartCard(chart: ExploreFeaturedChart(id: c.id, title: c.title, source: c.source, region: "", provider: c.provider)) {
                            model.openChart(ExploreSelection(tab: .charts, type: c.type, provider: c.provider))
                        }
                    }
                }
            }
        }
    }
}

/// One shelf: its title, the first rows of its chart with their ranks, and Show all into the shared Chart Detail. Asks for its chart only when it comes into view.
struct ExploreGlobalShelfView: View {
    let shelf: ExploreGlobalShelf
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let loader: ExploreGlobalLoader

    private var selection: ExploreSelection { shelf.selection() }
    private var list: ExploreRankedList<MusicBrowseItem>? { loader.result(selection)?.primary }

    var body: some View {
        Group {
            if let list {
                // a movement shelf with nothing to show is left out: no earlier reading, no claim
                if let shown = shelf.rows(from: list) { content(shown) }
            } else if loader.failed.contains(ExploreGlobalLoader.key(selection)) {
                if !shelf.needsHistory { ExploreShelf(title: shelf.title, state: .failed, onRefresh: { loader.ensure(selection, model: model, force: true) }) { EmptyView() } }
            } else if !shelf.needsHistory {
                ExploreShelf(title: shelf.title, state: .loading) { EmptyView() }
            }
        }
        .onAppear { loader.ensure(selection, model: model) }
    }

    @ViewBuilder private func content(_ shown: ExploreRankedList<MusicBrowseItem>) -> some View {
        let visible = shelf.type == .songs ? 5 : 12
        // songs: a pool larger than the five shown, so one that cannot play is replaced by the next in order (the chart's own places are kept)
        let preview = shown.preview(shelf.type == .songs ? MusicAvailabilityPolicy.candidatePool(forVisible: visible) : visible)
        ExploreShelf(title: shelf.title, onShowAll: { open() }, showAllTitle: Localized.string("Show all %lld", shown.count), state: .content) {
            if shelf.type == .songs {
                let tracks = preview.compactMap { row -> MusicTrack? in if case .track(let t) = row.item { t } else { nil } }
                MusicChartSongs(hub: hub, tracks: tracks, chartID: "explore:global:" + shelf.id, numbered: true, showsAlbum: false, movements: shown.movements,
                                sourceRanks: Dictionary(preview.map { (ExploreItemKey.key($0.item), $0.rank) }, uniquingKeysWith: { a, _ in a }), capacity: visible)
                    .environment(\.musicRowRankWithArtwork, true)
            } else {
                ExploreCardRow {
                    ForEach(preview, id: \.self) { row in
                        MusicCard(result: row.item, queue: [], hub: hub)
                            .overlay(alignment: .topLeading) { ExploreRankBadge(rank: row.rank, movement: shown.movements[ExploreItemKey.key(row.item)]) }
                    }
                }
            }
        }
    }

    private func open() { model.openChart(selection, only: shelf.detail.only, order: shelf.detail.order) }
}
