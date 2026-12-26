import SwiftUI

// Featured Collections (Section 1.2): the Discover shelf, the directory with its nested facet pages, and the one Collection Detail every screen opens. A collection is read through `ExploreModel` (one
// repository); these views never fetch and never copy a collection.

/// Which part of the directory is shown: everything, one kind of content, or one category. Only facets a source really fills are offered.
enum ExploreCollectionFacet: Hashable, Sendable {
    case overview, contentType(DiscoveryContentType), category(ExploreCollectionCategory)

    var key: String { switch self { case .overview: "overview"; case .contentType(let t): "type:" + t.rawValue; case .category(let c): "category:" + c.rawValue } }
    init(key: String) {
        if key.hasPrefix("type:"), let t = DiscoveryContentType(rawValue: String(key.dropFirst(5))) { self = .contentType(t) }
        else if key.hasPrefix("category:"), let c = ExploreCollectionCategory(rawValue: String(key.dropFirst(9))) { self = .category(c) }
        else { self = .overview }
    }

    var title: String {
        switch self {
        case .overview: Localized.string("Overview")
        case .contentType(let t): ExploreCollectionFacet.name(of: t)
        case .category(let c): ExploreCollectionFacet.name(of: c)
        }
    }
    static func name(of t: DiscoveryContentType) -> String {
        switch t { case .songs: Localized.string("Songs"); case .albums: Localized.string("Albums"); case .artists: Localized.string("Artists"); case .playlists: Localized.string("Playlists"); default: t.rawValue.capitalized }
    }
    static func name(of c: ExploreCollectionCategory) -> String {
        switch c {
        case .editorial: Localized.string("Editorial")
        case .popular: Localized.string("Popular playlists")
        case .trending: Localized.string("Trending")
        case .releasedByDate: Localized.string("Released")
        case .newAlbums: Localized.string("New albums")
        case .newSingles: Localized.string("New singles")
        case .newEPs: Localized.string("New EPs")
        case .newSoundtracks: Localized.string("New soundtracks")
        case .upcoming: Localized.string("Upcoming releases")
        case .fromArtists: Localized.string("From artists")
        case .countries: Localized.string("Countries")
        case .reissues: Localized.string("Reissues and editions")
        case .topArtists: Localized.string("Top artists")
        case .mostListened: Localized.string("Most listened")
        case .onTheCharts: Localized.string("On the charts")
        case .emerging: Localized.string("Emerging")
        case .themed: Localized.string("Themed mixes")
        case .genres: Localized.string("Genres")
        case .languages: Localized.string("Languages")
        case .moods: Localized.string("Moods")
        case .activities: Localized.string("Activities")
        case .eras: Localized.string("Eras")
        case .cultures: Localized.string("Music cultures")
        case .soundtracks: Localized.string("Soundtracks")
        case .classicalTraditional: Localized.string("Classical and traditional")
        case .independent: Localized.string("Independent music")
        case .seasonal: Localized.string("Seasonal and special")
        }
    }

    /// The facets some collection fills, in a fixed order: Overview, the content types, the categories.
    static func available(in all: [ExploreCollection]) -> [ExploreCollectionFacet] {
        // a content type is a facet only when the shelf holds more than one kind
        let types = ExploreCollectionCatalog.populatedContentTypes(all)
        return [.overview] + (types.count > 1 ? types.map { .contentType($0) } : []) + ExploreCollectionCatalog.populatedCategories(all).map { .category($0) }
    }
    var filter: ExploreCollectionCatalog.Filter {
        switch self { case .overview: .init(); case .contentType(let t): .init(contentType: t); case .category(let c): .init(category: c) }
    }
}

extension ExploreCollection {
    /// The card's cover: the source's picture when it gave one, else the designed fallback.
    var coverCategory: MusicCategory {
        MusicCategory(name: title, kind: .genre, target: .search(title), language: nil, thumbnails: artworkURL.map { [MusicThumbnail(url: $0, width: 500, height: 500)] } ?? [], stableName: id.raw)
    }
}

