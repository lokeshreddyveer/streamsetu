import SwiftUI
import Observation

@MainActor @Observable
final class LibraryModel {
    let kind: ContentKind
    var items: [LibraryItem] = []
    var categories: [CatalogCategory] = []
    var categoryID: String?
    var query = ""
    /// Everything, only favourites, or only what was saved to watch later.
    enum Shelf: String, CaseIterable { case all, favourites, watchLater, unwatched, unwatchedFavourites, thisMonth, newEpisodes }
    var shelf: Shelf = .all
    var sort: VODSort = .recentlyAdded
    /// The Filter sheet's choices (the folder stays in [categoryID]), and the languages and qualities this list really has.
    var filter = LibraryFilter()
    private(set) var filterOptions = LibraryFilterOptions()
    private var optionsKey = ""
    var total = 0
    var loading = false
    private var generation = 0
    private let page = 60

    init(kind: ContentKind) { self.kind = kind }

    /// Kept with the list rather than the screen: the iPad builds the screen again each time it is opened from the sidebar, and the list, its pages and its
    /// place must come back as they were. The inputs the shown list was loaded for, so a screen opened again does not load page one again.
    @ObservationIgnored var loadedKey = ""
    /// Which list is on screen for keeping its place: the folder, search, sort, filter, shelf and playlist, but not the catalogue's version, so a
    /// sync in the background loads the list again without losing where it was.
    @ObservationIgnored var placeKey = ""
    /// Where the grid rested for each of the last few lists (all titles, a folder, a sort, a filter, a shelf), newest last (see `SavedPlace`). Written
    /// when a scroll comes to rest, never while it moves, and not observed. Bounded: a list not seen for a while starts at the top again.
    @ObservationIgnored let placeStore = PlaceStore(limit: 8)
    /// The pages pushed over the list (a title's page, a person); kept so the iPad, which builds the screen again, comes back to the same page.
    var path = NavigationPath()

    /// The place kept for the list on screen, if any.
    var savedPlace: SavedPlace? { placeStore.place(placeKey) }
    /// Folders is the default for the whole list; a folder, a search, a filter or another shelf shows the grid.
    var showsFolders: Bool { viewMode == .folders && categoryID == nil && query.isEmpty && shelf == .all && !filter.isActive }
    /// For the device test driver: the title kept at the top of the list on screen.
    var savedTop: (id: String, loaded: Int)? { savedPlace.map { ($0.id, $0.loaded) } }

    /// Brings back the title that was at the top: loads pages until it is in the list, but never more titles than were loaded when the place was kept
    /// (so the cost is what the person already scrolled through), and stops if the list changes meanwhile. True when the title is there.
    func recover(_ id: String, loaded: Int, _ c: AppContainer, source: UUID?) async -> Bool {
        let key = placeKey
        while !items.contains(where: { $0.id == id }), canLoadMore, items.count < loaded, key == placeKey, !Task.isCancelled {
            let before = items.count
            await loadMore(c, source: source)
            if items.count == before { break }          // nothing came: another load is running or the list ended
        }
        return key == placeKey && items.contains { $0.id == id }
    }
    /// Folder rows or the grid. Kept here, not in the screen: a screen built again started as folder rows for one frame, then turned into the grid,
    /// and that change cleared the place it had just put back.
    var viewMode: FolderViewMode = .folders

    #if STREAMSETU_PERFTEST
    /// The lists on screen, so the device test can open a title the way a tap does.
    static var live: [ContentKind: () -> LibraryModel?] = [:]
    #endif
    /// The banner's titles and the inputs they were picked for.
    var featured: [LibraryItem] = []
    @ObservationIgnored var featuredKey = ""

    var canLoadMore: Bool { items.count < total }

