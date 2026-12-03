import SwiftUI

// Language and genre charts (2.4), kept simple: Charts > Languages and Charts > Genres are each one directory (search and a few filters); a language or a genre opens ONE shared chart page whose kinds
// (Songs, Albums, Artists, Playlists) are chosen with a selector, never separate pages. The shelves are the ones Global and the countries use, so a chart has one identity wherever it is opened from.
//  - A language's chart is a source's own list for it, or the songs of a chart verified to be in it (said on the page; the chart's own ranks are kept). A country, a release catalogue or the world's chart is never put in its place.
//  - A genre's chart is a source's chart cut to that genre (Deezer; Audius for songs and artists). Subgenres come from the verified registry; a parent's chart is never a subgenre's. No country or language is combined with a genre:
//    no source ranks that combination.

/// The shelves of one context (a language or a genre) for one kind of chart, with the kind chosen by a selector.
struct ExploreKindChartPage<Footer: View>: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let kinds: [ExploreChartType]
    let memory: String
    let languages: [String]
    let genre: String?
    let contextName: String
    @ViewBuilder var footer: () -> Footer
    @State private var loader = ExploreGlobalLoader()

    private var kind: ExploreChartType { let k = model.pageKind(memory); return k.flatMap { kinds.contains($0) ? $0 : nil } ?? kinds.first ?? .songs }
    private func section(_ t: ExploreChartType) -> ExploreGlobalSection { switch t { case .albums: .albums; case .artists: .artists; case .playlists: .playlists; default: .songs } }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            if kinds.count > 1 { ExploreSegmented(items: kinds, selection: kind, title: { ExploreTitles.typeName($0) }, select: { model.setPageKind($0, for: memory) }) }
            if !kinds.isEmpty {
                LazyVStack(alignment: .leading, spacing: MusicSpace.xl) {
                    ForEach(ExploreGlobalShelf.shelves(for: section(kind), registry: model.capabilities, languages: languages, genre: genre, contextName: contextName)) { shelf in
                        ExploreGlobalShelfView(shelf: shelf, model: model, hub: hub, loader: loader)
                    }
                }.id(kind.rawValue)
            }
            footer()
        }
        .onChange(of: model.chartRefreshes) { _, _ in loader.reload(model: model) }
        .onChange(of: model.preferences) { _, _ in loader.reload(model: model) }
        .onDisappear { loader.cancelAll() }
    }
}

// MARK: languages

struct ExploreLanguagesHub: View {
    @Bindable var model: ExploreModel
    @State private var query = ""
    @State private var type: ExploreChartType?
    @State private var order: ExploreLanguageCharts.Order = .registry

    private var kinds: [ExploreChartType] { [.songs, .albums, .artists, .playlists].filter { t in ExploreScope.languages.contains { ExploreLanguageCharts.types($0.rawValue, registry: model.capabilities).contains(t) } } }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.md) {
            ExploreSearchField(prompt: Localized.string("Search language, native name or alias"), text: $query).atlas("control.music.exploreLanguageSearch")
            MusicChipFlow(spacing: MusicSpace.lg) {
                if kinds.count > 1 {
                    Menu {
                        Button(Localized.string("Any chart")) { type = nil }.atlas("control.music.exploreLanguageChartKind")
                        ForEach(kinds, id: \.self) { t in Button(ExploreTitles.typeName(t)) { type = t }.atlas("control.music.exploreLanguageChartKind") }
                    } label: { ExploreDropdownLabel(title: type.map { ExploreTitles.typeName($0) } ?? Localized.string("Any chart"), active: type != nil) }.exploreDropdown().atlas("control.music.exploreLanguageChartKind")
                }
                Menu {
                    Button(Localized.string("Default order")) { order = .registry }.atlas("control.music.exploreLanguageOrder")
                    Button(Localized.string("A to Z")) { order = .alphabetical }.atlas("control.music.exploreLanguageOrder")
                } label: { ExploreDropdownLabel(title: order == .registry ? Localized.string("Default order") : Localized.string("A to Z"), active: order != .registry) }.exploreDropdown().atlas("control.music.exploreLanguageOrder")
            }
            let list = ExploreLanguageCharts.directory(query: query, type: type, order: order, registry: model.capabilities)
            if list.isEmpty { Text(Localized.string("No language matches")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) }
            else {
                ExploreDirectoryGrid(items: list.map { l in
                    ExploreDirectoryItem(id: l.rawValue, title: ExploreTabs.nativeName(l) ?? l.displayName, subtitle: ExploreTabs.nativeAndEnglishBelow(l), kind: .language) { model.push(.languageCharts(l.rawValue)) }
                })
            }
        }
    }
}

/// One language's charts: the kinds a source can answer for it, in one page.
struct ExploreLanguageChartsPage: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let raw: String

    private var language: MusicLanguage? { MusicLanguage(rawValue: raw) }
    private var kinds: [ExploreChartType] { ExploreLanguageCharts.types(raw, registry: model.capabilities) }

    var body: some View {
        if let language {
            VStack(alignment: .leading, spacing: MusicSpace.md) {
                if kinds.isEmpty {
                    MusicEmptyState(glyph: .emptySearch, title: Localized.string("No chart for %@ yet", language.displayName), message: Localized.string("None of the sources that are on has a chart for this language. Its songs and albums are under Browse."), compact: true)
                } else {
                    ExploreKindChartPage(model: model, hub: hub, kinds: kinds, memory: "language|" + raw, languages: [raw], genre: nil, contextName: language.displayName) {
                        if ExploreLanguageCharts.basis(raw, type: kinds.first ?? .songs, registry: model.capabilities) == .checked {
                            Text(Localized.string("These are songs of a chart that are verified to be in %@. They keep the chart's own places.", language.displayName)).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
                        }
                    }
                }
            }
        }
    }
}