struct ExploreCollectionCard: View {
    let collection: ExploreCollection
    var width: CGFloat? = 190
    /// Names the card's category (Genres, Moods…) under its title. Only where cards of different categories are mixed; a shelf or a page of one category, or a
    /// shelf whose titles already say what they are, would repeat the same word under every card.
    var showsCategory = false
    let open: () -> Void
    var body: some View {
        if case .language(let raw)? = collection.tile, let l = MusicLanguage(rawValue: raw) {
            ExploreCategoryCard(title: ExploreTabs.nativeName(l) ?? l.displayName, subtitle: ExploreTabs.nativeAndEnglishBelow(l), seed: raw, action: open, width: width, kind: .language)
        } else if case .country? = collection.tile {
            ExploreCategoryCard(title: collection.title, subtitle: nil, seed: collection.id.raw, action: open, width: width)
        } else { cover }
    }

    private var cover: some View {
        ExploreCategoryCard(title: collection.title, subtitle: [showsCategory ? ExploreCollectionFacet.name(of: collection.category) : nil, collection.evidence == .titleMatch ? Localized.string("name match") : nil].compactMap { $0 }.joined(separator: " · "), seed: collection.id.raw, action: open, width: width, category: collection.coverCategory)
    }
}

// MARK: Discover shelf

struct ExploreCollectionsShelf: View {
    @Bindable var model: ExploreModel
    let shelf: ExploreCollectionShelf
    let state: DiscoverSectionState
    var body: some View {
        let list = model.collections(in: shelf)
        ExploreShelf(title: DiscoverRegistry.descriptor(shelf.sectionID)?.title ?? "", onShowAll: { model.navigate(.collectionDirectory(shelf, ExploreCollectionFacet.overview.key)) }, state: DiscoverSectionState.shelf(hasItems: !list.isEmpty, section: state), onRefresh: { model.refresh(section: shelf.sectionID) }) {
            ExploreCardRow { ForEach(list.prefix(10)) { c in ExploreCollectionCard(collection: c) { model.navigate(.collection(c.id.raw)) } } }
        }
        .onAppear { model.loadCollections() }
    }
}

// MARK: directory

