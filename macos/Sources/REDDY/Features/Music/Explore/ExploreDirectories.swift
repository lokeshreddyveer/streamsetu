import SwiftUI

/// One entry of a directory: a name, a quiet line, a colour seed and what it opens.
struct ExploreDirectoryItem: Identifiable {
    let id: String
    let title: String
    var subtitle: String?
    var seed: String? = nil
    var kind: ExploreCardKind = .generic
    let action: () -> Void
}

/// A directory of cards in an adaptive grid. Names wrap, never clip. The caller filters; this only lays them out.
struct ExploreDirectoryGrid: View {
    let items: [ExploreDirectoryItem]
    @Environment(\.exploreLayout) private var layout
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: layout.isCompact ? 150 : 180, maximum: 260), spacing: layout.cardSpacing, alignment: .top)], alignment: .leading, spacing: layout.cardSpacing) {
            ForEach(items) { ExploreCategoryCard(title: $0.title, subtitle: $0.subtitle, seed: $0.seed ?? $0.id, action: $0.action, width: nil, kind: $0.kind) }
        }
    }
}

/// A page above the tab it was opened from: a back control with the path, then the page.
struct ExploreRouteHeader: View {
    @Bindable var model: ExploreModel
    let title: String
    let parent: String

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            Button { model.pop() } label: { Label(parent, systemImage: "chevron.backward") }.buttonStyle(.plain).foregroundStyle(ColorTokens.accentText).font(Typography.bodyMedium).exploreKeyboardFocus(corner: 6) { model.pop() }
                .atlas("control.music.exploreBack").accessibilityLabel(Localized.string("Back to %@", parent))
            Text(verbatim: title).font(Typography.pageTitle).accessibilityAddTraits(.isHeader)
            Divider().opacity(0.5)
        }
    }
}

/// Every nested page of Explore, drawn by one switch.
struct ExploreRouteView: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let route: ExploreRoute

    var body: some View {
        switch route {
        case .languages: ExploreLanguageDirectory(model: model, hub: hub)
        case .language(let id): ExploreLanguageDetail(model: model, hub: hub, id: id).id(id)
        case .genres: ExploreGenreDirectory(model: model, parentID: nil)
        case .genre(let id): ExploreGenreChartsPage(model: model, hub: hub, id: id)
        case .languageCharts(let raw): ExploreLanguageChartsPage(model: model, hub: hub, raw: raw).id(raw)
        case .moods: ExploreMoodDirectory(model: model, hub: hub)
        case .eras: ExploreEraDirectory(hub: hub, model: model)
        case .country(let code): ExploreCountryPage(model: model, hub: hub, region: code)
        case .newReleases: ExploreReleasesPage(model: model, hub: hub)
        case .category(let kind, let key): if let k = ExploreCategoryKind(rawValue: kind) { ExploreCategoryPage(model: model, hub: hub, kind: k, key: key).id(kind + key) }
        case .languageCategory(let lang, let kind, let key): if let l = MusicLanguage(rawValue: lang), let k = ExploreCategoryKind(rawValue: kind) { ExploreLanguageCategoryPage(model: model, hub: hub, language: l, kind: k, key: key).id(lang + kind + key) }
        case .chart(let selection): ExploreChartDetailPage(model: model, hub: hub, selection: selection).id(ExploreChartID(selection).raw)
        case .specialty(let id, let lang): ExploreSpecialtyPage(model: model, hub: hub, hubID: id, languageRaw: lang.isEmpty ? nil : lang).id(id + lang)
        case .composer(let id, let name): ExploreComposerPage(model: model, hub: hub, id: id, name: name).id(id)
        case .work(let id, let name): ExploreWorkPage(model: model, hub: hub, id: id, name: name).id(id)
        case .instrument(let id, let name): ExploreInstrumentPage(model: model, hub: hub, id: id, name: name).id(id)
        case .categoryDirectory(let kind): if let k = ExploreCategoryKind(rawValue: kind) { ExploreCategoryDirectory(model: model, kind: k) }
        case .collectionDirectory(let shelf, let facet): ExploreCollectionsDirectory(model: model, hub: hub, shelf: shelf, facetKey: facet).id(shelf.rawValue + facet)
        case .collection(let raw): ExploreCollectionDetail(model: model, hub: hub, id: ExploreCollectionID(raw: raw)).id(raw)
        }
    }
}

// MARK: languages