    /// Set when a search found nothing as typed and a corrected spelling did: the words actually searched for.
    var correctedTo: String?
    /// What was understood from a sentence typed in the search box ("Telugu · 2024 · under 2 h"); empty when the search is just a title.
    private(set) var understood: [String] = []
    /// Titles found because of somebody in them, with who ("Cast: Mahesh Babu").
    private(set) var matchNotes: [String: String] = [:]

    /// The last few lists shown before this one (another folder, sort, filter, shelf or search), so going back to one shows it as it was, with its
    /// loaded pages, instead of reading page one again. Keyed by everything the list was loaded for, the catalogue's version included, so a list
    /// kept from before a sync is never shown. Bounded by lists and by titles; not observed.
    private struct Shown { var key: String; var items: [LibraryItem]; var total: Int; var categories: [CatalogCategory]; var correctedTo: String?; var understood: [String]; var matchNotes: [String: String] }
    @ObservationIgnored private var shown: [Shown] = []
    static let keptLists = 4, keptTitles = 2_400

    /// Keeps the list on screen before another replaces it. A list still loading is not kept (it is not whole).
    func keepShown() {
        guard !loadedKey.isEmpty, !items.isEmpty, !loading else { return }
        let key = loadedKey
        shown.removeAll { $0.key == key }
        shown.append(Shown(key: key, items: items, total: total, categories: categories, correctedTo: correctedTo, understood: understood, matchNotes: matchNotes))
        while shown.count > Self.keptLists || shown.reduce(0, { $0 + $1.items.count }) > Self.keptTitles { shown.removeFirst() }
    }
    /// Shows the list kept for these inputs, if there is one; any load still running for another list is given up.
    func takeShown(_ key: String) -> Bool {
        guard let i = shown.lastIndex(where: { $0.key == key }) else { return false }
        let s = shown.remove(at: i)
        generation += 1
        items = s.items; total = s.total; categories = s.categories; correctedTo = s.correctedTo; understood = s.understood; matchNotes = s.matchNotes
        loading = false; loadedKey = key
        return true
    }

    func reload(_ c: AppContainer, source: UUID?) async {
        generation += 1
        let gen = generation
        loading = true
        let sentence = NaturalQuery.parse(query)
        var r = await fetch(c, source: source, offset: 0, term: query, natural: true)
        var natural = sentence.isStructured
        if r.items.isEmpty, natural {          // the sentence found nothing: the words as a plain title search, so a name that looks like a filter still works
            r = await fetch(c, source: source, offset: 0, term: query, natural: false)
            natural = false
        }
        var fixed: String?
        let typed = query
        if r.items.isEmpty, !typed.trimmingCharacters(in: .whitespaces).isEmpty,
           let alt = await Task.detached(operation: { c.spelling.correct(typed) }).value {
            let again = await fetch(c, source: source, offset: 0, term: alt, natural: false)
            if !again.items.isEmpty { r = again; fixed = alt }
        }
        guard gen == generation else { return }
        items = r.items; total = r.total; categories = r.categories; correctedTo = fixed; loading = false
        understood = natural ? sentence.summary : []
        let words = natural ? sentence.text : (fixed ?? query), shown = items.map { (id: $0.id, title: $0.title) }
        matchNotes = words.trimmingCharacters(in: .whitespaces).isEmpty ? [:] : await Task.detached { PeopleIndex(db: c.db).matchNotes(term: words, items: shown) }.value
        let key = "\(source?.uuidString ?? "")-\(r.categories.count)"
        if key != optionsKey, !items.isEmpty || filter.isActive == false {
            optionsKey = key
            let kind = kind
            filterOptions = await Task.detached { (try? c.catalog.filterOptions(sourceID: source, kind: kind)) ?? LibraryFilterOptions() }.value
        }
    }

    func loadMore(_ c: AppContainer, source: UUID?) async {
        guard canLoadMore, !loading else { return }
        let gen = generation
        loading = true
        let r = await fetch(c, source: source, offset: items.count, term: correctedTo ?? query, natural: !understood.isEmpty)
        guard gen == generation else { return }
        items += r.items; loading = false
    }