struct ExploreCollectionsDirectory: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let shelf: ExploreCollectionShelf
    let facetKey: String
    @State private var facet: ExploreCollectionFacet
    @State private var provider: String?
    @State private var period: String?
    @State private var releaseType: String?
    @State private var dateWindow: String?
    @State private var genre: String?
    @State private var sort: ExploreCollectionCatalog.Sort = .featured
    @State private var query = ""

    init(model: ExploreModel, hub: MusicHub, shelf: ExploreCollectionShelf, facetKey: String) {
        self.model = model; self.hub = hub; self.shelf = shelf; self.facetKey = facetKey
        // a directory opened from a card or Show all starts where it says; one returned to by Back starts where it was left
        let kept = model.directoryViews[shelf]
        let start = (facetKey == ExploreCollectionFacet.overview.key ? kept?.facet : nil) ?? ExploreCollectionFacet(key: facetKey)
        _facet = State(initialValue: start); _provider = State(initialValue: kept?.provider); _period = State(initialValue: kept?.period); _releaseType = State(initialValue: kept?.releaseType); _dateWindow = State(initialValue: kept?.dateWindow); _genre = State(initialValue: kept?.genre); _sort = State(initialValue: kept?.sort ?? .featured); _query = State(initialValue: kept?.query ?? "")
    }

    private func sortName(_ s: ExploreCollectionCatalog.Sort) -> String {
        switch s { case .featured: Localized.string("Featured"); case .title: Localized.string("Title"); case .recentlyUpdated: Localized.string("Recently updated") }
    }

    var body: some View {
        let all = model.collections(in: shelf)
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            if all.isEmpty {
                switch model.collectionsDirectory {
                case .failed: ExploreCollectionsMessage(text: Localized.string("Collections could not be loaded."), retry: { model.loadCollections(force: true) })
                case .loading, .idle: ExploreShelfSkeleton()
                default: ExploreCollectionsMessage(text: Localized.string("No source has collections here right now."), retry: { model.loadCollections(force: true) })
                }
            } else {
                MusicChipFlow(spacing: MusicSpace.sm) {
                    ForEach(ExploreCollectionFacet.available(in: all), id: \.self) { f in ExplorePill(title: f.title, active: f == facet, opensMenu: false) { facet = f } }
                }
                MusicChipFlow(spacing: MusicSpace.sm) {
                    ExploreSearchField(prompt: Localized.string("Search collections"), text: $query).frame(maxWidth: 260)
                    let providers = ExploreCollectionCatalog.providers(all)
                    if providers.count > 1 {
                        Menu {
                            Button(Localized.string("All sources")) { provider = nil }.atlas("control.music.exploreCollectionProvider")
                            ForEach(providers, id: \.id) { p in Button(p.name) { provider = p.id }.atlas("control.music.exploreCollectionProvider") }
                        } label: { ExploreDropdownLabel(title: providers.first { $0.id == provider }?.name ?? Localized.string("All sources"), active: provider != nil) }
                            .exploreDropdown().atlas("control.music.exploreCollectionProvider")
                    }
                    filterMenu(Localized.string("Type"), ExploreCollectionCatalog.populatedReleaseTypes(all).map { ($0, Self.typeName($0)) }, $releaseType)
                    filterMenu(Localized.string("Date"), ExploreCollectionCatalog.populatedDateWindows(all).map { ($0, Self.windowName($0)) }, $dateWindow)
                    filterMenu(Localized.string("Genre"), ExploreCollectionCatalog.populatedGenres(all).map { ($0, $0) }, $genre)
                    filterMenu(Localized.string("Period"), ExploreCollectionCatalog.populatedPeriods(all).map { k in (k, ExploreLiveCollectionLoader.listenBrainzPeriods.first { $0.0 == k }?.1 ?? k) }, $period)
                    // a sort is offered only when it changes something: "Recently updated" only when some collection has a date from its source
                    let sorts = ExploreCollectionCatalog.Sort.allCases.filter { $0 != .recentlyUpdated || all.contains { $0.updatedAt != nil } }
                    if sorts.count > 1 && all.count > 2 {
                        Menu {
                            ForEach(sorts, id: \.self) { s in Button(sortName(s)) { sort = s }.atlas("control.music.exploreCollectionSort") }
                        } label: { ExploreDropdownLabel(title: Localized.string("Sort: %@", sortName(sort))) }.exploreDropdown().atlas("control.music.exploreCollectionSort")
                    }
                }
                var f = facet.filter
                let _ = { f.providerID = provider; f.period = period; f.releaseType = releaseType; f.dateWindow = dateWindow; f.genre = genre; f.query = query; f.sort = sort }()
                let shown = ExploreCollectionCatalog.apply(f, to: all)
                if shown.isEmpty { Text(Localized.string("No collections match.")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) }
                else if facet == .overview && query.isEmpty && provider == nil && period == nil && releaseType == nil && dateWindow == nil && genre == nil { overview(all) }
                else { grid(shown) }
            }
        }
        .onAppear { model.loadCollections() }
        .onChange(of: facet) { _, _ in remember() }.onChange(of: provider) { _, _ in remember() }.onChange(of: sort) { _, _ in remember() }.onChange(of: query) { _, _ in remember() }
        .onChange(of: period) { _, _ in remember() }.onChange(of: releaseType) { _, _ in remember() }.onChange(of: dateWindow) { _, _ in remember() }.onChange(of: genre) { _, _ in remember() }
    }

    private func remember() { model.directoryViews[shelf] = .init(facet: facet, provider: provider, period: period, releaseType: releaseType, dateWindow: dateWindow, genre: genre, sort: sort, query: query) }

    /// A filter that appears only when some collection has a value for it; "All" clears it.
    @ViewBuilder private func filterMenu(_ title: String, _ options: [(key: String, name: String)], _ selection: Binding<String?>) -> some View {
        if options.count > 1 {
            Menu {
                Button(Localized.string("All")) { selection.wrappedValue = nil }.atlas("control.music.exploreCollectionFilter")
                ForEach(options, id: \.key) { o in Button(o.name) { selection.wrappedValue = o.key }.atlas("control.music.exploreCollectionFilter") }
            } label: { ExploreDropdownLabel(title: options.first { $0.key == selection.wrappedValue }?.name ?? title, active: selection.wrappedValue != nil) }
                .exploreDropdown().atlas("control.music.exploreCollectionFilter")
        }
    }

    static func typeName(_ key: String) -> String { switch key { case "album": Localized.string("Albums"); case "single": Localized.string("Singles"); case "ep": Localized.string("EPs"); default: key.capitalized } }
    static func windowName(_ key: String) -> String {
        switch key {
        case "today": Localized.string("Today"); case "week": Localized.string("This week"); case "month": Localized.string("This month")
        case "coming-week": Localized.string("Coming this week"); case "coming-next-week": Localized.string("Coming next week"); case "coming-month": Localized.string("Coming this month")
        case "coming-next-month": Localized.string("Coming next month"); case "coming-later": Localized.string("Announced for later"); default: key
        }
    }

    /// Overview: one shelf per category, so a person sees what each holds; the facets open each in full.
    private func overview(_ all: [ExploreCollection]) -> some View {
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            ForEach(ExploreCollectionCatalog.populatedCategories(all), id: \.self) { cat in
                let inCat = all.filter { $0.category == cat }
                ExploreShelf(title: ExploreCollectionFacet.name(of: cat), onShowAll: inCat.count > 6 ? { facet = .category(cat) } : nil) {
                    ExploreCardRow { ForEach(inCat.prefix(10)) { c in ExploreCollectionCard(collection: c) { model.navigate(.collection(c.id.raw)) } } }
                }
            }
        }
    }

    private func grid(_ list: [ExploreCollection]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 260), spacing: MusicSpace.md)], alignment: .leading, spacing: MusicSpace.md) {
            ForEach(list) { c in ExploreCollectionCard(collection: c, width: nil, showsCategory: { if case .category = facet { false } else { true } }()) { model.navigate(.collection(c.id.raw)) } }
        }
    }
}

