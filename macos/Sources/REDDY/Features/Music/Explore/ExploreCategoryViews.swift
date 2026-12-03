import SwiftUI

// Category pages (Section 1.5): one page for a genre, a mood, an activity or a decade, opened from Discover and from Browse alike. It shows what the sources gave for the category: collections (read when opened),
// playlists, albums and songs the collections already hold, and the categories that share them. A category with nothing is never opened (it is not a category); one that has little shows little.

extension ExploreModel {
    /// The category page for a name, when some collection is tagged with it; nil when no source gave one (the caller keeps its own page).
    func category(_ kind: ExploreCategoryKind, name: String) -> ExploreCategory? { ExploreCategoryCatalog.category(kind, key: ExploreCategoryTag(kind: kind, name: name).key, in: collections, registry: genreRegistry, earliestDecade: eraStart) }
    func openDecade(_ decade: Int, fallback: () -> Void) { if let c = category(decade: decade) { push(.category(ExploreCategoryKind.decade.rawValue, c.key)) } else { fallback() } }
    func category(decade: Int) -> ExploreCategory? { ExploreCategoryCatalog.category(.decade, key: String(decade), in: collections, registry: genreRegistry, earliestDecade: eraStart) }

    /// Opens a category's page, or runs `fallback` (the page the caller had before) when no source gave the category anything.
    func openCategory(_ kind: ExploreCategoryKind, name: String, fallback: () -> Void) {
        if let c = category(kind, name: name) { push(.category(kind.rawValue, c.key)) } else { fallback() }
    }
}

struct ExploreCategoryCardTile: View {
    let category: ExploreCategory
    var width: CGFloat? = 190
    let open: () -> Void
    var body: some View {
        ExploreCategoryCard(title: category.name, subtitle: nil, seed: category.id, action: open, width: width,
                            kind: category.kind == .decade ? .era : .generic,
                            category: category.artworkURL.map { MusicCategory(name: category.name, kind: .genre, target: .search(category.name), language: nil, thumbnails: [MusicThumbnail(url: $0, width: 500, height: 500)], stableName: category.id) })
    }
}

/// The categories of a kind some source gave collections for, as a shelf (Discover) with Show all → the directory.
struct ExploreCategoryShelf: View {
    @Bindable var model: ExploreModel
    let kind: ExploreCategoryKind
    var limit = 12
    var body: some View {
        let list = ExploreCategoryCatalog.categories(kind, in: model.collections, registry: model.genreRegistry, earliestDecade: model.eraStart)
        if !list.isEmpty {
            ExploreCardRow { ForEach(list.prefix(limit)) { c in ExploreCategoryCardTile(category: c) { model.push(.category(c.kind.rawValue, c.key)) } } }
        }
    }
}