    private func fetch(_ c: AppContainer, source: UUID?, offset: Int, term: String, natural: Bool) async -> (items: [LibraryItem], total: Int, categories: [CatalogCategory]) {
        let kind = kind, category = categoryID, sort = sort, page = page, shelf = shelf, filter = filter
        let sentence = natural ? NaturalQuery.parse(term) : NaturalQuery(text: term)           // "telugu movies 2024 under 2 hours": language, year and length are filters
        let parsed = SmartQueryParser.parse(term)           // "hindi movies 2024": the year is a filter and "movies" is not part of the title
        return await Task.detached {
            var q = VODQuery(sourceID: source, categoryID: category, search: sentence.isStructured ? sentence.text : parsed.text, sort: sort, limit: page, offset: offset)
            q.year = sentence.isStructured ? sentence.year : parsed.year
            filter.apply(to: &q, kind: kind)
            if sentence.isStructured {          // what the sentence said fills in what the filters left open
                q.language = q.language ?? sentence.language; q.decade = q.decade ?? sentence.decade; q.quality = q.quality ?? sentence.quality
                q.minRating = q.minRating ?? sentence.minRating; q.maxMinutes = sentence.maxMinutes; q.minMinutes = sentence.minMinutes
                if sentence.unwatched { q.unwatchedOnly = true }
                if sentence.started { q.watch = .started }
                if sentence.favorites { q.favoritesOnly = true }
                if let d = sentence.addedWithinDays { q.addedWithinDays = d }
                q.genres = sentence.genres; q.excludeGenres = sentence.excludeGenres
                if let s = sentence.sort { q.sort = s }
            }
            switch shelf {
            case .all: break
            case .favourites: q.favoritesOnly = true
            case .unwatched: q.unwatchedOnly = true
            case .unwatchedFavourites: q.unwatchedOnly = true; q.favoritesOnly = true
            case .thisMonth: q.addedWithinDays = 30
            case .newEpisodes: q.newEpisodesOnly = true
            case .watchLater:
                let saved = ((try? c.favoritesRepo.collectionItems(id: AppState.watchLaterListID)) ?? []).filter { $0.kind == kind }.map(\.itemID).reversed()
                q.ids = saved.isEmpty ? ["-none-"] : Array(saved)
            }
            let cats = offset == 0 ? ((try? c.catalog.categories(sourceID: source, kind: kind, includeHidden: false)) ?? []) : []
            // The count belongs to the list, not to a page: only the first page asks for it (a later page used to count the whole list again, and `loadMore` does not read it).
            if kind == .movie {
                return (((try? c.catalog.movies(q)) ?? []).map { .movie($0) }, offset == 0 ? ((try? c.catalog.countMovies(q)) ?? 0) : 0, cats)
            }
            return (((try? c.catalog.series(q)) ?? []).map { .series($0) }, offset == 0 ? ((try? c.catalog.countSeries(q)) ?? 0) : 0, cats)
        }.value
    }
}