struct ExploreCollectionsMessage: View {
    let text: String
    let retry: () -> Void
    var body: some View {
        HStack(spacing: MusicSpace.sm) {
            Text(verbatim: text).font(Typography.body).foregroundStyle(ColorTokens.textSecondary)
            Button(Localized.string("Try again"), action: retry).musicButton(.secondary, size: .compact).atlas("control.music.exploreShelfRetry")
        }
    }
}

// MARK: detail

struct ExploreCollectionDetail: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let id: ExploreCollectionID
    enum Order: CaseIterable { case source, title }
    @State private var query = ""
    @State private var type: DiscoveryContentType?
    @State private var order: Order = .source
    @State private var playableOnly = false

    private func matches(_ item: MusicBrowseItem, _ q: String) -> Bool {
        guard !q.isEmpty else { return true }
        func has(_ s: String) -> Bool { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).contains(q) }
        switch item {
        case .track(let t): return has(t.title) || t.artists.contains { has($0.name) }
        case .album(let a): return has(a.title) || a.artists.contains { has($0.name) }
        case .artist(let a): return has(a.name)
        case .playlist(let p): return has(p.name)
        }
    }
    /// Playable: not an item known to have failed (a song that failed to play is unavailable now; a recording not tried yet is assumed playable). Albums and playlists open pages, so they are not hidden.
    /// "Artist · Single · 2026-11-27 · 1,204 listens": who, what kind, the date the source gives, and the play count when the list is a count.
    static func albumLine(_ a: MusicAlbum) -> String {
        [MusicHeroText.cardCredit(a.artists), a.albumType?.isEmpty == false ? a.albumType : nil, a.releaseDate, a.listens.map { Localized.plural($0, one: "%@ listen", other: "%@ listens") }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func isPlayable(_ item: MusicBrowseItem) -> Bool { if case .track(let t) = item { hub.player.failureReason(for: t.uid) == nil } else { true } }
    private func kind(_ item: MusicBrowseItem) -> DiscoveryContentType { switch item { case .track: .songs; case .album: .albums; case .artist: .artists; case .playlist: .playlists } }
    private func title(_ item: MusicBrowseItem) -> String { switch item { case .track(let t): t.title; case .album(let a): a.title; case .artist(let a): a.name; case .playlist(let p): p.name } }

    var body: some View {
        if let c = model.collection(id) {
            let content = model.collectionContent[id]
            VStack(alignment: .leading, spacing: MusicSpace.lg) {
                header(c, items: { if case .loaded(let i, _)? = content { i } else { [] } }())
                switch content {
                case .loaded(let items, let at)?: loaded(c, items, at)
                case .failed?: ExploreCollectionsMessage(text: Localized.string("This collection could not be loaded."), retry: { model.loadContent(of: id, force: true) })
                case .none?: Text(Localized.string("This collection has nothing in it right now.")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary)
                default: ExploreShelfSkeleton()
                }
                related(c)
            }
            .onAppear { model.loadContent(of: id) }
        } else {
            switch model.collectionsDirectory {
            case .idle, .loading: ExploreShelfSkeleton().onAppear { model.loadCollections() }
            default: ExploreCollectionsMessage(text: Localized.string("This collection is not available any more."), retry: { model.loadCollections(force: true) })
            }
        }
    }

    private func header(_ c: ExploreCollection, items: [MusicBrowseItem]) -> some View {
        let actions = ExploreCollectionCatalog.actions(for: c, items: items)
        let tracks = ExploreCollectionCatalog.tracks(items)
        return HStack(alignment: .top, spacing: MusicSpace.lg) {
            ExploreCollectionCard(collection: c, width: 220) {}.allowsHitTesting(false).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: MusicSpace.sm) {
                Text(verbatim: c.title).font(Typography.title)
                if let s = c.summary { Text(verbatim: s).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) }
                Text(verbatim: [ExploreCollectionFacet.name(of: c.category), c.updatedAt.map { Localized.string("Updated %@", $0.formatted(date: .abbreviated, time: .omitted)) }, countLine(items)].compactMap { $0 }.joined(separator: " · "))
                    .font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
                    // the source and the time it was read are kept for whoever asks (hover, VoiceOver), not printed under the title
                    .help(Localized.string("%1$@ · retrieved %2$@", c.providerName, c.retrievedAt.formatted(.relative(presentation: .named))))
                    .accessibilityLabel([c.providerName, ExploreCollectionFacet.name(of: c.category), countLine(items)].compactMap { $0 }.joined(separator: ", "))
                Text(verbatim: [c.evidence.isCaveat ? c.evidence.label : nil, ExploreCollectionEvidence.languageNote(c.languageRaw)].compactMap { $0 }.joined(separator: " "))
                    .font(Typography.caption).foregroundStyle(ColorTokens.textTertiary)
                HStack(spacing: MusicSpace.sm) {
                    if actions.play { Button(Localized.string("Play")) { hub.play(tracks, at: 0, sourceName: c.title) }.musicButton(.primary).atlas("control.music.exploreCollectionPlay") }
                    if actions.shuffle { Button(Localized.string("Shuffle")) { hub.playShuffled(tracks, sourceName: c.title) }.musicButton(.secondary).atlas("control.music.exploreCollectionShuffle") }
                    if actions.queue {
                        Button(Localized.string("Play next")) { hub.player.playNext(tracks) }.musicButton(.secondary).atlas("control.music.exploreCollectionPlayNext")
                        Button(Localized.string("Add to queue")) { hub.player.enqueue(tracks) }.musicButton(.secondary).atlas("control.music.exploreCollectionQueue")
                    }
                    saveMenu(c, tracks: tracks)
                    if actions.share, let u = c.externalURL.flatMap(URL.init(string:)) { ShareLink(item: u) { Label(Localized.string("Share"), systemImage: "square.and.arrow.up") }.musicButton(.secondary).atlas("control.music.exploreCollectionShare") }
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// "84 recordings · 2 currently unavailable": every recording the source listed is counted; one that failed to play is named, never dropped.
    private func countLine(_ items: [MusicBrowseItem]) -> String? {
        guard !items.isEmpty else { return nil }
        let songs = ExploreCollectionCatalog.tracks(items)
        guard !songs.isEmpty else { return Localized.string("%d items", items.count) }
        let down = songs.filter { hub.player.failureReason(for: $0.uid) != nil }.count
        let total = Localized.plural(songs.count, one: "%@ recording", other: "%@ recordings")
        return down == 0 ? total : total + " · " + Localized.string("%d currently unavailable", down)
    }

    /// Saving: the songs that can be played go into a playlist (new, or one that exists) through the library. Saving the collection itself as a reference needs the library to keep one; see the ledger.
    @ViewBuilder private func saveMenu(_ c: ExploreCollection, tracks: [MusicTrack]) -> some View {
        let playable = tracks.filter { hub.player.failureReason(for: $0.uid) == nil }
        if !playable.isEmpty {
            Menu {
                Button(Localized.string("New playlist from these songs")) { _ = hub.library.createPlaylist(name: c.title, tracks: playable) }.atlas("control.music.exploreCollectionSave")
                if !hub.library.playlists.isEmpty {
                    Divider()
                    ForEach(hub.library.playlists) { p in Button(Localized.string("Add to %@", p.name)) { _ = hub.library.add(playable, to: p.id) }.atlas("control.music.exploreCollectionSave") }
                }
            } label: { Label(Localized.string("Save"), systemImage: "plus") }
                .exploreDropdown().atlas("control.music.exploreCollectionSave")
        }
    }

    @ViewBuilder private func loaded(_ c: ExploreCollection, _ items: [MusicBrowseItem], _ at: Date) -> some View {
        let q = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).trimmingCharacters(in: .whitespaces)
        let kinds = [DiscoveryContentType.songs, .albums, .artists, .playlists].filter { k in items.contains { kind($0) == k } }
        // each entry keeps its place in the source's own list, so a rank survives a search, a sort and two artists with one name
        let entries = items.enumerated().filter { matches($0.element, q) && (type == nil || kind($0.element) == type) && (!playableOnly || isPlayable($0.element)) }
            .sorted { order == .title ? title($0.element).localizedStandardCompare(title($1.element)) == .orderedAscending : $0.offset < $1.offset }
        let shown = entries.map(\.element)
        MusicChipFlow(spacing: MusicSpace.sm) {
            ExploreSearchField(prompt: Localized.string("Search in this collection"), text: $query).frame(maxWidth: 260)
            if kinds.count > 1 {
                ExplorePill(title: Localized.string("All"), active: type == nil, opensMenu: false) { type = nil }
                ForEach(kinds, id: \.self) { k in ExplorePill(title: ExploreCollectionFacet.name(of: k), active: type == k, opensMenu: false) { type = k } }
            }
            if kinds.contains(.songs) { ExplorePill(title: Localized.string("Playable only"), active: playableOnly, opensMenu: false) { playableOnly.toggle() } }
            ExplorePill(title: order == .title ? Localized.string("Title") : Localized.string("Source order"), systemImage: "arrow.up.arrow.down", opensMenu: false) { order = order == .title ? .source : .title }
        }
        if let cap = c.listCap, items.count >= cap { Text(Localized.string("Showing the first %lld; the source has more.", cap)).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary) }
        if shown.isEmpty { Text(Localized.string("Nothing in this collection matches.")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) }
        else if shown.allSatisfy({ kind($0) == .artists }) {
            LazyVStack(spacing: 0) {
                ForEach(entries, id: \.offset) { e in
                    if case .artist(let a) = e.element { ExploreArtistRow(rank: c.isRanked ? e.offset + 1 : nil, artist: a, hub: hub) }
                }
            }
        }
        else if shown.allSatisfy({ kind($0) == .songs }) {
            let tracks = ExploreCollectionCatalog.tracks(shown)
            // the number is the place in the source's own order, kept when the list is searched or sorted
            let all = ExploreCollectionCatalog.tracks(items)
            LazyVStack(spacing: 0) { ForEach(Array(tracks.enumerated()), id: \.element.uid) { i, t in MusicTrackRow(track: t, index: all.firstIndex { $0.uid == t.uid } ?? i, queue: tracks, hub: hub) } }
        } else {
            LazyVGrid(columns: MusicLayout.gridColumns, alignment: .leading, spacing: MusicSpace.md) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, item in
                    if case .album(let a) = item { MusicCard(album: a, hub: hub, subtitle: Self.albumLine(a)) } else { MusicCard(result: item, hub: hub) }
                }
            }
        }
        let assoc = ExploreCollectionCatalog.associated(items)
        if kinds.contains(.albums) == false, !assoc.albums.isEmpty {
            ExploreShelf(title: Localized.string("Albums in this collection")) { ExploreCardRow { ForEach(assoc.albums.prefix(12), id: \.uid) { MusicCard(album: $0, hub: hub) } } }
        }
        if !assoc.artists.isEmpty, kinds != [.artists] {
            ExploreShelf(title: Localized.string("Artists in this collection")) {
                ExploreCardRow { ForEach(assoc.artists.prefix(12), id: \.uid) { MusicCard(artist: $0, hub: hub) } }
            }
        }
    }

    @ViewBuilder private func related(_ c: ExploreCollection) -> some View {
        let list = ExploreCollectionCatalog.related(to: c, in: model.collections(in: c.shelf))
        if !list.isEmpty {
            ExploreShelf(title: Localized.string("Related collections")) { ExploreCardRow { ForEach(list) { r in ExploreCollectionCard(collection: r) { model.navigate(.collection(r.id.raw)) } } } }
        }
    }
}