struct ExploreLanguageDirectory: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    enum Scope: CaseIterable { case all, preferred, ownList }
    @State private var scope: Scope = .all
    @State private var query = ""

    private var items: [ExploreDirectoryItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let preferred = Set(model.pins.languages + model.selection.languages)
        let own = Set(model.languagesWithOwnList.map(\.rawValue))
        return ExploreScope.languages
            .filter { scope == .all || (scope == .preferred && preferred.contains($0.rawValue)) || (scope == .ownList && own.contains($0.rawValue)) }
            .filter { q.isEmpty || $0.displayName.lowercased().contains(q) || $0.englishName.lowercased().contains(q) || (ExploreTabs.nativeName($0) ?? "").lowercased().contains(q) || ($0.code ?? "") == q }
            .sorted { (preferred.contains($0.rawValue) ? 0 : 1, $0.displayName) < (preferred.contains($1.rawValue) ? 0 : 1, $1.displayName) }
            .map { l in
                ExploreDirectoryItem(id: l.rawValue, title: ExploreTabs.nativeName(l) ?? l.displayName, subtitle: ExploreTabs.nativeAndEnglishBelow(l), kind: .language) { model.push(.language(l.rawValue)) }
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.md) {
            Color.clear.frame(height: 0).onAppear { if model.languagesStartPreferred { scope = .preferred; model.languagesStartPreferred = false } }
            ExploreSearchField(prompt: Localized.string("Search language, native name or alias"), text: $query).atlas("control.music.exploreLanguageSearch")
            ExploreSegmented(items: Scope.allCases, selection: scope, title: { switch $0 { case .all: Localized.string("All"); case .preferred: Localized.string("Preferred"); case .ownList: Localized.string("Own list") } }, select: { scope = $0 }, atlasID: "control.music.exploreDirectoryScope")
            let list = items
            if list.isEmpty { Text(Localized.string("No language matches")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) } else { ExploreDirectoryGrid(items: list) }
            Text(Localized.string("Every language is listed, whether or not a source has a list for it: those marked Verified songs are found by checking the songs of a chart one by one.")).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
        }
    }
}

// MARK: genres

struct ExploreGenreDirectory: View {
    @Bindable var model: ExploreModel
    let parentID: String?
    @State private var query = ""
    enum Order: CaseIterable { case popular, alphabetical, recent }
    @State private var order: Order = .popular

    private var items: [ExploreDirectoryItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var out: [ExploreDirectoryItem] = []
        let source = q.isEmpty ? (parentID.map { model.chartSubgenres(of: $0) } ?? model.topChartGenres) : model.chartGenres.filter { $0.name.lowercased().contains(q) }
        let ordered: [ExploreGenre]
        switch order {
        case .popular: ordered = source
        case .alphabetical: ordered = source.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .recent: ordered = model.recentGenres.compactMap { id in model.chartGenres.first { $0.id == id } }.filter { g in q.isEmpty || g.name.lowercased().contains(q) }
        }
        for g in ordered {
            let kids = model.chartSubgenres(of: g.id).count
            out.append(ExploreDirectoryItem(id: g.id, title: g.name, subtitle: kids > 0 ? Localized.string("%lld subgenres", kids) : nil) { model.openCategory(.genre, name: g.name) { model.push(.genre(g.id)) } })
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.md) {
            ExploreSearchField(prompt: Localized.string("Search genres"), text: $query).atlas("control.music.exploreGenreSearch")
            ExploreSegmented(items: Order.allCases, selection: order, title: { switch $0 { case .popular: Localized.string("Popular"); case .alphabetical: Localized.string("A–Z"); case .recent: Localized.string("Recently explored") } }, select: { order = $0 }, atlasID: "control.music.exploreDirectoryScope")
            let list = items
            if list.isEmpty { Text(order == .recent ? Localized.string("The genres you open will appear here.") : Localized.string("No genre matches")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) } else { ExploreDirectoryGrid(items: list) }
            Text(Localized.string("A genre says nothing about the language of its songs.")).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
        }
    }
}

// MARK: moods