/// Movies or Series: a poster grid with folders, sorting and search.
struct LibraryView: View {
    let kind: ContentKind
    @Environment(AppState.self) private var state
    @Environment(IOSRouter.self) private var router
    @Environment(\.container) private var container
    @State private var model: LibraryModel
    @State private var lockedPick: String?
    /// The search text the last load used, so a new load knows whether the text changed (and should wait for a pause) or something else did.
    @State private var loadedQuery = ""
    /// Written on every frame of a scroll; only the banner reads it, so the grid and the folder rows are not built again per frame.
    @State private var scroll = ScrollOffset()
    /// The page's scroll place (see `ScrollKeeper`).
    @State private var place: ScrollKeeper
    /// One update when the page itself moves the view (a restored folder row or title), so `scrollPosition` reads the new place.
    @State private var jumps = 0
    /// The inputs the last load was started for (see HomeView.loadedKey): a hidden tab loads a library change when it comes back into view.
    @State private var loadedKey = ""
    @State private var featuredKey = ""
    @Environment(\.tabActive) private var tabActive
    private var loadKey: String { "\(model.query)|\(state.activeSourceID?.uuidString ?? "")-\(state.catalogVersion)-\(model.categoryID ?? "")-\(String(describing: model.filter))-\(model.sort.rawValue)-\(model.shelf.rawValue)-\(listMembership)" }
    /// The favourites and Watch Later counts matter only to the shelves made of them. In the full list a heart or a Watch Later tap anywhere reloaded the list
    /// from page one and lost the scroll place; the tiles already show the change themselves.
    private var listMembership: String {
        switch model.shelf {
        case .favourites, .unwatchedFavourites: "\(state.favoriteIDs.count)"
        case .watchLater: "\(state.watchLaterIDs.count)"
        default: ""
        }
    }
    private var featuredLoadKey: String { "featured-\(state.activeSourceID?.uuidString ?? "")-\(state.catalogVersion)" }

    @Environment(\.folderColumn) private var folderColumn
    /// On iPad the folder column beside the screen owns the model too, so a folder chosen there changes this list.
    /// A screen built again over a list it already shows starts where that list was left, so its first frame is not the top of the list.
    init(kind: ContentKind, model: LibraryModel? = nil) {
        self.kind = kind
        let m = model ?? LibraryModel(kind: kind)
        _model = State(initialValue: m)
        let start = ScrollKeeper()
        if !m.showsFolders, let saved = m.savedPlace, m.items.contains(where: { $0.id == saved.id }) {
            // No insets: the first layout places the title before the bottom inset is applied (measured: with the inset the first frames sat 4 points
            // low, then moved once the restore ran).
            start.show(saved.id, distance: saved.distance, viewHeight: saved.viewHeight, itemHeight: saved.itemHeight, insets: EdgeInsets())
        }
        _place = State(initialValue: start)
    }


    @Environment(\.horizontalSizeClass) private var sizeClass
    private var posterWidth: CGFloat { sizeClass == .regular ? 150 : 110 }
    private var showsHero: Bool { !model.featured.isEmpty && model.query.isEmpty && model.categoryID == nil && model.shelf == .all }
    private var showsFolders: Bool { model.showsFolders }
    private var placeKey: String { "\(model.query)|\(state.activeSourceID?.uuidString ?? "")-\(model.categoryID ?? "")-\(String(describing: model.filter))-\(model.sort.rawValue)-\(model.shelf.rawValue)" }
    /// The top bar's room: the page runs up under the bar, so a title counts as at the top once it is fully below it.
    /// An iPhone on its side has no status bar room, yet its navigation bar still starts 24 points down and ends at 78 (measured), so that case is its own.
    private var barRoom: CGFloat { UIScreen.safeTop > 0 ? UIScreen.safeTop + 52 : 78 }
    /// The sidebar destination this screen was opened in (Movies, Series, or Home for a genre's list).
    @State private var ownerTab: IOSRouter.Tab?
    /// The pages open over the list. On iPad, choosing another destination in the sidebar takes this screen away, and the stack going with it
    /// writes back a shorter path; that is the screen leaving, not the person going back, so the open pages are kept for the return.
    private var pathBinding: Binding<NavigationPath> {
        Binding(get: { model.path }, set: { new in
            let leaving = router.sidebar && ownerTab != nil && router.tab != ownerTab && new.count < model.path.count
            Perf.event("libraryPath", "\(model.path.count)->\(new.count)\(leaving ? " kept: screen leaving" : "")")
            if !leaving { model.path = new }
        })
    }
    private var profileID: String { container?.profiles.activeID ?? "main" }
    private func openFolder(_ row: FolderRowsModel.Row) {
        container?.smartMix.noteFolderOpened(profile: profileID, categoryID: row.id)
        if let p = container?.parental, p.isLocked(row.id), p.isRestricting { lockedPick = row.id } else { model.categoryID = row.id }
    }
    private var emptyShelf: EmptyStateText.Shelf {
        switch model.shelf {
        case .all: .all; case .favourites: .favourites; case .watchLater: .watchLater; case .unwatched: .unwatched
        case .unwatchedFavourites: .unwatchedFavourites; case .thisMonth: .thisMonth; case .newEpisodes: .newEpisodes
        }
    }
    private var columns: [GridItem] { [GridItem(.adaptive(minimum: posterWidth, maximum: posterWidth + 40), spacing: 14, alignment: .top)] }

