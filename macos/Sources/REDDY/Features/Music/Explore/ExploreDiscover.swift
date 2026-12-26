import SwiftUI

/// Discover: an overview made of short shelves, one per registered section (`DiscoverRegistry`), each there only when it is built and a source that is on can fill it. A page of previews: every thing once, nothing a
/// full table. Discover is worldwide: it has no country and no language of its own.
struct ExploreDiscoverTab: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    /// A country's own page: its songs, releases, albums and artists (the same shelves, for that place).
    var countryPage = false
    @State private var showAll: Set<String> = []
    @State private var othersOpen = false
    @Environment(\.exploreLayout) private var layout

    /// The sections of a country's page, in their fixed order.
    private static let countrySections = ["topSongsWorldwide", "newReleases", "topAlbumsWorldwide", "popularArtists"]

    var body: some View {
        // Lazy: a section below the fold is not built, and does not ask for its answer, until it is scrolled near.
        LazyVStack(alignment: .leading, spacing: layout.sectionSpacing) {
            ForEach(countryPage ? Self.countrySections : model.visibleShelves, id: \.self) { id in
                if let deferred = Self.deferred(id) {
                    VStack(alignment: .leading, spacing: 0) { Color.clear.frame(height: 1).onAppear { model.ensureLoaded(deferred) }; section(id) }
                } else { section(id) }
            }
            if countryPage { otherCharts }
        }
        .onAppear { model.reloadDiscoverIfNeeded() }
    }

    /// The sections that ask for their answers only when they come into view.
    private static func deferred(_ id: String) -> ExploreModel.DeferredShelf? {
        switch id { case "topAlbumsWorldwide", "popularArtists": .asides; case "exploreByGenre", "moodsAndActivities": .categories; case "communityFavorites": .community; default: nil }
    }

    /// A section's title: its registered name; on a country's page, the name of the chart for that place.
    private func title(_ id: String, type: ExploreChartType? = nil) -> String {
        guard countryPage, let type else { return DiscoverRegistry.descriptor(id)?.title ?? id }
        return ExploreTitles.chartName(type: type, region: model.selection.region)
    }

    private func showAll(_ id: String) -> (() -> Void)? {
        guard !countryPage, let d = DiscoverRegistry.descriptor(id)?.destination else { return nil }
        return { model.navigate(d) }
    }

    @ViewBuilder private func section(_ id: String) -> some View {
        let state = model.sectionState(id)
        switch id {
        case "emergingArtists": ExploreEmergingShelf(model: model, hub: hub, state: state)
        case "independentMusic": ExploreCollectionPreviewShelf(model: model, hub: hub, shelf: .independent, state: state)
        case "featuredCollections", "featuredPlaylists", "moreCollections": ExploreCollectionsShelf(model: model, shelf: ExploreCollectionShelf.allCases.first { $0.sectionID == id } ?? .featured, state: state)
        case "chartsAroundTheWorld": featured
        case "topSongsWorldwide": topSongs(state)
        case "trendingNow": trending(state)
        case "newReleases": ExploreReleasesShelf(model: model, hub: hub, showAll: $showAll)
        case "exploreByLanguage": languages
        case "topAlbumsWorldwide": ranked(model.albums, type: .albums, id: id, state: state)
        case "popularArtists": ranked(model.artists, type: .artists, id: id, state: state)
        case "exploreByGenre": genres(state)
        case "moodsAndActivities": moods(state)
        case "communityFavorites": community(state)
        case "musicThroughTheYears": years(state)
        case "soundtracksAndScores": specialtyShelf(id: id, hubID: "soundtracks", state: state)
        case "classicalAndTraditional": specialtyShelf(id: id, hubID: "classicalAndTraditional", state: state)
        case "musicCultures": culturesShelf(id: id, state: state)
        default: EmptyView()
        }
    }

    // MARK: specialty shelves

    /// The hub's own sub-hubs as cards (independent of anything the person played).
    @ViewBuilder private func specialtyShelf(id: String, hubID: String, state: DiscoverSectionState) -> some View {
        if let h = ExploreSpecialty.hub(hubID) {
            ExploreShelf(title: title(id), onShowAll: showAll(id), state: state, onRefresh: nil) {
                ExploreCardRow { ForEach(h.subs.compactMap { ExploreSpecialty.hub($0) }) { s in ExploreCategoryCard(title: s.title, subtitle: nil, seed: s.id) { model.push(.specialty(s.id, "")) } } }
            }
        }
    }

    /// Cultures read from the registry (the verified traditions below folk and classical), with no list of names here.
    @ViewBuilder private func culturesShelf(id: String, state: DiscoverSectionState) -> some View {
        let list = ExploreSpecialty.descendants(of: ExploreSpecialty.hub("cultures")?.anchors ?? [], in: model.genreRegistry, depth: 1).prefix(12)
        if !list.isEmpty {
            ExploreShelf(title: title(id), onShowAll: showAll(id), state: state, onRefresh: nil) {
                ExploreCardRow { ForEach(Array(list), id: \.id) { g in ExploreCategoryCard(title: g.name.capitalized, subtitle: nil, seed: g.id) { model.push(.category(ExploreCategoryKind.genre.rawValue, ExploreCategoryCatalog.key(g.name))) } } }
            }
        }
    }

    // MARK: charts around the world

    @ViewBuilder private var featured: some View {
        let charts = countryPage ? model.featuredCharts(onlyChosenPlace: true) : model.countryCharts
        if !charts.isEmpty {
            ExploreShelf(title: title("chartsAroundTheWorld"), onShowAll: showAll("chartsAroundTheWorld"), state: .content) {
                ExploreCardRow { ForEach(countryPage ? charts : Array(charts.prefix(10))) { c in ExploreChartCard(chart: c) { if countryPage { model.open(c) } else { model.navigate(.countryCharts(c.region)) } } } }
            }
        }
    }

    /// A country's other sources: the charts other sources have for the place, folded away so the same chart is not shown three times. Each opens as its own chart.
    @ViewBuilder private var otherCharts: some View {
        let shown = model.preview.result?.primary?.providerID
        let others = model.featuredCharts(onlyChosenPlace: true).filter { $0.provider != shown }
        if !others.isEmpty {
            DisclosureGroup(isExpanded: $othersOpen) {
                ExploreCardRow { ForEach(others) { c in ExploreChartCard(chart: c) { model.open(c) } } }.padding(.top, MusicSpace.sm)
            } label: { Text(Localized.string("Other available charts")).font(Typography.bodyMedium).foregroundStyle(ColorTokens.accentText) }
        }
    }

    // MARK: top songs, and what is trending

    /// The songs chart of the place Discover is for (the world; on a country's page, that country), one source at a time: the source menu replaces the list.
    @ViewBuilder private func topSongs(_ state: DiscoverSectionState) -> some View {
        let list = model.preview.result?.primary
        ExploreShelf(title: title("topSongsWorldwide", type: .songs), onShowAll: showAllSongs(list), showAllTitle: list.map { Localized.string("Show all %lld", $0.count) },
                     // with no list, its own message says why this place has none and offers others
                     state: state == .empty ? .content : state.shelfBody, onRefresh: { model.refresh(section: "topSongsWorldwide") }) {
            ExploreRankedPreview(model: model, hub: hub, state: model.preview, id: "preview-top", title: title("topSongsWorldwide", type: .songs), picksSource: true, showsAllAction: false, showsHeader: false)
        }
    }

    private func showAllSongs(_ list: ExploreRankedList<MusicBrowseItem>?) -> (() -> Void)? {
        guard let list, list.count > 5 else { return nil }
        if countryPage { return { model.choose(tab: .charts) } }
        return { model.navigate(.globalCharts(.songs)) }
    }

    /// Only a source that defines trending itself feeds this section; a popularity chart is never called trending.
    @ViewBuilder private func trending(_ state: DiscoverSectionState) -> some View {
        let list = model.independent.result?.primary
        ExploreShelf(title: title("trendingNow"), onShowAll: showAll("trendingNow"), state: state.shelfBody, onRefresh: { model.refresh(section: "trendingNow") }) {
            ExploreRankedPreview(model: model, hub: hub, state: model.independent, id: "preview-trending", title: title("trendingNow"), picksSource: false, showsAllAction: false, showsHeader: false)
        }
    }

    // MARK: languages

    @ViewBuilder private var languages: some View {
        let tiles = model.languageTiles
        if !tiles.isEmpty {
            ExploreShelf(title: title("exploreByLanguage"), onShowAll: showAll("exploreByLanguage"), state: .content) {
                ExploreCardRow {
                    ForEach(tiles, id: \.rawValue) { l in
                        ExploreCategoryCard(title: ExploreTabs.nativeName(l) ?? l.displayName, subtitle: ExploreTabs.nativeAndEnglishBelow(l), seed: l.rawValue, action: { model.navigate(.language(l.rawValue)) }, kind: .language)
                    }
                }
            }
        }
    }

    // MARK: albums and artists

    @ViewBuilder private func ranked(_ state: ExploreChartState, type: ExploreChartType, id: String, state section: DiscoverSectionState) -> some View {
        let list = state.result?.primary
        if section != .unavailable, !(section == .content && (list?.rows.isEmpty ?? true)) {
            ExploreShelf(title: title(id, type: type), onShowAll: countryPage ? { model.openCharts(type: type) } : showAll(id), state: section.shelfBody, onRefresh: { model.refresh(section: id) }) {
                ExploreCardRow {
                    ForEach(list?.preview(12) ?? [], id: \.self) { row in
                        MusicCard(result: row.item, queue: [], hub: hub)
                            .overlay(alignment: .topLeading) { ExploreRankBadge(rank: row.rank) }
                    }
                }
            }
        }
    }

    // MARK: genres, moods and activities

    @ViewBuilder private func genres(_ state: DiscoverSectionState) -> some View {
        let genres = Array(model.topChartGenres.prefix(10))
        let fromSource = genres.isEmpty ? Array((model.categories ?? []).filter { $0.kind == .genre }.prefix(10)) : []
        if !genres.isEmpty || !fromSource.isEmpty || state == .loading {
            ExploreShelf(title: title("exploreByGenre"), onShowAll: showAll("exploreByGenre"), state: state.shelfBody, onRefresh: { model.refresh(section: "exploreByGenre") }) {
                ExploreCardRow {
                    ForEach(genres) { g in ExploreCategoryCard(title: g.name, subtitle: nil, seed: g.id) { model.openCategory(.genre, name: g.name) { model.push(.genre(g.id)) } } }
                    ForEach(fromSource) { c in ExploreCategoryCard(title: c.name, subtitle: nil, seed: c.id, action: { model.openCategory(.genre, name: c.name) { ExploreTabs.openCategory(c, hub: hub) } }, category: c) }
                }
            }
        }
    }

    @ViewBuilder private func moods(_ state: DiscoverSectionState) -> some View {
        let moods = Array((model.categories ?? []).filter { $0.kind == .mood }.prefix(10)) + Array(MusicExploreView.activities.prefix(4))
        if !moods.isEmpty {
            ExploreShelf(title: title("moodsAndActivities"), onShowAll: showAll("moodsAndActivities"), state: state.shelfBody, onRefresh: { model.refresh(section: "moodsAndActivities") }) {
                ExploreCardRow { ForEach(moods) { m in ExploreCategoryCard(title: m.name, subtitle: nil, seed: m.id, action: { model.openCategory(m.kind == .mood ? .mood : .activity, name: m.name) { ExploreTabs.openCategory(m, hub: hub) } }, category: m) } }
            }
        }
    }

    // MARK: music through the years

    /// The decades some source gave collections for (newest first); each opens the same decade page Browse opens.
    @ViewBuilder private func years(_ state: DiscoverSectionState) -> some View {
        if !ExploreCategoryCatalog.categories(.decade, in: model.collections, earliestDecade: model.eraStart).isEmpty {
            ExploreShelf(title: title("musicThroughTheYears"), onShowAll: showAll("musicThroughTheYears"), state: state.shelfBody, onRefresh: { model.loadCollections(force: true) }) {
                ExploreCategoryShelf(model: model, kind: .decade)
            }
            .onAppear { model.loadEraRange() }
        }
    }

    // MARK: community

    @ViewBuilder private func community(_ state: DiscoverSectionState) -> some View {
        let list = model.community.result?.primary
        if state != .unavailable, list != nil || state == .loading || state == .failed {
            ExploreShelf(title: title("communityFavorites"), subtitle: Localized.string("Community picks lean towards enthusiasts."),
                         onShowAll: showAll("communityFavorites"), state: state.shelfBody, onRefresh: { model.refresh(section: "communityFavorites") }) {
                ExploreRankedPreview(model: model, hub: hub, state: model.community, id: "preview-community", title: title("communityFavorites"), picksSource: false, showsAllAction: false, showsHeader: false)
            }
        }
    }
}