struct ExploreMoodDirectory: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    /// The directory of activities (independent of moods) rather than of moods.
    var activities = false
    /// The Moods / All / Recent selector; off where a page shows only moods or only activities (Browse).
    var showsScopes = true
    enum Scope: CaseIterable { case moods, all, recent }
    @State private var scope: Scope = .moods
    @State private var query = ""

    private var items: [ExploreDirectoryItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let everything = (model.categories ?? []) + MusicExploreView.activities
        let cats: [MusicCategory]
        if activities { return MusicExploreView.activities.filter { q.isEmpty || $0.name.lowercased().contains(q) }.map { c in ExploreDirectoryItem(id: c.id, title: c.name, subtitle: nil) { model.noteRecent(mood: c.id); model.openCategory(.activity, name: c.name) { ExploreTabs.openCategory(c, hub: hub) } } } }
        switch scope {
        case .moods: cats = (model.categories ?? []).filter { $0.kind == .mood }
        case .all: cats = model.categories ?? []
        case .recent: cats = model.recentMoods.compactMap { id in everything.first { $0.id == id } }
        }
        return cats.filter { q.isEmpty || $0.name.lowercased().contains(q) }.map { c in
            ExploreDirectoryItem(id: c.id, title: c.name, subtitle: nil) { model.noteRecent(mood: c.id); model.openCategory(.mood, name: c.name) { ExploreTabs.openCategory(c, hub: hub) } }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.md) {
            ExploreSearchField(prompt: Localized.string("Search moods and activities"), text: $query).atlas("control.music.exploreMoodSearch")
            if showsScopes { ExploreSegmented(items: Scope.allCases, selection: scope, title: { switch $0 { case .moods: Localized.string("Moods and activities"); case .all: Localized.string("All genres and moods"); case .recent: Localized.string("Recently explored") } }, select: { scope = $0 }, atlasID: "control.music.exploreDirectoryScope") }
            let list = items
            if list.isEmpty { Text(Localized.string("Nothing matches")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) } else { ExploreDirectoryGrid(items: list) }
        }
        .onAppear { if model.categories == nil { model.loadCategories() } }
    }
}

// MARK: eras

struct ExploreEraDirectory: View {
    let hub: MusicHub
    @Bindable var model: ExploreModel
    enum Scope: CaseIterable { case decades, years }
    @State private var scope: Scope = .decades

    /// How many years back the directory reaches: a rolling span from today, so no year is written into the app.
    static let spanYears = 75

    /// From the oldest decade of the span to the current one, worked out from the date.
    private var items: [ExploreDirectoryItem] {
        let thisYear = Calendar.current.component(.year, from: Date()), first = thisYear - Self.spanYears
        let labels = scope == .decades ? stride(from: thisYear / 10 * 10, through: first / 10 * 10, by: -10).map { "\($0)s" } : stride(from: thisYear, through: first, by: -1).map { String($0) }
        return labels.map { l in ExploreDirectoryItem(id: l, title: l, subtitle: nil, kind: .era) { model.openDecade(Int(l.dropLast()) ?? 0) { hub.open(.genre(MusicBrowseGenre(id: "search:" + l + " hits", name: l))) } } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.md) {
            ExploreSegmented(items: Scope.allCases, selection: scope, title: { $0 == .decades ? Localized.string("Decades") : Localized.string("Years") }, select: { scope = $0 }, atlasID: "control.music.exploreDirectoryScope")
            ExploreDirectoryGrid(items: items)
            // musical periods are not calendar decades: the registry's verified styles of classical music
            let periods = ExploreSpecialty.descendants(of: ["classical"], in: model.genreRegistry, depth: 1)
            if !periods.isEmpty {
                ExploreShelf(title: Localized.string("Styles of classical music"), subtitle: Localized.string("Includes the classical traditions of many regions, not only periods of Western music."), state: .content) {
                    MusicChipFlow(spacing: MusicSpace.sm) { ForEach(periods, id: \.id) { g in ExplorePill(title: g.name.capitalized, active: false, opensMenu: false, link: true) { model.push(.category(ExploreCategoryKind.genre.rawValue, ExploreCategoryCatalog.key(g.name))) } } }
                }
            }
            Text(Localized.string("Releases of the era, by their release date. This is not a chart of the era.")).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
        }
    }
}

// MARK: places

/// A country's overview: the languages listed for it, then its charts, songs, albums, artists and releases (the same shelves as Discover, for that place), then its country music section.
struct ExploreCountryPage: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    let region: String
    @State private var musicOpen = false

    private var languages: [MusicLanguage] { MusicLanguageCatalog.languages(ofCountry: region).filter { $0 != .latin }.prefix(8).map { $0 } }

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            ExploreCountryChartsPage(model: model, hub: hub, region: region)
            if !languages.isEmpty {
                ExploreShelf(title: Localized.string("Languages spoken in %@", MusicDiscoveryRegion.name(region))) {
                    ExploreCardRow { ForEach(languages, id: \.rawValue) { l in ExploreCategoryCard(title: l.displayName, subtitle: l.displayName == l.englishName ? nil : l.englishName, seed: l.rawValue) { model.push(.language(l.rawValue)) } } }
                }
            }
            if hub.registry.activeMetadata != nil, !MusicCountryMusic.languages(region: region).isEmpty {
                Button(musicOpen ? Localized.string("Hide music in the languages of %@", MusicDiscoveryRegion.name(region)) : Localized.string("Music in the languages of %@", MusicDiscoveryRegion.name(region))) { musicOpen.toggle() }
                    .buttonStyle(.plain).foregroundStyle(ColorTokens.accentText).atlas("control.music.exploreShowAll")
                if musicOpen { MusicCountryMusicSection(hub: hub, region: region) }
            }
        }
    }
}

