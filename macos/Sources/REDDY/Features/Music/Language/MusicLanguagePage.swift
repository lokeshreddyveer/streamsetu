import SwiftUI

// A language's page: what that language's music is, found everywhere there is something to find. Top and new songs, albums, singers, music directors, the films and the actors, playlists, and the
// other languages of the same countries. Each source fills its own part as it answers, and a part with nothing in it is left out. The same page for every language.

@MainActor @Observable
final class MusicLanguageModel {
    let language: MusicLanguage
    private(set) var data = MusicLanguageHubData()
    private(set) var loading = true
    private var started = false

    init(language: MusicLanguage) { self.language = language }

    /// Starts the load once; a second call while it runs or after it finished does nothing (`reload` starts it again).
    func load(hub: MusicHub) async {
        guard !started else { return }
        started = true
        await run(hub: hub)
        // A load cut short (the page was left while it ran) is not a finished one: the next visit asks again, keeping what had arrived meanwhile.
        if Task.isCancelled { started = false; loading = true }
    }

    func reload(hub: MusicHub) async {
        // Try again asks the sources again: the kept release pool of this language is let go first.
        if let id = hub.registry.searchableMetadata?.info.id { await MusicFreshPoolStore.shared.forget(MusicLanguageHub.poolKey(providerID: id, language: language, sourcesOn: hub.registry.enabledIDs)) }
        data = MusicLanguageHubData(); loading = true
        await run(hub: hub)
    }

    private func run(hub: MusicHub) async {
        let source = MusicLanguageHub.forApp(provider: hub.registry.searchableMetadata, lastFM: MusicLastFMTags(), tmdb: MusicFilmTMDBGate.shared.fetch, sourcesOn: hub.registry.enabledIDs)
        let me = self
        await source.load(language) { part in await MainActor.run { me.data.apply(part) } }
        guard !Task.isCancelled else { return }
        loading = false
        let d = data, name = language.rawValue
        MusicDebugLog.log("language", "\(name): songs \(d.songs.count), new \(d.newSongs.count), albums \(d.albums.count), singers \(d.singers.count), films \(d.films.count), people \(d.people.count), playlists \(d.playlists.count), missing \(d.missing.keys.sorted())")
    }
}

/// Which pages a language leads to and which sections its page has, in order. Pure.
enum MusicLanguageLayout {
    enum Section: String, CaseIterable, Sendable { case songs, fresh, newSongs, albums, singers, composers, films, actors, directors, playlists }

    static let songPreview = 8

    /// The sections with something in them, in the order they are shown.
    static func sections(_ d: MusicLanguageHubData) -> [Section] {
        var out: [Section] = []
        if !d.songs.isEmpty { out.append(.songs) }
        if !d.fresh.isEmpty { out.append(.fresh) }
        if !d.albums.isEmpty { out.append(.albums) }
        if !d.singers.isEmpty { out.append(.singers) }
        if !d.composers.isEmpty { out.append(.composers) }
        if !d.films.isEmpty { out.append(.films) }
        if !d.actors.isEmpty { out.append(.actors) }
        if !d.newSongsNotInTop.isEmpty { out.append(.newSongs) }
        if !d.directors.isEmpty { out.append(.directors) }
        if !d.playlists.isEmpty { out.append(.playlists) }
        return out
    }

    /// The language page id a route carries, and the language it names.
    static let routePrefix = "language:"
    static func routeID(_ l: MusicLanguage) -> String { routePrefix + l.rawValue }
    static func language(routeID id: String) -> MusicLanguage? { id.hasPrefix(routePrefix) ? MusicLanguage(rawValue: String(id.dropFirst(routePrefix.count))) : nil }

    /// Other languages worth a link: the ones spoken in the same countries, the person's own, then the first-class ones; never this one, each once.
    static func related(to l: MusicLanguage, own: [MusicLanguage] = [], limit: Int = 12) -> [MusicLanguage] {
        var seen: Set<MusicLanguage> = [l, .latin]
        var out: [MusicLanguage] = []
        func add(_ x: MusicLanguage) { if seen.insert(x).inserted { out.append(x) } }
        for c in l.countries { MusicLanguageCatalog.languages(ofCountry: c).forEach(add) }
        own.forEach(add)
        MusicLanguage.allCases.prefix(14).forEach(add)
        return Array(out.prefix(limit))
    }
}

struct MusicLanguagePage: View {
    let hub: MusicHub
    @State private var model: MusicLanguageModel
    @State private var expanded: Set<String> = []
    @State private var gridWidth: CGFloat = 0
    @Environment(\.musicLayoutClass) private var cls

    init(hub: MusicHub, language: MusicLanguage) {
        self.hub = hub
        _model = State(initialValue: MusicLanguageModel(language: language))
    }

