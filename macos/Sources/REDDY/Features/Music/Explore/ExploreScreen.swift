import SwiftUI

/// The Explore page: four tabs (Discover, Charts, Browse, Worldwide), a country pill, a language pill and a filters pill. Every list shows the source's own ranks; a choice with no list says so and offers
/// other lists only as buttons the person presses.
struct ExploreScreen: View {
    @Bindable var hub: MusicHub
    @State private var model: ExploreModel
    @State private var choice = MusicRegionChoice.shared
    @State private var showAll: Set<String> = []

    init(hub: MusicHub) { self.hub = hub; _model = State(initialValue: ExploreModel(hub: hub)) }

    var body: some View {
        MusicScreen(title: Localized.string("Explore"), scrollKey: "explore.new", trailing: { EmptyView() }, content: {
            VStack(alignment: .leading, spacing: MusicSpace.lg) {
                ExploreControlBar(model: model)
                if hub.gated {
                    MusicEmptyState(glyph: .emptySearch, title: Localized.string("Music is not online right now."), message: Localized.string("Explore comes back when Music is online again."))
                } else if model.capabilities.capabilities.isEmpty && hub.registry.activeMetadata == nil {
                    MusicEmptyState(glyph: .emptySearch, title: Localized.string("No music source is switched on"), message: Localized.string("Switch a source on in Settings to browse charts here."),
                                    actionTitle: Localized.string("Open Settings")) { hub.nav.select(.settings) }
                } else {
                    switch model.selection.tab {
                    case .discover: ExploreDiscoverTab(model: model, hub: hub)
                    case .charts: ExploreChartsTab(model: model, hub: hub, showAll: $showAll)
                    case .browse: ExploreBrowseTab(hub: hub)
                    case .worldwide: ExploreWorldwideTab(model: model)
                    }
                }
            }
        })
        .task { model.reload() }
        .onChange(of: choice.region) { _, _ in model.syncRegion() }
        .onDisappear { model.suspend() }
    }
}

// MARK: controls

struct ExploreControlBar: View {
    @Bindable var model: ExploreModel
    @State private var languagesOpen = false
    @State private var filtersOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            HStack(spacing: MusicSpace.xs) {
                ForEach(ExploreTab.allCases, id: \.self) { tab in
                    MusicChip(title: ExploreTitles.tabName(tab), selected: model.selection.tab == tab) { model.choose(tab: tab) }
                        .atlas("control.music.exploreTab")
                }
            }
            if model.selection.tab == .discover || model.selection.tab == .charts {
                HStack(spacing: MusicSpace.xs) {
                    MusicCountryPicker(region: model.selection.region) { model.choose(region: $0) }
                    MusicChip(title: ExploreTitles.languagePill(model.selection.languageSet.map(\.displayName)), selected: !model.selection.languages.isEmpty, trailing: .chevron) { languagesOpen = true }
                        .atlas("control.music.exploreLanguagePill")
                        .popover(isPresented: $languagesOpen, arrowEdge: .bottom) { ExploreLanguagePicker(model: model) }
                    MusicChip(title: Localized.string("Filters"), selected: model.preferences.hideExplicit || model.preferences.playableOnly, trailing: .chevron) { filtersOpen = true }
                        .atlas("control.music.exploreFiltersPill")
                        .popover(isPresented: $filtersOpen, arrowEdge: .bottom) { ExploreFiltersPopover(model: model) }
                    Spacer(minLength: 0)
                    if model.selection.isCustomised {
                        Button(Localized.string("Reset")) { model.reset() }.buttonStyle(.plain).foregroundStyle(ColorTokens.textSecondary).atlas("control.music.exploreReset")
                    }
                }
            }
            if model.selection.tab == .charts { chartChoices }
        }
    }

    private var chartChoices: some View {
        HStack(spacing: MusicSpace.xs) {
            ForEach(ExploreChartType.allCases.filter { $0 != .videos }, id: \.self) { t in
                MusicChip(title: ExploreTitles.typeName(t), selected: model.selection.type == t) { model.choose(type: t) }.atlas("control.music.exploreChartType")
            }
            Divider().frame(height: 16)
            ForEach(ExploreTimeWindow.allCases, id: \.self) { w in
                MusicChip(title: ExploreTitles.windowName(w), selected: model.selection.window == w) { model.choose(window: w) }.atlas("control.music.exploreWindow")
            }
        }
    }
}