// MARK: artists (the shared Artist Collection)

extension ExploreModel {
    /// The first collection of a shelf, for a Discover preview of it.
    func firstCollection(in shelf: ExploreCollectionShelf) -> ExploreCollection? { collections(in: shelf).first }
}

/// One artist of an artist collection: its place when the source ranks, its picture and name, and (when the source says) its followers. Opens the existing Artist page.
struct ExploreArtistRow: View {
    let rank: Int?
    let artist: MusicArtist
    let hub: MusicHub
    var body: some View {
        Button { open() } label: {
            HStack(spacing: MusicSpace.md) {
                if let rank { Text(verbatim: "\(rank)").font(Typography.timestamp.monospacedDigit()).foregroundStyle(ColorTokens.textTertiary).frame(width: 28) }
                MusicArtwork(artist.thumbnails, size: 44, corner: 22, subject: artist.id.isEmpty ? .personNamed(artist.name) : .derive(artist))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: artist.name).font(Typography.bodyMedium).lineLimit(1)
                    if let f = artist.followers { Text(verbatim: Localized.plural(f, one: "%@ follower", other: "%@ followers")).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary) }
                    else if let n = artist.listens { Text(verbatim: Localized.plural(n, one: "%@ listen", other: "%@ listens")).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary) }
                }
                Spacer(minLength: MusicSpace.sm)
                Image(systemName: "chevron.forward").font(.caption).foregroundStyle(ColorTokens.textTertiary)
            }
            .padding(.horizontal, MusicSpace.xs).padding(.vertical, 6).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(rank.map { "\($0), \(artist.name)" } ?? artist.name).atlas("control.music.exploreArtistRow")
    }

    private func open() {
        let ref = MusicArtistRef(id: artist.id, name: artist.name, thumbnails: artist.thumbnails)
        hub.openArtist(hub.artist(from: ref, providerID: artist.providerID), role: .singer)
    }
}