    private var l: MusicLanguage { model.language }
    private var data: MusicLanguageHubData { model.data }

    var body: some View {
        MusicScreen(title: l.displayName, scrollKey: MusicLanguageLayout.routeID(l), trailing: { backButton }, content: {
            hero
            sections
        })
        .task { await model.load(hub: hub) }
    }

    private var backButton: some View {
        Button { hub.nav.back() } label: { EmptyView() }
            .buttonStyle(.plain).frame(width: 0, height: 0).opacity(0).accessibilityHidden(true).keyboardShortcut(.cancelAction).atlas("control.music.languageBack")
    }

    // MARK: hero

    private var category: MusicCategory {
        MusicCategory(name: l.displayName, kind: .language, target: .search(MusicCategoryCatalogue.languageQuery(l.englishName)), language: l, stableName: l.englishName)
    }

    private var hero: some View {
        let shape = RoundedRectangle(cornerRadius: MusicCorner.panel, style: .continuous)
        let songs = data.playable
        return Color.clear
            .frame(height: MusicExploreHero.height(for: cls))
            .overlay { MusicCategoryArt(category: category) }
            .overlay { LinearGradient(colors: [MusicInk.scrim(.heavy), MusicInk.scrim(.light)], startPoint: .leading, endPoint: .trailing) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: MusicSpace.xs) {
                    Text(Localized.string("Language")).musicText(.caption).foregroundStyle(MusicInk.onArtworkSecondary)
                    Text(verbatim: l.displayName).musicText(.page).foregroundStyle(MusicInk.onArtwork).lineLimit(2).accessibilityAddTraits(.isHeader)
                    if let own = l.nativeName, own.lowercased() != l.displayName.lowercased() { Text(verbatim: own).musicText(.section).foregroundStyle(MusicInk.onArtworkSecondary) }
                    HStack(spacing: MusicSpace.xs) {
                        Button { hub.play(songs, at: 0, sourceName: l.displayName) } label: { Label(Localized.string("Play"), systemImage: "play.fill") }
                            .musicButton(.hero, size: .large).disabled(songs.isEmpty).accessibilityLabel(Localized.string("Play %@", l.displayName)).atlas("control.music.languagePlay")
                        Button { hub.playShuffled(songs, sourceName: l.displayName) } label: { Label(Localized.string("Shuffle"), systemImage: "shuffle") }
                            .musicButton(.secondary, size: .large).disabled(songs.isEmpty).accessibilityLabel(Localized.string("Shuffle %@", l.displayName)).atlas("control.music.languageShuffle")
                    }
                }
                .padding(MusicSpace.xl)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(ColorTokens.line, lineWidth: 0.75))
            .accessibilityElement(children: .contain)
    }

    // MARK: sections

    @ViewBuilder private var sections: some View {
        let shown = MusicLanguageLayout.sections(data)
        VStack(alignment: .leading, spacing: MusicSpace.xl) {
            ForEach(shown, id: \.self) { section in sectionView(section) }
            if model.loading { loadingRow }
            else if shown.isEmpty { empty }
            notes
            moreLanguages
        }
        .musicReadWidth($gridWidth)
    }

    private var loadingRow: some View {
        HStack(spacing: MusicSpace.xs) { ProgressView().controlSize(.small); Text(Localized.string("Finding %@ music…", l.displayName)).musicText(.caption).foregroundStyle(ColorTokens.textSecondary) }
            .accessibilityElement(children: .combine)
    }

    private var empty: some View {
        MusicEmptyState(glyph: .emptySearch, title: Localized.string("Nothing found for %@ yet", l.displayName),
                        message: Localized.string("The sources that are on had no music for this language. Try again, or switch another source on in Music settings."),
                        actionTitle: Localized.string("Try again")) { Task { await model.reload(hub: hub) } }
    }

    /// A part that could not be loaded is said quietly, once, instead of hiding that something is missing.
    @ViewBuilder private var notes: some View {
        let gone = data.missing.keys.sorted()
        if !model.loading, !gone.isEmpty, !data.isEmpty {
            Text(Localized.string("Not available right now: %@.", gone.joined(separator: ", "))).musicText(.caption).foregroundStyle(ColorTokens.textTertiary)
        }
    }

    @ViewBuilder private func sectionView(_ s: MusicLanguageLayout.Section) -> some View {
        switch s {
        case .songs: songsSection(Localized.string("Top songs"), data.songs, key: "songs")
        case .newSongs: songsSection(Localized.string("More new songs"), data.newSongsNotInTop, key: "new")
        case .fresh: MusicNewReleasesSection(hub: hub, title: Localized.string("New releases"), pool: data.fresh)
        case .albums: block(Localized.string("Albums")) { grid(data.albums, id: \.uid) { MusicCard(album: $0, hub: hub, width: nil) } }
        case .singers: block(Localized.string("Singers and artists")) { grid(data.singers, id: \.uid) { MusicCard(artist: $0, hub: hub, width: nil) } }
        case .playlists: block(Localized.string("Playlists")) { grid(data.playlists, id: \.uid) { MusicCard(playlist: $0, hub: hub, width: nil) } }
        case .films: block(Localized.string("Films")) { grid(data.films, id: \.id) { f in filmCard(f) } }
        case .composers: block(Localized.string("Music directors")) { grid(data.composers, id: \.id) { personCard($0, caption: Localized.string("Music director")) } }
        case .actors: block(Localized.string("Actors")) { grid(data.actors, id: \.id) { personCard($0, caption: Localized.string("Actor")) } }
        case .directors: block(Localized.string("Directors")) { grid(data.directors, id: \.id) { personCard($0, caption: Localized.string("Director")) } }
        }
    }

    private func block<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: MusicSpace.xs) { MusicSectionTitle(title: title); content() }
    }

    @ViewBuilder private func songsSection(_ title: String, _ list: [MusicTrack], key: String) -> some View {
        let open = expanded.contains(key)
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            MusicSectionTitle(title: title)
            MusicChartSongs(hub: hub, tracks: open ? list : Array(list.prefix(MusicAvailabilityPolicy.candidatePool(forVisible: MusicLanguageLayout.songPreview))), chartID: "language:" + l.rawValue + ":" + key,
                            capacity: open ? nil : MusicLanguageLayout.songPreview, continuousNumbers: true)
            if !open, list.count > MusicLanguageLayout.songPreview {
                Button(Localized.string("Show all %@ songs", "\(list.count)")) { expanded.insert(key) }
                    .buttonStyle(.plain).musicText(.caption).foregroundStyle(ColorTokens.textSecondary).frame(minHeight: MusicTokens.hitTarget).hoverHighlight().atlas("control.music.languageShowAllSongs")
            }
        }
    }

    private func grid<T, V: View>(_ items: [T], id: KeyPath<T, some Hashable>, @ViewBuilder card: @escaping (T) -> V) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: MusicSpace.md, alignment: .top), count: MusicCategoryLayout.columns(width: gridWidth, cls: cls)), alignment: .leading, spacing: MusicSpace.lg) {
            ForEach(items, id: id) { card($0) }
        }
    }

    // MARK: films and people (each leads somewhere)

    private func filmCard(_ f: MusicFilmCredit) -> some View {
        MusicGraphFilmCard(title: f.title, year: f.year, subtitle: Localized.string("Songs from the film"), imageRef: f.posterPath.map { MusicLanguageFilms.imageAddress($0, size: "w342") }) {
            hub.open(.genre(MusicBrowseGenre(id: "search:" + f.title + " songs", name: f.title)))
        }
    }

    private func personCard(_ p: MusicLangPerson, caption: String) -> some View {
        MusicGraphCastCard(name: p.person.name, roleCaption: caption, imageRef: p.person.photoURL, detail: Localized.plural(p.films, one: "%@ film", other: "%@ films")) { Task { await open(p) } }
    }

    /// An actor opens their page; a composer or director opens their artist page on the music source when it has one, else the songs found under their name.
    private func open(_ p: MusicLangPerson) async {
        if p.role == .actor {
            let film = data.films.first?.title ?? ""
            hub.open(.actor(MusicActorRoute(person: p.person, language: l.code, providerID: hub.registry.activeMetadata?.id ?? "", filmTitle: film)))
            return
        }
        if let provider = hub.registry.activeMetadata,
           let hit = (try? await provider.searchArtists(p.person.name, page: nil).items)?.first(where: { MusicLanguageHub.same($0.name, p.person.name) }) {
            hub.open(artist: hit)
        } else {
            hub.open(.genre(MusicBrowseGenre(id: "search:" + p.person.name, name: p.person.name)))
        }
    }

    // MARK: other languages

    @ViewBuilder private var moreLanguages: some View {
        let others = MusicLanguageLayout.related(to: l, own: MusicTastePreferences.shared.prefs.languageSet.sorted { $0.rawValue < $1.rawValue })
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: MusicSpace.xs) {
                MusicSectionTitle(title: Localized.string("More languages"))
                MusicHorizontalScroll {
                    HStack(spacing: MusicSpace.xs) {
                        ForEach(others, id: \.self) { o in
                            Button { hub.open(.genre(MusicBrowseGenre(id: MusicLanguageLayout.routeID(o), name: o.displayName))) } label: { Text(verbatim: o.displayName).musicText(.caption) }
                                .musicButton(.secondary, size: .compact).accessibilityLabel(o.displayName).atlas("control.music.languageMoreChip")
                        }
                    }
                }
            }
        }
    }
}