    /// Puts the grid back on the title that was at the top of this list, once the list is loaded: brings that title back first if the list was loaded
    /// again from page one (see `LibraryModel.recover`). The folder rows put themselves back through `restore`.
    private func restoreGrid(_ c: AppContainer) async {
        guard !showsFolders else { return }
        guard let saved = model.savedPlace else {
            // Another list (a folder, a sort) with no place of its own starts at its top, not at the old list's offset.
            if !place.shownKey.isEmpty, place.shownKey != model.placeKey, place.visible.minY > 1 { place.showTop(); jumps &+= 1; Perf.event("gridRestore", "top") }
            else { Perf.event("gridRestore", "none") }
            place.shownKey = model.placeKey
            return
        }
        place.restoring = true
        defer { place.restoring = false }
        let found = await model.recover(saved.id, loaded: saved.loaded, c, source: state.activeSourceID)
        guard found, !Task.isCancelled, !showsFolders else { Perf.event("gridRestore", "\(saved.id) not found, items \(model.items.count)"); return }
        // After the titles are in, wait for the grid and the view to have been laid out (an event, not a delay), so the place is measured, not guessed.
        await place.gridReady { [place] in place.grid.map { $0.height > 0 } == true && place.visible.height > 0 }
        guard !Task.isCancelled, model.savedPlace == saved, let grid = place.grid else { return }
        if let now = place.topPlace(spec), now.id == saved.id, abs(now.distance - saved.distance) < 1, abs(grid.width - saved.width) < 1 {
            place.placedWidth = grid.width; place.shownKey = model.placeKey
            Perf.event("gridRestore", "\(saved.id) already there")
            return
        }
        putBack(saved, grid: grid)
    }

    /// The grid's titles in order, for the shared grid maths (see `ScrollKeeper`).
    /// The poster width is the one the grid was last drawn with (it reports it): a layout event after turning the iPhone can reach a callback made
    /// before the turn, whose `posterWidth` is the old one (110 for a grid already drawn at 150, so six columns were assumed for four).
    private var spec: GridSpec { GridSpec(ids: model.items.map(\.id), itemWidth: place.itemWidth, barRoom: barRoom) }

    /// Puts a kept title back (see `ScrollKeeper.putBack`) and updates the page so it reads the new position.
    private func putBack(_ saved: SavedPlace, grid: CGRect) {
        let distance = place.putBack(saved, grid: grid, spec: spec, in: model.placeStore)
        jumps &+= 1
        Perf.event("gridRestore", "\(saved.id) d \(Int(distance)) view \(Int(place.visible.height)) item \(Int(saved.itemHeight)) width \(Int(saved.width))->\(Int(grid.width))")
    }

    /// Keeps where the grid came to rest: only a scroll that stopped, on a list that has finished loading, and not the scroll of a place being put back.
    private func keepPlace() {
        guard !showsFolders, !model.loading, !place.restoring, model.loadedKey == loadKey, let top = place.keep(spec, key: model.placeKey, in: model.placeStore) else { return }
        Perf.event("gridTop", "\(top.id) d \(Int(top.distance)) y \(Int(place.visible.minY)) grid \(Int(place.grid?.minY ?? 0)) pitch \(Int(top.pitch)) inset \(Int(place.insets.top))/\(Int(place.insets.bottom))")
    }