/// Discover's preview of the emerging artists: the first artists of the source's own emerging list. Show all opens the directory.
struct ExploreEmergingShelf: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let state: DiscoverSectionState
    var body: some View {
        let first = model.firstCollection(in: .emergingArtists)
        let items: [MusicBrowseItem] = { if let first, case .loaded(let i, _)? = model.collectionContent[first.id] { return i }; return [] }()
        ExploreShelf(title: DiscoverRegistry.descriptor("emergingArtists")?.title ?? "", onShowAll: { model.navigate(.collectionDirectory(.emergingArtists, ExploreCollectionFacet.overview.key)) },
                     state: DiscoverSectionState.shelf(hasItems: !items.isEmpty, section: state, content: first.map { model.collectionContent[$0.id] }), onRefresh: { model.refresh(section: "emergingArtists") }) {
            ExploreCardRow {
                ForEach(Array(items.prefix(12).enumerated()), id: \.offset) { _, item in
                    if case .artist(let a) = item {
                        Button { hub.openArtist(hub.artist(from: MusicArtistRef(id: a.id, name: a.name, thumbnails: a.thumbnails), providerID: a.providerID), role: .singer) } label: {
                            VStack(spacing: MusicSpace.xs) {
                                MusicArtwork(a.thumbnails, size: 120, corner: 60, subject: a.id.isEmpty ? .personNamed(a.name) : .derive(a))
                                Text(verbatim: a.name).font(Typography.bodyMedium).lineLimit(1).frame(width: 130)
                            }
                        }.buttonStyle(.plain).accessibilityLabel(a.name).atlas("control.music.exploreArtistRow")
                    }
                }
            }
        }
        .onAppear { model.loadCollections(); if let first { model.loadContent(of: first.id) } }
        .onChange(of: first?.id) { _, id in if let id { model.loadContent(of: id) } }
    }
}


