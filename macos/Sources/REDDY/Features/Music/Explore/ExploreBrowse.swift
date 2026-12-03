import SwiftUI

/// Browse: ways into the catalogue by category, not another chart and not another Discover. Eight sections (Languages, Genres, Moods and activities, Decades and years, Soundtracks, Classical and traditional,
/// Instrumental music, Music cultures); All shows a short shelf of each, and every section is its own directory or page. No country, no filter bar and nothing from the person's listening: a category is the same
/// page for everyone. Each page is the shared one (a language, a category, a specialty hub), so it is reached the same way from Discover, Charts and Worldwide.
struct ExploreBrowseTab: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    typealias Scope = ExploreBrowseSection
    /// The section is the model's, so Back from a category returns to the section it was opened from.
    private var scope: Scope { get { model.browseSection } nonmutating set { model.browseSection = newValue } }
    @State private var query = ""
    @Environment(\.exploreLayout) private var layout

    private func name(_ s: Scope) -> String {
        switch s {
        case .all: Localized.string("All"); case .languages: Localized.string("Languages"); case .genres: Localized.string("Genres")
        case .moods: Localized.string("Moods and activities"); case .eras: Localized.string("Decades and years")
        case .soundtracks: Localized.string("Soundtracks"); case .classical: Localized.string("Classical and traditional"); case .instrumental: Localized.string("Instrumental music"); case .cultures: Localized.string("Music cultures")
        }
    }
    private func shows(_ s: Scope) -> Bool { scope == .all || scope == s }

    private func search(_ words: String, name: String) -> MusicBrowseGenre {
        MusicBrowseGenre(id: "search:" + words, name: name)
    }

    // MARK: the cards of each shelf

    private var languages: [MusicLanguage] {
        var seen = Set<String>(), out: [MusicLanguage] = []
        let first = model.pins.languages.compactMap { MusicLanguage(rawValue: $0) } + model.selection.languageSet
        for l in first + ExploreModel.balancedLanguages where ExploreScope.contains(language: l) && seen.insert(l.rawValue).inserted { out.append(l) }
        return out
    }

    private func languageCard(_ l: MusicLanguage, width: CGFloat? = 190) -> some View {
        ExploreCategoryCard(title: ExploreTabs.nativeName(l) ?? l.displayName, subtitle: ExploreTabs.nativeAndEnglishBelow(l), seed: l.rawValue, action: { model.push(.language(l.rawValue)) }, width: width, kind: .language)
    }

    /// Genres: every genre of the catalogue (the verified registry and what the sources tag), each opening its own category page; that page links to the genre's charts when a source has them.
    private var genreCategories: [ExploreCategory] { ExploreCategoryCatalog.categories(.genre, in: model.collections, registry: model.genreRegistry) }
    private func genreCards() -> [AnyView] {
        genreCategories.prefix(14).map { c in AnyView(ExploreCategoryCardTile(category: c) { model.push(.category(c.kind.rawValue, c.key)) }) }
    }
    private var moodCategories: [MusicCategory] { (model.categories ?? []).filter { $0.kind == .mood } }
    private var activityCategories: [MusicCategory] { MusicExploreView.activities }
    private var decades: [String] {
        let thisDecade = Calendar.current.component(.year, from: Date()) / 10 * 10
        return stride(from: thisDecade, through: thisDecade - 60, by: -10).map { "\($0)s" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: layout.sectionSpacing) {
            VStack(alignment: .leading, spacing: MusicSpace.sm) {
                if scope == .all { ExploreSearchField(prompt: Localized.string("Search categories"), text: $query).atlas("control.music.exploreBrowseSearch") }
                MusicChipFlow(spacing: MusicSpace.xs) { ExploreSegmented(items: Scope.allCases, selection: scope, title: { name($0) }, select: { scope = $0 }, atlasID: "control.music.exploreDirectoryScope") }
            }
            switch scope {
            case .all: if query.trimmingCharacters(in: .whitespaces).isEmpty { shelves } else { results }
            case .languages: ExploreLanguageDirectory(model: model, hub: hub)
            case .genres: ExploreCategoryDirectory(model: model, kind: .genre)
            case .moods: ExploreMoodsAndActivities(model: model, hub: hub)
            case .eras: ExploreEraDirectory(hub: hub, model: model)
            case .soundtracks: ExploreSpecialtyPage(model: model, hub: hub, hubID: "soundtracks")
            case .classical: ExploreSpecialtyPage(model: model, hub: hub, hubID: "classicalAndTraditional")
            case .instrumental:
                note(Localized.string("Songs tagged instrumental. An instrument named in a tag is not a verified performer credit, and a recording with no such tag is not known to have vocals."))
                ExploreSpecialtyPage(model: model, hub: hub, hubID: "instrumental")
            case .cultures:
                note(Localized.string("Styles the music registry places under folk, traditional and classical music. They are styles, not countries or peoples."))
                ExploreSpecialtyPage(model: model, hub: hub, hubID: "cultures")
            }
        }
        .onAppear { if model.categories == nil { model.loadCategories() }; model.loadCollections(); model.loadGenreRegistry(); model.loadEraRange() }
    }

    /// Search: every category that matches, from every kind, in one grid.
    @ViewBuilder private var results: some View {
        let items = searchItems(query.trimmingCharacters(in: .whitespaces).lowercased())
        if items.isEmpty { Text(Localized.string("No category matches")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) } else { ExploreDirectoryGrid(items: items) }
    }

    private func searchItems(_ q: String) -> [ExploreDirectoryItem] {
        var items: [ExploreDirectoryItem] = []
        items += ExploreScope.languages.filter { $0.displayName.lowercased().contains(q) || $0.englishName.lowercased().contains(q) || (ExploreTabs.nativeName($0) ?? "").lowercased().contains(q) }.prefix(12)
            .map { l in ExploreDirectoryItem(id: "lang-" + l.rawValue, title: l.displayName, subtitle: Localized.string("Language")) { model.push(.language(l.rawValue)) } }
        items += genreCategories.filter { $0.name.lowercased().contains(q) }.prefix(24).map { c in ExploreDirectoryItem(id: "genre-" + c.id, title: c.name, subtitle: Localized.string("Genre")) { model.push(.category(c.kind.rawValue, c.key)) } }
        items += (moodCategories + activityCategories).filter { $0.name.lowercased().contains(q) }.map { c in ExploreDirectoryItem(id: "mood-" + c.id, title: c.name, subtitle: moodCategories.contains(c) ? Localized.string("Mood") : Localized.string("Activity")) { model.noteRecent(mood: c.id); model.openCategory(moodCategories.contains(c) ? .mood : .activity, name: c.name) { hub.open(.genre(search(c.name + " songs", name: c.name))) } } }
        items += decades.filter { $0.contains(q) }.map { d in ExploreDirectoryItem(id: "era-" + d, title: d, subtitle: Localized.string("Decade")) { model.openDecade(Int(d.dropLast()) ?? 0) { hub.open(.genre(search(d + " hits", name: d))) } } }
        return items
    }

    private func note(_ text: String) -> some View { Text(verbatim: text).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary) }

    /// A short shelf of each section (the first cards, then Show all, which opens the section). Nothing here is ranked or personal.
    @ViewBuilder private var shelves: some View {
        ExploreShelf(title: Localized.string("Languages"), subtitle: Localized.string("From every part of the world"), onShowAll: { scope = .languages }) {
            ExploreCardRow { ForEach(languages.prefix(16), id: \.rawValue) { languageCard($0) } }
        }
        let genres = genreCards()
        if !genres.isEmpty {
            ExploreShelf(title: Localized.string("Genres"), onShowAll: { scope = .genres }) { ExploreCardRow { ForEach(Array(genres.enumerated()), id: \.offset) { $0.element } } }
        }
        if !moodCategories.isEmpty || !activityCategories.isEmpty {
            ExploreShelf(title: Localized.string("Moods and activities"), onShowAll: { scope = .moods }) {
                ExploreCardRow {
                    ForEach(moodCategories.prefix(8)) { c in ExploreCategoryCard(title: c.name, subtitle: nil, seed: c.id, action: { model.noteRecent(mood: c.id); model.openCategory(.mood, name: c.name) { hub.open(.genre(search(c.name + " songs", name: c.name))) } }, category: c) }
                    ForEach(activityCategories.prefix(6)) { c in ExploreCategoryCard(title: c.name, subtitle: nil, seed: c.id, action: { model.noteRecent(mood: c.id); model.openCategory(.activity, name: c.name) { ExploreTabs.openCategory(c, hub: hub) } }, category: c) }
                }
            }
        }
        ExploreShelf(title: Localized.string("Decades and years"), onShowAll: { scope = .eras }) {
            ExploreCardRow { ForEach(decades, id: \.self) { d in ExploreCategoryCard(title: d, subtitle: nil, seed: d, action: { model.openDecade(Int(d.dropLast()) ?? 0) { hub.open(.genre(search(d + " hits", name: d))) } }, kind: .era) } }
        }
        // the four specialty sections as cards that open them
        ExploreShelf(title: Localized.string("More ways in")) {
            ExploreCardRow {
                ExploreCategoryCard(title: Localized.string("Soundtracks"), subtitle: Localized.string("Film, television and games"), seed: "soundtracks") { scope = .soundtracks }
                ExploreCategoryCard(title: Localized.string("Classical and traditional"), subtitle: Localized.string("Composers, works and traditions"), seed: "classical") { scope = .classical }
                ExploreCategoryCard(title: Localized.string("Instrumental music"), subtitle: Localized.string("Recordings and instruments"), seed: "instrumental") { scope = .instrumental }
                ExploreCategoryCard(title: Localized.string("Music cultures"), subtitle: nil, seed: "cultures") { scope = .cultures }
            }
        }
    }
}

/// Moods and activities in one directory: a selector between the two, search, and the same category page for each.
struct ExploreMoodsAndActivities: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    enum Kind: CaseIterable { case moods, activities }
    @State private var kind: Kind = .moods

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.md) {
            ExploreSegmented(items: Kind.allCases, selection: kind, title: { $0 == .moods ? Localized.string("Moods") : Localized.string("Activities") }, select: { kind = $0 }, atlasID: "control.music.exploreMoodKind")
            ExploreMoodDirectory(model: model, hub: hub, activities: kind == .activities, showsScopes: false).id(kind)
        }
    }
}