struct ExploreLanguagePicker: View {
    @Bindable var model: ExploreModel
    @State private var query = ""

    private var languages: [MusicLanguage] {
        let all = MusicLanguage.allCases.filter { $0 != .latin }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let list = q.isEmpty ? all : all.filter { $0.displayName.lowercased().contains(q) || $0.englishName.lowercased().contains(q) }
        let pinned = Set(model.pins.languages)
        return list.sorted { (pinned.contains($0.rawValue) ? 0 : 1, $0.displayName) < (pinned.contains($1.rawValue) ? 0 : 1, $1.displayName) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            TextField(Localized.string("Search languages"), text: $query).textFieldStyle(.roundedBorder).atlas("control.music.exploreLanguageSearch")
            Text(Localized.string("Up to %lld at a time", ExploreSelection.languageLimit)).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(languages, id: \.rawValue) { l in
                        let on = model.selection.languages.contains(l.rawValue)
                        HStack {
                            Button { model.toggle(language: l.rawValue) } label: {
                                HStack { Image(systemName: on ? "checkmark.square.fill" : "square"); Text(verbatim: l.displayName); Spacer() }
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).atlas("control.music.exploreLanguageToggle")
                            Button { model.togglePin(language: l.rawValue) } label: { Image(systemName: model.pins.languages.contains(l.rawValue) ? "pin.fill" : "pin") }
                                .buttonStyle(.plain).foregroundStyle(ColorTokens.textSecondary).atlas("control.music.explorePinLanguage")
                                .accessibilityLabel(Localized.string("Pin %@", l.displayName))
                        }.padding(.vertical, 3)
                    }
                }
            }.frame(height: 280)
            if !model.selection.languages.isEmpty {
                Button(Localized.string("Clear languages")) { model.choose(languages: []) }.atlas("control.music.exploreLanguageClear")
            }
        }.padding(MusicSpace.md).frame(width: 300)
    }
}

struct ExploreFiltersPopover: View {
    @Bindable var model: ExploreModel
    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.sm) {
            Toggle(Localized.string("Hide explicit songs"), isOn: Binding(get: { model.preferences.hideExplicit }, set: { model.set(hideExplicit: $0) })).atlas("control.music.exploreHideExplicit")
            Toggle(Localized.string("Only songs that can play"), isOn: Binding(get: { model.preferences.playableOnly }, set: { model.set(playableOnly: $0) })).atlas("control.music.explorePlayableOnly")
            Text(Localized.string("Explicit songs are shown with an E unless you hide them.")).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
        }.padding(MusicSpace.md).frame(width: 280)
    }
}

// MARK: a chart

/// One chart's rows: the first few on a page, all of them on request; the source's ranks, named by the source, with how old the list is.
struct ExploreChartBlock: View {
    let list: ExploreRankedList<MusicBrowseItem>
    let hub: MusicHub
    let id: String
    var previewCount = 10
    var forceAll = false
    @Binding var showAll: Set<String>

    var body: some View {
        let open = forceAll || showAll.contains(id)
        let rows = open ? list.rows : list.preview(previewCount)
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            HStack(alignment: .firstTextBaseline) {
                MusicSectionTitle(title: list.title)
                Spacer()
                Text(verbatim: list.asOf.formatted(.relative(presentation: .named))).font(Typography.caption).foregroundStyle(ColorTokens.textTertiary)
            }
            let songs: [MusicTrack] = rows.compactMap { if case .track(let t) = $0.item { t } else { nil } }
            if songs.count == rows.count, !songs.isEmpty {
                // Songs play through the app's chart path (checked for a playable copy first); the source's rank stays when nothing is hidden.
                MusicChartSongs(hub: hub, tracks: songs, chartID: "explore:" + id, numbered: list.hiddenByFilters == 0)
            } else {
                LazyVGrid(columns: MusicLayout.gridColumns, alignment: .leading, spacing: MusicSpace.md) {
                    ForEach(rows, id: \.self) { row in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: "#\(row.rank)").font(Typography.caption).foregroundStyle(ColorTokens.textTertiary)
                            MusicCard(result: row.item, queue: [], hub: hub)
                        }
                    }
                }
            }
            HStack(spacing: MusicSpace.sm) {
                if list.count > previewCount, !forceAll {
                    Button(open ? Localized.string("Show fewer") : Localized.string("Show all %lld", list.count)) {
                        if open { showAll.remove(id) } else { showAll.insert(id) }
                    }.buttonStyle(.plain).foregroundStyle(ColorTokens.accent).atlas("control.music.exploreShowAll")
                }
                if list.hiddenByFilters > 0 {
                    Text(Localized.string("%lld hidden by your filters", list.hiddenByFilters)).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
                }
            }
        }
    }
}