    /// The grid was laid out again. A new width (turning the device, Split View, the folder column) puts the kept title back in the new layout.
    private func gridLaidOut(_ frame: CGRect) {
        guard place.placedWidth > 0, abs(frame.width - place.placedWidth) >= 1, !place.restoring, !showsFolders,
              let saved = model.savedPlace, model.items.contains(where: { $0.id == saved.id }) else { return }
        putBack(saved, grid: frame)
    }

    var body: some View {
        let _ = Perf.collecting ? Perf.bump("LibraryViewBody") : ()
        let _ = jumps
        let _ = { place.onLayout = { gridLaidOut($0) }; place.bump = { jumps &+= 1 } }()          // the grid's layout events reach this page's current state
        // The folder row scrolled to is kept where a return reads it: the iPad builds this screen again each time it is opened from the sidebar. The grid
        // keeps its place when a scroll stops (`keepPlace`).
        let _ = place.track { [folders = showsFolders, key = "\(kind.rawValue)-\(profileID)"] id in if folders { FolderScrollMemory.shared.set(key, id) } }
        NavigationStack(path: pathBinding) {
            ScrollView {
                // The same slideshow as Home, only of movies (or only of series); hidden while searching or inside one folder.
                if showsHero { FeaturedBanner(items: model.featured, height: HeroMetrics.height(wide: sizeClass == .regular, share: 0.46), scroll: scroll, immersive: true) }
                else { Color.clear.frame(height: UIScreen.safeTop + 52) }          // the top bar's room, since the page now runs up under it
                ShelfChips(selection: $model.shelf, kind: kind)
                // The empty state sits below the shelf chips, centred in the space under them, and says what fits the chosen shelf.
                if showsFolders {
                    FolderRowsView(kind: kind, posterWidth: posterWidth, memoryKey: "\(kind.rawValue)-\(profileID)", anchor: place, restore: { place.show($0); jumps &+= 1 }, open: openFolder)
                } else {
                if model.items.isEmpty, !model.loading {
                    let text = EmptyStateText.library(shelf: emptyShelf, series: kind == .series, query: model.query, inFolder: model.categoryID != nil, syncing: state.isSyncing)
                    EmptyState(symbol: text.symbol, title: text.title, message: text.message)
                        .frame(maxWidth: .infinity, minHeight: 360)
                }
                if !model.understood.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkle.magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
                            Text("Understood as").appFont(12).foregroundStyle(.secondary)
                            ForEach(model.understood, id: \.self) { Text($0).appFont(12, .medium).padding(.horizontal, 9).padding(.vertical, 4).background(.thinMaterial, in: Capsule()) }
                        }.padding(.horizontal, 16)
                    }.padding(.top, 4)
                }
                if let fixed = model.correctedTo { CorrectedNote(original: model.query, corrected: fixed).padding(.top, 4) }
                if model.total > 0 { Text("\(model.total.formatted()) titles").appFont(12).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16) }
                LazyVGrid(columns: columns, spacing: 16) {
                    // The first screenful rises in one after another; titles scrolled to later appear at once.
                    ForEach(model.items.indexedElements, id: \.element.id) { index, item in
                        NavigationLink(value: item) { PosterCard(item: item, width: posterWidth, note: model.matchNotes[item.id]) }.buttonStyle(.press).titleTileMenu(item)
                            .staggeredAppear(index)
                            .onAppear { if item.id == model.items.last?.id, let c = container { Task { await model.loadMore(c, source: state.activeSourceID) } } }          // a task only for the last card, not one per card that appears
                            .atlas("context.tile.menu")
                    }
                }
                .reportsGrid(itemWidth: posterWidth)          // the grid as a whole, not each title
                .padding(16)
                if model.loading { BrandLoader(size: 32).padding() }
                }
            }
            .scrollPosition(place.binding, anchor: place.anchor)
            .environment(\.scrollKeeper, place)
            .ignoresSafeArea(edges: .top)
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, g in
                scroll.y = g.contentOffset.y + g.contentInsets.top
                place.scrolled(visible: g.visibleRect, insets: g.contentInsets)          // not observed: nothing is built again per frame
                if place.check != nil { place.checkPutBack(spec) }
            }
            .onScrollPhaseChange { old, new in if new == .interacting { place.releaseHold() }; if new == .idle, old != .idle { keepPlace() } }
            .navigationTitle(kind == .movie ? "Movies" : "Series").atlasScreen(kind == .movie ? "screen.ios.tab.movies" : "screen.ios.tab.series").themed(kind == .movie ? "Movies" : "Series", tabRoot: true)
            .titleAndPersonDestinations()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SyncIndicator() }
                TrailingPills {
                    NavigationLink(value: ToolRoute.search(kind == .movie ? .movies : .series)) { Image(systemName: "magnifyingglass").pillIcon() }.accessibilityLabel("Search").atlas("control.ios.library.search")
                    Menu {
                        Picker("Sort", selection: Binding(get: { model.sort }, set: { newSort in
                            if showsFolders, newSort != model.sort { model.viewMode = .grid; FolderViewMode.save(.grid, kind, profile: profileID) }          // folder rows keep each folder's own order; a chosen sort means the grid
                            model.sort = newSort })) { ForEach(VODSort.allCases) { Text($0.rawValue).tag($0) } }
                        LibraryFilterMenus(kind: kind, filter: $model.filter, options: model.filterOptions)
                        Picker("View", selection: Binding(get: { model.viewMode }, set: { model.viewMode = $0; FolderViewMode.save($0, kind, profile: profileID) })) { Text("Folders").tag(FolderViewMode.folders); Text("Grid").tag(FolderViewMode.grid) }
                    } label: { Image(systemName: model.filter.isActive ? "arrow.up.arrow.down.circle.fill" : "arrow.up.arrow.down.circle").pillIcon() }
                    .accessibilityLabel(model.filter.isActive ? "Sort and filter, \(model.filter.count) filters on" : "Sort and filter")
                    .atlas("control.ios.library.sortMenu")
                    if let folderColumn { FolderColumnButton(shown: folderColumn) } else { Menu {
                        Button { model.categoryID = nil } label: { Label("All", systemImage: model.categoryID == nil ? "checkmark" : "") }
                        Divider()
                        ForEach(model.categories) { cat in
                            Button {
                                if let p = container?.parental, p.isLocked(cat.id), p.isRestricting { lockedPick = cat.id } else { model.categoryID = cat.id }
                            } label: { Label(cat.name, systemImage: model.categoryID == cat.id ? "checkmark" : (container?.parental.isLocked(cat.id) == true ? "lock" : "")) }
                        }
                    } label: { Image(systemName: "line.3.horizontal.decrease.circle").pillIcon() }.accessibilityLabel("Folders").atlas("control.ios.library.folderMenu") }
                }
            }
            .refreshable { state.syncAll() }
            .miniPlayerInset()
            .sheet(isPresented: Binding(get: { lockedPick != nil }, set: { if !$0 { lockedPick = nil } })) { UnlockSheet { model.categoryID = lockedPick } }
        }
        .task(id: tabActive || loadedKey.isEmpty ? loadKey : loadedKey) {
            // One load for every input, including the search text. Only a change of the text waits for a pause in typing; any other change loads at once.
            guard let c = container else { return }
            loadedKey = loadKey
            model.placeKey = placeKey
            if model.loadedKey == loadKey, !model.items.isEmpty {          // opened again with the list already loaded for these inputs (the iPad builds the screen again)
                Perf.event("libraryLoad", "reused \(model.items.count)")
            } else {
                if model.query != loadedQuery { try? await Task.sleep(nanoseconds: 250_000_000) }
                guard !Task.isCancelled else { return }
                loadedQuery = model.query
                model.keepShown()
                if model.takeShown(loadKey) {
                    Perf.event("libraryLoad", "kept \(model.items.count)")
                } else {
                    model.loadedKey = loadKey          // only once the load really starts, so a load given up while typing is never taken for a finished one
                    Perf.event("libraryLoad", "reload")
                    await model.reload(c, source: state.activeSourceID)
                    guard !Task.isCancelled else { return }
                }
            }
            await restoreGrid(c)
        }
        .onAppear {
            state.reloadWatched()
            if ownerTab == nil { ownerTab = router.tab }
            let mode = FolderViewMode.load(kind, profile: profileID)
            if model.viewMode != mode { model.viewMode = mode }          // unchanged on a return, so nothing flips and clears the place
            #if STREAMSETU_PERFTEST
            LibraryModel.live[kind] = { [weak model] in model }
            #endif
        }
        .onChange(of: profileID) { _, _ in model.viewMode = FolderViewMode.load(kind, profile: profileID); place.forget() }
        .onChange(of: showsFolders) { _, on in if !on { place.forget() } }
        .onChange(of: router.pendingLibraryQuery, initial: true) { _, _ in
            guard router.tab == (kind == .movie ? .movies : .series), router.pendingLibraryQuery != nil || router.pendingShelf != nil else { return }
            model.shelf = router.pendingShelf.flatMap { LibraryModel.Shelf(rawValue: $0) } ?? .all
            model.query = router.pendingLibraryQuery ?? ""
            router.pendingLibraryQuery = nil; router.pendingShelf = nil
        }
        .onChange(of: router.pendingFolder?.id, initial: true) { _, _ in
            if let pending = router.pendingFolder, pending.kind == kind { model.categoryID = pending.id; router.pendingFolder = nil }
        }
        .task(id: tabActive || featuredKey.isEmpty ? featuredLoadKey : featuredKey) {
            guard let c = container else { return }
            featuredKey = featuredLoadKey
            if model.featuredKey == featuredLoadKey, !model.featured.isEmpty { return }
            model.featuredKey = featuredLoadKey
            let source = state.activeSourceID, kind = kind
            model.featured = await Task.detached { (try? c.discover.featured(sourceID: source, kinds: [kind], count: 6, seed: FeaturedPicker.launchSeed ^ (kind == .movie ? 0x51 : 0xA3))) ?? [] }.value
        }
    }
}