struct ExploreCategoryPage: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let kind: ExploreCategoryKind
    let key: String
    enum Facet: String, CaseIterable { case overview, collections, playlists, albums, songs }
    @State private var facet: Facet = .overview
    @State private var query = ""
    @State private var providerID: String?

    private var all: [ExploreCollection] { model.collections }
    private var category: ExploreCategory? { ExploreCategoryCatalog.category(kind, key: key, in: all, registry: model.genreRegistry, earliestDecade: model.eraStart) }

    static func has(_ s: String, _ q: String) -> Bool { q.isEmpty || s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).contains(q) }

    private func name(_ f: Facet) -> String {
        switch f { case .overview: Localized.string("Overview"); case .collections: Localized.string("Collections"); case .playlists: Localized.string("Playlists"); case .albums: Localized.string("Albums"); case .songs: Localized.string("Songs") }
    }

    var body: some View {
        if let category {
            let tagged = ExploreCategoryCatalog.collections(of: kind, key: key, in: all)
            let shown = tagged.filter { providerID == nil || $0.providerID == providerID }
            // collections that hold their content show it as playlists, albums and songs below; the rest (read when opened) are cards
            let lazy = shown.filter { $0.inlineItems == nil }
            let content = ExploreCategoryCatalog.content(of: shown)
            let q = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).trimmingCharacters(in: .whitespaces)
            let playlists = content.playlists.filter { Self.has($0.name, q) }, albums = content.albums.filter { Self.has($0.title, q) }, songs = content.songs.filter { Self.has($0.title, q) || $0.artists.contains { Self.has($0.name, q) } }
            let facets = Facet.allCases.filter { f in
                switch f { case .overview: true; case .collections: !lazy.isEmpty; case .playlists: !content.playlists.isEmpty; case .albums: !content.albums.isEmpty; case .songs: !content.songs.isEmpty }
            }
            VStack(alignment: .leading, spacing: MusicSpace.lg) {
                MusicChipFlow(spacing: MusicSpace.sm) {
                    ForEach(facets, id: \.self) { f in ExplorePill(title: name(f), active: f == facet, opensMenu: false) { facet = f } }
                }
                MusicChipFlow(spacing: MusicSpace.sm) {
                    ExploreSearchField(prompt: Localized.string("Search in this category"), text: $query).frame(maxWidth: 260)
                    let providers = ExploreCollectionCatalog.providers(tagged)
                    if providers.count > 1 {
                        Menu {
                            Button(Localized.string("All sources")) { providerID = nil }.atlas("control.music.exploreCollectionProvider")
                            ForEach(providers, id: \.id) { p in Button(p.name) { providerID = p.id }.atlas("control.music.exploreCollectionProvider") }
                        } label: { ExploreDropdownLabel(title: providers.first { $0.id == providerID }?.name ?? Localized.string("All sources"), active: providerID != nil) }.exploreDropdown().atlas("control.music.exploreCollectionProvider")
                    }
                    if kind == .genre, let chart = model.chartGenres.first(where: { ExploreCategoryCatalog.key($0.name) == key }) {
                        Button(Localized.string("Genre chart")) { model.push(.genre(chart.id)) }.musicButton(.secondary, size: .compact).atlas("control.music.exploreCategoryChart")
                    }
                }
                let on = facets.contains(facet) ? facet : .overview
                if on == .overview || on == .collections { section(Localized.string("Collections"), show: !lazy.isEmpty) { cards(lazy) } }
                if on == .overview || on == .playlists { section(Localized.string("Playlists"), show: !playlists.isEmpty) { grid(playlists.prefix(on == .overview ? 6 : 200).map { MusicBrowseItem.playlist($0) }) } }
                if on == .overview || on == .albums { section(Localized.string("Albums"), show: !albums.isEmpty) { grid(albums.prefix(on == .overview ? 6 : 200).map { MusicBrowseItem.album($0) }) } }
                if on == .overview || on == .songs {
                    section(Localized.string("Songs"), show: !songs.isEmpty) {
                        let list = Array(songs.prefix(on == .overview ? 10 : 200))
                        LazyVStack(spacing: 0) { ForEach(Array(list.enumerated()), id: \.element.uid) { i, t in MusicTrackRow(track: t, index: i, queue: list, hub: hub) } }
                    }
                }
                if on == .overview {
                    let related = ExploreCategoryCatalog.related(to: category, in: all, limit: 60)
                    ForEach([(ExploreCategoryKind.mood, "Related moods"), (.activity, "Related activities"), (.genre, "Related genres"), (.decade, "Music through the years")], id: \.0) { k, title in
                        let list = related.filter { $0.kind == k }
                        if !list.isEmpty { ExploreShelf(title: Localized.string(title)) { ExploreCardRow { ForEach(list) { r in ExploreCategoryCardTile(category: r) { model.push(.category(r.kind.rawValue, r.key)) } } } } }
                    }
                    if kind == .decade, let d = Int(key), let first = model.eraStart {
                        let near = [d - 20, d - 10, d + 10, d + 20].filter { $0 >= first && $0 <= ExploreCategoryCatalog.currentYear }
                        if !near.isEmpty { section(Localized.string("Neighbouring decades"), show: true) { MusicChipFlow(spacing: MusicSpace.sm) { ForEach(near, id: \.self) { n in ExplorePill(title: String(n) + "s", active: false, opensMenu: false, link: true) { model.push(.category(ExploreCategoryKind.decade.rawValue, String(n))) } } } } }
                    }
                }
                if on == .overview, kind == .genre, let r = model.genreRegistry, let g = r.genre(key: key) {
                    let parents = r.parents(of: g), subs = r.children(of: g)
                    if !parents.isEmpty { section(Localized.string("Part of"), show: true) { genrePills(parents) } }
                    if !subs.isEmpty { section(Localized.string("Subgenres"), show: true) { genrePills(subs) } }
                }
                if on == .overview, [.decade, .year, .genre, .mood, .activity].contains(kind) { ExploreCatalogueSection(model: model, hub: hub, category: category) }
                if playlists.isEmpty && albums.isEmpty && songs.isEmpty && lazy.isEmpty && ![.decade, .year, .genre].contains(kind) { Text(Localized.string("Nothing in this category matches.")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) }
            }
            .onAppear { model.loadCollections(); model.loadEraRange(); if kind == .genre { model.loadGenreRegistry() } }
        } else {
            switch model.collectionsDirectory {
            case .idle, .loading: ExploreShelfSkeleton().onAppear { model.loadCollections() }
            default: ExploreCollectionsMessage(text: Localized.string("This category is not available any more."), retry: { model.loadCollections(force: true) })
            }
        }
    }

    @ViewBuilder private func section<C: View>(_ title: String, show: Bool, @ViewBuilder _ content: @escaping () -> C) -> some View {
        if show { ExploreShelf(title: title) { content() } }
    }

    private func genrePills(_ list: [ExploreGenreRegistry.Genre]) -> some View {
        MusicChipFlow(spacing: MusicSpace.sm) { ForEach(list, id: \.id) { g in ExplorePill(title: g.name.capitalized, active: false, opensMenu: false, link: true) { model.push(.category(ExploreCategoryKind.genre.rawValue, ExploreCategoryCatalog.key(g.name))) } } }
    }

    private func cards(_ list: [ExploreCollection]) -> some View {
        ExploreCardRow { ForEach(list) { c in ExploreCollectionCard(collection: c) { model.navigate(.collection(c.id.raw)) } } }
    }

    private func grid(_ items: [MusicBrowseItem]) -> some View {
        LazyVGrid(columns: MusicLayout.gridColumns, alignment: .leading, spacing: MusicSpace.md) { ForEach(Array(items.enumerated()), id: \.offset) { MusicCard(result: $0.element, hub: hub) } }
    }
}