/// The answer of a choice: its list, other labelled lists, or why there is none with buttons for what else could be shown.
struct ExploreResultView: View {
    let state: ExploreChartState
    @Bindable var model: ExploreModel
    let hub: MusicHub
    @Binding var showAll: Set<String>
    var previewCount = 10
    var idPrefix = "chart"

    var body: some View {
        if let r = state.result {
            VStack(alignment: .leading, spacing: MusicSpace.xl) {
                if let primary = r.primary {
                    ExploreChartBlock(list: primary, hub: hub, id: idPrefix + ":" + primary.providerID, previewCount: previewCount, showAll: $showAll)
                    if r.unknownLanguage > 0 {
                        Text(Localized.string("%lld songs have no known language and are not counted here.", r.unknownLanguage)).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
                    }
                    ForEach(r.additional.indices, id: \.self) { i in
                        ExploreChartBlock(list: r.additional[i], hub: hub, id: idPrefix + ":" + r.additional[i].providerID, previewCount: previewCount, showAll: $showAll)
                    }
                } else if let reason = r.noData {
                    VStack(alignment: .leading, spacing: MusicSpace.sm) {
                        MusicEmptyState(glyph: .emptySearch, title: ExploreTitles.message(for: reason, selection: model.selection))
                        HStack(spacing: MusicSpace.xs) {
                            ForEach(r.alternatives, id: \.self) { alt in
                                Button(ExploreTitles.title(for: alt)) { model.apply(alt) }.musicButton(.secondary, size: .regular).atlas("control.music.exploreAlternative")
                            }
                            if reason == .offline || reason == .sourcesFailed { Button(Localized.string("Try again")) { model.reload() }.musicButton(.secondary, size: .regular).atlas("control.music.exploreRetry") }
                        }.frame(maxWidth: .infinity)
                    }
                }
            }
            .opacity(state.isLoading ? 0.45 : 1).animation(.easeOut(duration: 0.15), value: state.isLoading)
        } else if state.isLoading {
            VStack(alignment: .leading, spacing: MusicSpace.xs) { ForEach(0..<6, id: \.self) { _ in MusicSkeletonBlock(width: nil, height: 44) } }
        }
    }
}

// MARK: tabs

struct ExploreChartsTab: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    @Binding var showAll: Set<String>
    var body: some View { ExploreResultView(state: model.chart, model: model, hub: hub, showAll: $showAll, previewCount: 10, idPrefix: "chart") }
}

struct ExploreDiscoverTab: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    @State private var showAll: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.xl) {
            ExploreResultView(state: model.preview, model: model, hub: hub, showAll: $showAll, previewCount: 5, idPrefix: "discover")
            if !model.languageTiles.isEmpty {
                VStack(alignment: .leading, spacing: MusicSpace.xs) {
                    MusicSectionTitle(title: Localized.string("Languages"))
                    MusicCategoryGrid(categories: model.languageTiles.map { l in
                        MusicCategory(name: l.displayName, kind: .language, target: .search(l.englishName), language: l, stableName: l.englishName)
                    }, owner: "explore.discover.languages") { c in
                        if let l = c.language { hub.open(.genre(MusicBrowseGenre(id: MusicLanguageLayout.routeID(l), name: c.name, thumbnails: c.thumbnails, stableName: c.stableName))) }
                    }
                }
            }
            communityAndSoundtracks
        }
        .onAppear { if model.preview.result == nil { model.loadPreview() } }
    }

    private var communityAndSoundtracks: some View {
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            MusicSectionTitle(title: Localized.string("More ways in"))
            HStack(spacing: MusicSpace.xs) {
                Button(Localized.string("Community picks")) { model.choose(tab: .charts); model.choose(type: .songs) }.musicButton(.secondary, size: .regular).atlas("control.music.exploreCommunity")
                Button(Localized.string("Soundtracks")) { hub.open(.genre(MusicBrowseGenre(id: "search:film soundtracks", name: Localized.string("Soundtracks")))) }.musicButton(.secondary, size: .regular).atlas("control.music.exploreSoundtracks")
            }
            Text(Localized.string("Community picks come from ListenBrainz listeners and lean towards enthusiasts.")).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
        }
    }
}