extension DiscoverSectionState {
    /// What a shelf should draw for a section state: its own loading, empty and failed rows, or its content (a partial answer is content, still being completed).
    var shelfBody: DiscoverSectionState { self == .partial || self == .idle ? .content : self }

    /// What a shelf that fills itself from a list should draw. With items it shows them. Without, it waits (skeleton) while its section or its first collection is
    /// still coming, says so when the sources failed, and otherwise is not drawn at all: a title with nothing under it is never shown.
    /// `content` is the loading state of the collection the shelf previews: `.some(nil)` when that collection has not been asked for yet.
    static func shelf(hasItems: Bool, section: DiscoverSectionState, content: ExploreModel.CollectionContent?? = nil) -> DiscoverSectionState {
        if hasItems { return .content }
        switch section {
        case .failed: return .failed
        case .unavailable, .empty: return .unavailable
        case .idle, .loading: return .loading
        case .partial, .content:
            // a plain list: the directory answered and holds nothing for this shelf (or is still being completed)
            guard let content else { return section == .partial ? .loading : .unavailable }
            guard let state = content else { return .loading }   // the previewed collection is not asked for yet
            switch state {
            case .loading: return .loading
            case .failed: return .failed
            case .loaded, .none: return .unavailable
            }
        }
    }
}