/// A directory of one kind of category: the ones a source gave collections for (featured: the most), searchable, then all of them.
struct ExploreCategoryDirectory: View {
    @Bindable var model: ExploreModel
    let kind: ExploreCategoryKind
    @State private var query = ""
    enum Order: CaseIterable { case popular, alphabetical }
    @State private var order: Order = .popular

    var body: some View {
        let all = ExploreCategoryCatalog.categories(kind, in: model.collections, registry: model.genreRegistry, earliestDecade: model.eraStart)
        let q = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).trimmingCharacters(in: .whitespaces)
        let list = all.filter { q.isEmpty || $0.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).contains(q) }
            .sorted { order == .alphabetical ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : false }
        VStack(alignment: .leading, spacing: MusicSpace.md) {
            if all.isEmpty { ExploreShelfSkeleton().onAppear { model.loadCollections() } }
            else {
                // the controls are offered only where they change something: search for a long list, an order when the categories do differ in how much each has
                let ranked = Set(all.map(\.collections)).count > 1
                if all.count > 12 { ExploreSearchField(prompt: Localized.string("Search"), text: $query) }
                if ranked { ExploreSegmented(items: Order.allCases, selection: order, title: { $0 == .popular ? Localized.string("Popular") : Localized.string("A–Z") }, select: { order = $0 }, atlasID: "control.music.exploreDirectoryScope") }
                if kind == .decade, q.isEmpty {
                    // musical periods are not calendar decades: the registry's verified styles of classical music
                    let periods = ExploreSpecialty.descendants(of: ["classical"], in: model.genreRegistry, depth: 1)
                    if !periods.isEmpty {
                        ExploreShelf(title: Localized.string("Styles of classical music"), subtitle: Localized.string("Includes the classical traditions of many regions, not only periods of Western music.")) {
                            MusicChipFlow(spacing: MusicSpace.sm) { ForEach(periods, id: \.id) { g in ExplorePill(title: g.name.capitalized, active: false, opensMenu: false, link: true) { model.push(.category(ExploreCategoryKind.genre.rawValue, ExploreCategoryCatalog.key(g.name))) } } }
                        }
                    }
                }
                if q.isEmpty && order == .popular && ranked && all.count > 8 {
                    ExploreShelf(title: Localized.string("Featured")) { ExploreCardRow { ForEach(all.prefix(8)) { c in ExploreCategoryCardTile(category: c) { model.push(.category(c.kind.rawValue, c.key)) } } } }
                }
                let featured = q.isEmpty && order == .popular && ranked && all.count > 8
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 260), spacing: MusicSpace.md, alignment: .top)], alignment: .leading, spacing: MusicSpace.md) {
                    ForEach(featured ? Array(list.dropFirst(8)) : list) { c in ExploreCategoryCardTile(category: c, width: nil) { model.push(.category(c.kind.rawValue, c.key)) } }
                }
                if list.isEmpty { Text(Localized.string("Nothing matches")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) }
            }
        }
        .onAppear { model.loadCollections(); model.loadEraRange(); if kind == .genre { model.loadGenreRegistry() } }
    }
}