/// All, Favourites, Watch Later and the smart lists (New Episodes, Unwatched, Unwatched Favourites, Added in 30 Days) as a row of chips under the banner.
struct ShelfChips: View {
    @Binding var selection: LibraryModel.Shelf
    var kind: ContentKind = .movie

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", "square.grid.2x2", .all)
                chip("Favourites", "heart.fill", .favourites)
                chip("Watch Later", "bookmark.fill", .watchLater)
                if kind == .series { chip("New Episodes", "sparkles.tv", .newEpisodes) }
                chip("Unwatched", "eye.slash", .unwatched)
                chip("Unwatched Favourites", "heart.slash", .unwatchedFavourites)
                chip("Added in 30 Days", "calendar.badge.plus", .thisMonth)
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
        }
    }

    private func chip(_ title: String, _ symbol: String, _ shelf: LibraryModel.Shelf) -> some View {
        let on = selection == shelf
        return Button { selection = shelf } label: {
            Label(title, systemImage: symbol).appFont(13, .medium).lineLimit(1).padding(.horizontal, 12).frame(minHeight: 36)
                .background(on ? AnyShapeStyle(ColorTokens.accentDefault) : AnyShapeStyle(.thinMaterial), in: Capsule())
                .foregroundStyle(on ? Color.white : Color.primary)
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
        .atlas("control.ios.library.shelf")
    }
}