@MainActor extension ExploreRoute {
    /// What the page is called, for its header and for the back control of a page opened from it.
    func title(_ model: ExploreModel) -> String {
        switch self {
        case .languages: Localized.string("Languages")
        case .language(let id): MusicLanguage(rawValue: id)?.displayName ?? Localized.string("Languages")
        case .genres: Localized.string("Genres")
        case .genre(let id): model.genreName(id) ?? Localized.string("Genres")
        case .languageCharts(let raw): MusicLanguage(rawValue: raw)?.displayName ?? Localized.string("Languages")
        case .moods: Localized.string("Moods and activities")
        case .eras: Localized.string("Music through the years")
        case .country(let code): MusicDiscoveryRegion.name(code)
        case .newReleases: Localized.string("New releases")
        case .category(let kind, let key): ExploreCategoryKind(rawValue: kind).flatMap { k in ExploreCategoryCatalog.category(k, key: key, in: model.collections, registry: model.genreRegistry, earliestDecade: model.eraStart)?.name } ?? Localized.string("Genres")
        case .languageCategory(let lang, let kind, let key): (ExploreCategoryKind(rawValue: kind).flatMap { k in ExploreCategoryCatalog.category(k, key: key, in: model.collections, registry: model.genreRegistry, earliestDecade: model.eraStart)?.name } ?? key) + " · " + (MusicLanguage(rawValue: lang)?.displayName ?? "")
        case .chart(let s): s.type == .songs ? Localized.string("Top songs") : s.type == .albums ? Localized.string("Top albums") : s.type == .playlists ? Localized.string("Top playlists") : Localized.string("Top artists")
        case .specialty(let id, let lang): (ExploreSpecialty.hub(id)?.title ?? id) + (lang.isEmpty ? "" : " · " + (MusicLanguage(rawValue: lang)?.displayName ?? ""))
        case .composer(_, let name), .work(_, let name), .instrument(_, let name): name
        case .categoryDirectory(let kind): ExploreCategoryKind(rawValue: kind)?.title ?? ""
        case .collectionDirectory(let shelf, let facet): ExploreCollectionFacet(key: facet) == .overview ? (DiscoverRegistry.descriptor(shelf.sectionID)?.title ?? "") : ExploreCollectionFacet(key: facet).title
        case .collection(let raw): model.collection(ExploreCollectionID(raw: raw))?.title ?? Localized.string("Featured collections")
        }
    }
}

/// Countries as a compact directory: the name, what is known about its charts, and a pin. A place's cards are small because there are two hundred and fifty of them.
struct ExploreCountryList: View {
    @Bindable var model: ExploreModel
    let codes: [String]
    @Environment(\.exploreLayout) private var layout

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: layout.isCompact ? 160 : 210, maximum: 320), spacing: MusicSpace.xs, alignment: .top)], alignment: .leading, spacing: MusicSpace.xs) {
            ForEach(codes, id: \.self) { code in
                let known = model.knownChartSources(region: code)
                HStack(spacing: MusicSpace.xs) {
                    Button { model.push(.country(code)) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: MusicDiscoveryRegion.name(code)).font(Typography.bodyMedium).lineLimit(1)
                            // the sources that serve a place are not listed; only "no chart" when none could
                            if known.isEmpty, !model.hasChartSource(region: code) { Text(Localized.string("no chart")).font(Typography.caption).foregroundStyle(ColorTokens.textTertiary) }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).atlas("control.music.exploreWorldwideCountry")
                    Button { model.togglePin(region: code) } label: { Image(systemName: model.pins.regions.contains(code) ? "pin.fill" : "pin") }
                        .buttonStyle(.plain).foregroundStyle(ColorTokens.textSecondary).atlas("control.music.explorePinRegion").accessibilityLabel(model.pins.regions.contains(code) ? Localized.string("Unpin %@", MusicDiscoveryRegion.name(code)) : Localized.string("Pin %@", MusicDiscoveryRegion.name(code)))
                }
                .padding(.horizontal, MusicSpace.sm).padding(.vertical, 8).frame(minHeight: 56)
                .background(RoundedRectangle(cornerRadius: MusicCorner.control, style: .continuous).fill(ColorTokens.surface))
            }
        }
    }
}