/// A short ranked list: its title, where it comes from and when, a control to change the source (for the chosen place's own chart), and the first five rows with their covers.
struct ExploreRankedPreview: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let state: ExploreChartState
    let id: String
    let title: String
    var picksSource = false
    var showsAllAction = true
    /// Where "Show all" goes: another page of Explore, or (nil) the Charts tab for the chosen place's own chart.
    var showAllRoute: ExploreRoute?
    var note: String?
    var rows = 5
    /// Replaces where "Show all" goes (a page that shows the full list itself).
    var onShowAll: (() -> Void)?
    /// False inside a Discover shelf, which draws the title, the source line and Show all itself.
    var showsHeader = true

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            if !showsHeader, picksSource, model.availableSources.count > 1 { sourceMenu }
            if showsHeader { HStack(alignment: .firstTextBaseline, spacing: MusicSpace.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    MusicSectionTitle(title: title)
                    if let list = state.result?.primary { sourceLine(list) }
                }
                Spacer(minLength: MusicSpace.sm)
                if showsAllAction, let list = state.result?.primary, list.count > rows {
                    Button { if let onShowAll { onShowAll() } else if let showAllRoute { model.push(showAllRoute) } else { model.choose(tab: .charts) } } label: { HStack(spacing: 4) { Text(Localized.string("Show all %lld", list.count)); Image(systemName: "chevron.forward").font(.caption2) } }
                        .buttonStyle(.plain).foregroundStyle(ColorTokens.accentText).atlas("control.music.exploreShowAll")
                }
            } }
            content
            if let note { Text(verbatim: note).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary) }
        }
    }

    /// Where the list is from and when; for the chosen place's own chart, a small control beside it changes the source (the new source replaces this list, never adds another).
    /// The source control's face: the source the list now comes from ("From Apple Music ⌄"), so the line is never a bare word with nothing after it.
    private var sourceLabel: some View {
        let id = state.result?.primary?.providerID
        let name = id.map { model.capabilities.capability($0)?.name ?? $0 }
        return HStack(spacing: 3) {
            Text(verbatim: name.map { Localized.string("From %@", $0) } ?? Localized.string("Choose source"))
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
        }
        .font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
    }

    /// The source control on its own: the new source replaces this list, never adds another.
    @ViewBuilder private var sourceMenu: some View {
        Menu {
            Button(Localized.string("Automatic")) { model.choose(provider: nil) }.atlas("control.music.exploreSourceOption")
            ForEach(model.availableSources, id: \.providerID) { s in Button(s.name) { model.choose(provider: s.providerID) }.atlas("control.music.exploreSourceOption") }
        } label: { sourceLabel }
            .exploreDropdown().accessibilityLabel(Localized.string("Change source")).atlas("control.music.exploreSourcePicker")
    }

    @ViewBuilder private func sourceLine(_ list: ExploreRankedList<MusicBrowseItem>) -> some View {
        let name = model.capabilities.capability(list.providerID)?.name ?? list.providerID
        let sources = model.availableSources
        HStack(spacing: 4) {
            if picksSource, sources.count > 1 {
                Menu {
                    Button(Localized.string("Automatic")) { model.choose(provider: nil) }.atlas("control.music.exploreSourceOption")
                    ForEach(sources, id: \.providerID) { s in Button(s.name) { model.choose(provider: s.providerID) }.atlas("control.music.exploreSourceOption") }
                } label: { sourceLabel }
                    .exploreDropdown().foregroundStyle(ColorTokens.textSecondary)
                    .help(ExploreTitles.attribution(name, asOf: list.asOf))
                    .accessibilityLabel(Localized.string("Change source")).atlas("control.music.exploreSourcePicker")
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let list = state.result?.primary {
            let pool = list.preview(MusicAvailabilityPolicy.candidatePool(forVisible: rows))
            let songs: [MusicTrack] = pool.compactMap { if case .track(let t) = $0.item { t } else { nil } }
            if !songs.isEmpty {
                MusicChartSongs(hub: hub, tracks: songs, chartID: "explore:" + id + ":" + list.providerID, numbered: list.hiddenByFilters == 0, showsAlbum: false,
                                sourceRanks: Dictionary(pool.map { (ExploreItemKey.key($0.item), $0.rank) }, uniquingKeysWith: { a, _ in a }), capacity: rows)
                    .environment(\.musicRowRankWithArtwork, true)
            } else {
                LazyVGrid(columns: MusicLayout.gridColumns, alignment: .leading, spacing: MusicSpace.md) { ForEach(list.preview(rows), id: \.self) { MusicCard(result: $0.item, queue: [], hub: hub) } }
            }
        } else if let r = state.result, let reason = r.noData, !state.isLoading {
            VStack(alignment: .leading, spacing: MusicSpace.xs) {
                Text(verbatim: ExploreTitles.message(for: reason, selection: model.selection)).font(Typography.body).foregroundStyle(ColorTokens.textSecondary)
                MusicChipFlow(spacing: MusicSpace.xs) { ForEach(r.alternatives, id: \.self) { alt in Button(ExploreTitles.title(for: alt)) { model.apply(alt) }.musicButton(.secondary, size: .compact).atlas("control.music.exploreAlternative") } }
            }
        } else {
            VStack(alignment: .leading, spacing: MusicSpace.xs) { ForEach(0..<rows, id: \.self) { _ in MusicSkeletonBlock(width: nil, height: 44) } }
        }
    }
}
