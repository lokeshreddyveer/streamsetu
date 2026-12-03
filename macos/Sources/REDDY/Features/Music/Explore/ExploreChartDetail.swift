import SwiftUI

// The shared Chart Detail (Section 2.1): one chart in full, the same page whichever screen opens it (a chart has one identity: its choice of place or language, kind, period, genre and source). It reads through the same
// orchestrator and cache as the Charts tab, so a chart opened here and on the tab is one answer. Search, New entries and Rising entries only hide rows: every row keeps the place the source gave it.

struct ExploreChartDetailPage: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    @State private var selection: ExploreSelection
    @State private var state: ExploreChartState = .idle
    @State private var query = ""
    @State private var only: ExploreChartMovementFilter = .all
    @State private var order: ExploreChartOrder = .chart
    @State private var releaseType: ExploreAlbumKind?
    @State private var restored = false
    @State private var showAll: Set<String> = []
    @State private var task: Task<Void, Never>?
    @State private var filtersOpen = false
    @AppStorage(ExploreChartLayout.key) private var layoutChoice = ExploreChartLayout.grid.rawValue

    /// Back restores the chart as it was left: its choice, the search and the movement filter (the scroll place is kept per destination by the page column).
    private var memoryKey: String { initialID }
    private let initialID: String

    init(model: ExploreModel, hub: MusicHub, selection: ExploreSelection) {
        self.model = model; self.hub = hub; initialID = ExploreChartID(selection).raw
        let remembered = model.chartViews[ExploreChartID(selection).raw]
        _selection = State(initialValue: remembered?.selection ?? selection.on(.charts))
        _query = State(initialValue: remembered?.query ?? "")
        _only = State(initialValue: remembered?.only ?? .all)
        _order = State(initialValue: remembered?.order ?? .chart)
        _releaseType = State(initialValue: remembered?.releaseType)
    }

    private var plan: ExplorePlan { ExploreResolver.plan(for: selection, registry: model.capabilities) }

    /// Only the kinds and periods a source that serves this chart's place can give.
    private var types: [ExploreChartType] {
        [ExploreChartType.songs, .albums, .artists, .playlists].filter { type in
            var s = selection; s.type = type; s.provider = nil
            return !ExploreResolver.plan(for: s, registry: model.capabilities).plans.isEmpty
        }
    }
    private var windows: [ExploreTimeWindow] {
        let caps = model.capabilities.capabilities.filter { $0.serves(region: selection.region) && $0.types(forRegion: selection.region).contains(selection.type) }
        let all = Set(caps.flatMap(\.windows))
        return ExploreTimeWindow.allCases.filter { all.contains($0) }
    }

    private var list: ExploreRankedList<MusicBrowseItem>? { state.result?.primary }
    private var movements: [String: ExploreChartMovement] { list?.movements ?? [:] }
    private var genreChoices: [ExploreGenre] { model.genres(for: selection) }
    private var hasHistory: Bool { !movements.isEmpty }
    /// The kinds of release the chart's albums carry (from the full chart, so choosing one does not remove the others from the menu).
    private var releaseTypes: [ExploreAlbumKind] { ExploreChartPresentation.releaseTypes(in: list) }

    /// The chart as shown: the person's search and the movement filter hide rows, never renumber them.
    private var shown: ExploreChartState {
        guard var result = state.result, let primary = result.primary else { return state }
        result.primary = ExploreChartPresentation.apply(primary, query: query, only: only, order: order, releaseType: releaseType)
        return .loaded(result)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.md) {
            controls
            ExploreActiveFilters(chips: chips) { query = ""; only = .all; order = .chart; releaseType = nil }
            ExploreResultView(state: shown, model: model, hub: hub, showAll: $showAll, previewCount: 10, idPrefix: "detail", title: ExploreTitles.chartName(type: selection.type, region: selection.region) + (model.genreName(selection.genre).map { " · " + $0 } ?? ""), fullChart: true)
        }
        .onAppear { if state.result == nil { load() } }
        .onChange(of: selection) { _, _ in load() }
        .onChange(of: model.chartRefreshes) { _, _ in load() }
        .onChange(of: model.preferences) { _, _ in load() }   // explicit and playable choices: read again from the stored answer, nothing is asked of a source
        .onChange(of: query) { _, _ in remember() }.onChange(of: only) { _, _ in remember() }.onChange(of: order) { _, _ in remember() }.onChange(of: releaseType) { _, _ in remember() }.onChange(of: selection) { _, _ in remember() }
    }

    private var controls: some View {
        MusicChipFlow(spacing: MusicSpace.lg) {
            if types.count > 1 { ExploreSegmented(items: types, selection: selection.type, title: { ExploreTitles.typeName($0) }) { selection.type = $0; selection.provider = nil; if let g = selection.genre, !model.genres(for: selection).contains(where: { $0.id == g }) { selection.genre = nil }; releaseType = nil } }
            if windows.count > 1 {
                Menu {
                    ForEach(windows, id: \.self) { w in Button(ExploreTitles.windowName(w)) { selection.window = w }.atlas("control.music.exploreWindow") }
                } label: { ExploreDropdownLabel(title: ExploreTitles.windowName(selection.window)) }.exploreDropdown().atlas("control.music.exploreWindow")
            }
            if !genreChoices.isEmpty {
                Menu {
                    Button(Localized.string("All genres")) { selection.genre = nil }.atlas("control.music.exploreGenrePill")
                    ForEach(genreChoices) { g in Button(g.name) { selection.genre = g.id }.atlas("control.music.exploreGenrePill") }
                } label: { ExploreDropdownLabel(title: model.genreName(selection.genre) ?? Localized.string("All genres")) }.exploreDropdown().atlas("control.music.exploreGenrePill")
            }
            if selection.type == .albums, releaseTypes.count > 1 {
                Menu {
                    Button(Localized.string("All releases")) { releaseType = nil }.atlas("control.music.exploreReleaseType")
                    ForEach(releaseTypes, id: \.self) { t in Button(ExploreTitles.releaseTypeName(t)) { releaseType = t }.atlas("control.music.exploreReleaseType") }
                } label: { ExploreDropdownLabel(title: releaseType.map { ExploreTitles.releaseTypeName($0) } ?? Localized.string("All releases")) }.exploreDropdown().atlas("control.music.exploreReleaseType")
            }
            if hasHistory {
                Menu {
                    ForEach(ExploreChartMovementFilter.allCases, id: \.self) { o in Button(ExploreTitles.movementName(o)) { only = o }.atlas("control.music.exploreMovement") }
                } label: { ExploreDropdownLabel(title: only == .all ? Localized.string("Movement") : ExploreTitles.movementName(only)) }.exploreDropdown().atlas("control.music.exploreMovement")
                Menu {
                    ForEach(ExploreChartOrder.allCases, id: \.self) { o in Button(ExploreTitles.orderName(o)) { order = o }.atlas("control.music.exploreChartOrder") }
                } label: { ExploreDropdownLabel(title: ExploreTitles.orderName(order)) }.exploreDropdown().atlas("control.music.exploreChartOrder")
            }
            if selection.type != .songs {
                ExploreSegmented(items: ExploreChartLayout.allCases, selection: ExploreChartLayout(rawValue: layoutChoice) ?? .grid, title: { $0.title }, select: { layoutChoice = $0.rawValue }, atlasID: "control.music.exploreChartLayout")
            }
            ExploreSearchField(prompt: Localized.string("Search in this chart"), text: $query).frame(maxWidth: 240)
            ExplorePill(title: Localized.string("Filters"), active: model.preferences.hideExplicit || model.preferences.playableOnly) { filtersOpen = true }
                .atlas("control.music.exploreFiltersPill").popover(isPresented: $filtersOpen, arrowEdge: .bottom) { ExploreFiltersPopover(model: model) }
            moreMenu
        }
    }

    private var chips: [ExploreActiveFilters.Chip] {
        var c: [ExploreActiveFilters.Chip] = []
        if !query.isEmpty { c.append(.init(id: "q", title: "“" + query + "”", remove: { query = "" })) }
        if only != .all { c.append(.init(id: "movement", title: ExploreTitles.movementName(only), remove: { only = .all })) }
        if order != .chart { c.append(.init(id: "order", title: ExploreTitles.orderName(order), remove: { order = .chart })) }
        if let releaseType { c.append(.init(id: "release", title: ExploreTitles.releaseTypeName(releaseType), remove: { self.releaseType = nil })) }
        return c
    }

    /// The songs on screen, in the chart's order: what the actions below act on (nothing hidden by search, the movement filter, explicit or playable choices is included).
    private var songs: [MusicTrack] { ExploreChartPresentation.songs(shown.result?.primary) }

    private func remember() { model.chartViews[initialID] = .init(selection: selection, query: query, only: only, order: order, releaseType: releaseType) }

    @ViewBuilder private var moreMenu: some View {
        if songs.count >= 2 {
            Menu {
                Button(Localized.string("Play next")) { hub.player.playNext(songs) }.atlas("control.music.exploreChartPlayNext")
                Button(Localized.string("Add to queue")) { hub.player.enqueue(songs) }.atlas("control.music.exploreChartEnqueue")
                Button(Localized.string("Add to playlist…")) { MusicChromeState.shared.addToPlaylist = songs }.atlas("control.music.exploreChartAddToPlaylist")
            } label: { Image(systemName: "ellipsis").foregroundStyle(ColorTokens.textSecondary).frame(width: 28, height: 28) }
                .exploreDropdown().accessibilityLabel(Localized.string("More")).atlas("control.music.exploreChartMore")
        }
    }

    /// Asks for the chart: a stored answer shows at once (see the orchestrator), the page replaces it when a fresh one arrives.
    private func load() {
        task?.cancel()
        let plan = self.plan, prefs = model.preferences, off = !MusicNetwork.watch.isOnline
        state = .loading(previous: state.result)
        let orchestrator = model.chartOrchestrator
        task = Task {
            await orchestrator.update(capabilities: model.capabilities)
            let result = await orchestrator.load(plan, preferences: prefs, offline: off)
            guard !Task.isCancelled else { return }
            state = .loaded(result)
        }
    }
}