struct ExploreBrowseTab: View {
    let hub: MusicHub
    @State private var categories: [MusicCategory]?
    @State private var failed = false

    var body: some View {
        Group {
            if let categories, !categories.isEmpty {
                MusicCategoryGrid(categories: categories, owner: "explore.browse") { c in
                    if case .genre(var g) = c.target { if g.thumbnails.isEmpty { g.thumbnails = c.thumbnails }; hub.open(.genre(g)) }
                    else if case .search(let q) = c.target { hub.open(.genre(MusicBrowseGenre(id: "search:" + q, name: c.name, thumbnails: c.thumbnails, stableName: c.stableName))) }
                }
            } else if failed {
                MusicErrorState(title: Localized.string("Genres and moods did not load"), retryTitle: Localized.string("Try again")) { Task { await load() } }
            } else {
                VStack(spacing: MusicSpace.xs) { ForEach(0..<4, id: \.self) { _ in MusicSkeletonBlock(width: nil, height: 56) } }
            }
        }
        .task(id: hub.registry.activeMetadata?.id) { await load() }
    }

    private func load() async {
        failed = false
        guard let source = hub.registry.activeMetadata, !hub.gated else { failed = true; return }
        var found: [MusicCategory] = []
        if let yt = source as? YouTubeMusicFullProvider, let moods = try? await yt.moodSections() {
            for sec in moods { let kind = MusicCategoryCatalogue.kind(forSection: sec.title); for t in sec.tiles { found.append(MusicCategory(name: t.title, kind: kind, target: .genre(MusicBrowseGenre(id: t.params, name: t.title)))) } }
        } else if let genres = try? await source.genres() {
            found = genres.map { MusicCategory(name: $0.name, kind: .genre, target: .genre($0), thumbnails: $0.thumbnails) }
        }
        found = MusicCategory.unique(found)
        if found.isEmpty { failed = true } else { categories = found }
    }
}

struct ExploreWorldwideTab: View {
    @Bindable var model: ExploreModel
    @State private var query = ""

    private var codes: [String] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = MusicDiscoveryRegion.supported.map(\.code)
        let named = q.isEmpty ? all : all.filter { MusicDiscoveryRegion.name($0).lowercased().contains(q) }
        let pinned = Set(model.pins.regions)
        return named.sorted { (pinned.contains($0) ? 0 : 1, MusicDiscoveryRegion.name($0)) < (pinned.contains($1) ? 0 : 1, MusicDiscoveryRegion.name($1)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.sm) {
            TextField(Localized.string("Search countries"), text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 320).atlas("control.music.exploreCountrySearch")
            Text(Localized.string("A country opens its chart when a source that is on has one; otherwise it says so.")).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
            LazyVGrid(columns: MusicLayout.gridColumns, alignment: .leading, spacing: MusicSpace.xs) {
                ForEach(codes, id: \.self) { code in
                    HStack {
                        Button { model.choose(region: code); model.choose(tab: .charts) } label: {
                            Text(verbatim: MusicDiscoveryRegion.name(code)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).atlas("control.music.exploreWorldwideCountry")
                        Button { model.togglePin(region: code) } label: { Image(systemName: model.pins.regions.contains(code) ? "pin.fill" : "pin") }
                            .buttonStyle(.plain).foregroundStyle(ColorTokens.textSecondary).atlas("control.music.explorePinRegion").accessibilityLabel(Localized.string("Pin %@", MusicDiscoveryRegion.name(code)))
                    }.padding(MusicSpace.xs).background(RoundedRectangle(cornerRadius: MusicCorner.control).fill(ColorTokens.surface))
                }
            }
        }
    }
}