/// Discover's preview of a collection shelf that shows content (Independent music): the first of its collections that the source itself marks, as cards. Show all opens the directory.
struct ExploreCollectionPreviewShelf: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let shelf: ExploreCollectionShelf
    let state: DiscoverSectionState
    private var pick: ExploreCollection? {
        let all = model.collections(in: shelf)
        return all.first { $0.evidence == .providerEmerging && $0.contentTypes == [.songs] } ?? all.first { $0.contentTypes == [.songs] } ?? all.first
    }
    var body: some View {
        let first = pick
        let items: [MusicBrowseItem] = { if let first, case .loaded(let i, _)? = model.collectionContent[first.id] { return i }; return [] }()
        ExploreShelf(title: DiscoverRegistry.descriptor(shelf.sectionID)?.title ?? "", onShowAll: { model.navigate(.collectionDirectory(shelf, ExploreCollectionFacet.overview.key)) },
                     state: DiscoverSectionState.shelf(hasItems: !items.isEmpty, section: state, content: first.map { model.collectionContent[$0.id] }), onRefresh: { model.refresh(section: shelf.sectionID) }) {
            ExploreCardRow {
                let songs = ExploreCollectionCatalog.tracks(items)
                ForEach(Array(items.prefix(14).enumerated()), id: \.offset) { _, item in MusicCard(result: item, queue: songs, hub: hub) }
            }
        }
        .onAppear { model.loadCollections(); if let first { model.loadContent(of: first.id) } }
        .onChange(of: first?.id) { _, id in if let id { model.loadContent(of: id) } }
    }
}