// MARK: genres

struct ExploreGenresHub: View {
    @Bindable var model: ExploreModel
    @State private var query = ""
    @State private var level: ExploreGenreCharts.Level = .parents
    @State private var type: ExploreChartType?

    private var kinds: [ExploreChartType] { [.songs, .albums, .artists, .playlists].filter { !ExploreGenreCharts.genres(with: $0, graph: model.genreGraph, registry: model.capabilities).isEmpty } }
    private func levelName(_ l: ExploreGenreCharts.Level) -> String {
        switch l { case .all: Localized.string("All genres"); case .parents: Localized.string("Parent genres"); case .subgenres: Localized.string("Subgenres") }
    }

    var body: some View {
        let graph = model.genreGraph
        VStack(alignment: .leading, spacing: MusicSpace.md) {
            ExploreSearchField(prompt: Localized.string("Search genres"), text: $query).atlas("control.music.exploreGenreSearch")
            MusicChipFlow(spacing: MusicSpace.lg) {
                Menu {
                    ForEach(ExploreGenreCharts.Level.allCases, id: \.self) { l in Button(levelName(l)) { level = l }.atlas("control.music.exploreGenreLevel") }
                } label: { ExploreDropdownLabel(title: levelName(level), active: level != .parents) }.exploreDropdown().atlas("control.music.exploreGenreLevel")
                if kinds.count > 1 {
                    Menu {
                        Button(Localized.string("Any chart")) { type = nil }.atlas("control.music.exploreGenreChartKind")
                        ForEach(kinds, id: \.self) { t in Button(ExploreTitles.typeName(t)) { type = t }.atlas("control.music.exploreGenreChartKind") }
                    } label: { ExploreDropdownLabel(title: type.map { ExploreTitles.typeName($0) } ?? Localized.string("Any chart"), active: type != nil) }.exploreDropdown().atlas("control.music.exploreGenreChartKind")
                }
            }
            // a search looks through every genre that has a chart, whatever the level
            let keys = ExploreGenreCharts.directory(graph: graph, query: query, level: query.isEmpty ? level : .all, type: type, registry: model.capabilities)
            if keys.isEmpty {
                Text(graph.all.isEmpty ? Localized.string("No genre charts yet") : Localized.string("No genre matches")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary)
            } else {
                ExploreDirectoryGrid(items: keys.map { k in
                    let n = graph.descendantCount(of: k)
                    return ExploreDirectoryItem(id: k, title: graph.name(k), subtitle: n > 0 ? Localized.plural(n, one: "%@ subgenre", other: "%@ subgenres") : nil) { model.openGenre(k) }
                })
            }
        }
    }
}

/// One genre's charts in one page, then its subgenres and parents as cards. A genre with no chart of its own (only subgenres with one) shows just those.
struct ExploreGenreChartsPage: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let id: String

    private var key: String { ExploreGenreID.key(of: id) ?? ExploreProviderGenres.key(of: model.genreName(id) ?? id) }
    private var gid: String { ExploreGenreID.id(key: key) }

    var body: some View {
        let graph = model.genreGraph, name = graph.name(key)
        let kinds = ExploreGenreCharts.types(forKey: key, registry: model.capabilities)
        let subs = graph.children(of: key), parents = graph.parents(of: key).filter { graph.isNavigable($0) }
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            if kinds.isEmpty && subs.isEmpty {
                MusicEmptyState(glyph: .emptySearch, title: Localized.string("No chart for %@ yet", name), message: Localized.string("None of the sources that are on has a chart for this genre."), compact: true)
            }
            ExploreKindChartPage(model: model, hub: hub, kinds: kinds, memory: "genre|" + key, languages: [], genre: gid, contextName: name) {
                if kinds.isEmpty && !subs.isEmpty {
                    Text(Localized.string("%@ has no chart of its own. Its subgenres do.", name)).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
                }
                if !subs.isEmpty { genreRow(Localized.string("Subgenres"), subs, graph) }
                if !parents.isEmpty { genreRow(Localized.string("Parent genres"), parents, graph) }
            }
        }
        .onAppear { model.loadGenreRegistry(); model.noteRecent(genre: gid) }
    }

    private func genreRow(_ title: String, _ keys: [String], _ graph: ExploreGenreGraph) -> some View {
        ExploreShelf(title: title, state: .content) {
            ExploreCardRow {
                ForEach(keys, id: \.self) { k in
                    let n = graph.descendantCount(of: k)
                    ExploreCategoryCard(title: graph.name(k), subtitle: n > 0 ? Localized.plural(n, one: "%@ subgenre", other: "%@ subgenres") : nil, seed: k) { model.openGenre(k) }
                }
            }
        }
    }
}
