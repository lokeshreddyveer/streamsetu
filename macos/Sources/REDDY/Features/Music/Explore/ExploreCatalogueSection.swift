import SwiftUI

// The catalogue of a decade, a year or a genre (Section 1.5): albums, songs and artists found by searching MusicBrainz by date and tag, so a category has depth whether or not anything ranks it. Order is the
// search's, not popularity, and the section says "Catalogue" rather than implying a chart.

struct ExploreCatalogueSection: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    var category: ExploreCategory?
    /// A language's catalogue: releases tagged with it (a release's language is what MusicBrainz records for its title and track titles, not what is sung), with era and type filters.
    var language: MusicLanguage?
    /// A specialty hub's scope: its tags (any counts), its release type and its heading.
    var scopeTags: [String] = []
    var baseType: String? = nil
    var heading: String? = nil
    private var isLanguage: Bool { language != nil }
    @State private var kind: ExploreCatalogueKind = .albums
    @State private var showArtists = false
    @State private var type: String?
    @State private var genre: String?
    @State private var era: Int?
    @State private var albums: [MusicAlbum] = []
    @State private var songs: [MusicTrack] = []
    @State private var artists: [MusicArtist] = []
    @State private var tags: [(name: String, count: Int)] = []
    @State private var total = 0
    @State private var loading = false
    /// Counts the loads started: a load that is no longer the latest leaves `loading` and the lists alone (its filter was changed while it ran).
    @State private var loadGen = 0
    @State private var failed = false
    @State private var finished = false
    @State private var loadedKey = ""
    @State private var noNew = false
    @State private var restored = false
    @State private var window = 90
    @State private var instrumental: Bool?
    @State private var nothing = false
    @State private var newReleases: [MusicAlbum] = []

    private func base(offset: Int) -> ExploreCatalogueQuery {
        var q = ExploreCatalogueQuery(genre: genre, type: type, offset: offset)
        q.instrumental = instrumental
        q.tags = scopeTags
        if q.type == nil { q.type = baseType }
        if let l = language {
            q.language = ExploreScope.musicBrainzCode(for: l)
            if kind == .newReleases { q.recentDays = window; if let c = category, c.kind == .genre { q.genre = c.name }; return q }
            if let category {
                // a genre, decade or year inside this language
                switch category.kind {
                case .decade: let y = Int(category.key) ?? 0; q.fromYear = y; q.toYear = min(y + 9, ExploreCategoryCatalog.currentYear)
                case .year: q.fromYear = Int(category.key); q.toYear = q.fromYear
                case .genre: q.genre = category.name; if let e = era { q.fromYear = e; q.toYear = min(e + 9, ExploreCategoryCatalog.currentYear) }
                case .mood, .activity: q.genre = category.name
                }
                return q
            }
            if let e = era { q.fromYear = e; q.toYear = min(e + 9, ExploreCategoryCatalog.currentYear) } else { q.fromYear = model.eraStart ?? 1950; q.toYear = ExploreCategoryCatalog.currentYear }
            return q
        }
        guard let category else {
            if kind == .newReleases { q.recentDays = window; return q }
            if let e = era { q.fromYear = e; q.toYear = min(e + 9, ExploreCategoryCatalog.currentYear) }
            return q
        }
        if kind == .newReleases { q.recentDays = window; if category.kind == .genre { q.genre = category.name }; return q }
        switch category.kind {
        case .decade: let y = Int(category.key) ?? 0; q.fromYear = y; q.toYear = min(y + 9, ExploreCategoryCatalog.currentYear)
        case .year: q.fromYear = Int(category.key); q.toYear = q.fromYear
        case .mood, .activity: q.genre = category.name   // the name as a tag users gave releases
        case .genre: q.genre = category.name; if let e = era { q.fromYear = e; q.toYear = min(e + 9, ExploreCategoryCatalog.currentYear) }
        default: break
        }
        return q
    }
    /// New releases are offered where there is a way to find them: a genre or a language, and the current decade or year (a past one has none).
    private var offersNew: Bool {
        if noNew { return false }
        if isLanguage { return true }   // release periods (today, this week, this month, upcoming) for the language's releases
        guard let category else { return !scopeTags.isEmpty || baseType != nil }
        switch category.kind {
        case .genre: return true
        case .decade: return Int(category.key).map { $0 + 9 >= ExploreCategoryCatalog.currentYear } ?? false
        case .year: return Int(category.key) == ExploreCategoryCatalog.currentYear
        default: return false
        }
    }
    private var token: String { [(category?.id ?? "") + (language?.rawValue ?? ""), kind.rawValue, type ?? "", genre ?? "", era.map(String.init) ?? "", String(window), scopeTags.joined(separator: ","), baseType ?? "", instrumental.map { $0 ? "i" : "v" } ?? ""].joined(separator: "|") }

    private func load(more: Bool) {
        // "Show more" waits for the load in flight; a new filter (not `more`) starts afresh and the load it replaces is ignored when it ends.
        guard !loading || !more else { return }
        loadGen += 1
        let gen = loadGen
        loading = true; failed = false
        let q = base(offset: more ? (kind == .albums ? albums.count : kind == .songs ? songs.count : newReleases.count) : 0), k = kind, t = token
        Task {
            do {
                let page = try await model.catalogueLoader(q, k)
                guard t == token, gen == loadGen else { return }
                if k == .newReleases { newReleases = more ? newReleases + page.albums.filter { a in !newReleases.contains { $0.id == a.id } } : page.albums }
                else if k == .albums {
                    albums = more ? albums + page.albums.filter { a in !albums.contains { $0.id == a.id } } : page.albums
                    if !more { artists = page.artists; tags = page.tags } else { for a in page.artists where !artists.contains(where: { $0.name == a.name }) { artists.append(a) } }
                } else { songs = more ? songs + page.songs.filter { s in !songs.contains { $0.id == s.id } } : page.songs }
                total = page.total; finished = page.albums.count + page.songs.count < ExploreCatalogue.pageSize || (k == .newReleases && newReleases.count >= page.total)
            } catch {
                guard t == token, gen == loadGen else { return }
                if k == .newReleases && !more { noNew = true; kind = .albums; loading = false; return }
                if !more { albums = []; songs = []; artists = []; newReleases = []; if isTagOnly { nothing = true } }
                failed = !more; finished = true
            }
            loading = false; loadedKey = t
        }
    }

    private func years() -> [Int] {
        guard let category, category.kind == .decade, let d = Int(category.key) else { return [] }
        return (d...(d + 9)).filter { $0 <= ExploreCategoryCatalog.currentYear }
    }

    private var viewKey: String { (category?.id ?? "") + (language?.rawValue ?? "") + scopeTags.joined(separator: ",") + (baseType ?? "") }
    private var isTagOnly: Bool { category?.kind == .mood || category?.kind == .activity }
    private func remember() {
        model.catalogueViews[viewKey] = .init(kind: kind.rawValue, showArtists: showArtists, type: type, genre: genre, era: era, window: window, instrumental: instrumental)
    }
    /// Puts back what this catalogue was showing; true when that changes what is asked (the token change then loads it).
    private func restore() -> Bool {
        guard !restored else { return false }
        restored = true
        guard let v = model.catalogueViews[viewKey] else { return false }
        let before = token
        kind = ExploreCatalogueKind(rawValue: v.kind) ?? .albums; showArtists = v.showArtists; type = v.type; genre = v.genre; era = v.era; window = v.window; instrumental = v.instrumental
        return before != token
    }

    var body: some View {
        if isTagOnly && nothing { EmptyView() } else { content_ }
    }

    private var content_: some View {
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            if !years().isEmpty {
                ExploreShelf(title: Localized.string("Years")) {
                    ExploreCardRow { ForEach(years(), id: \.self) { y in ExplorePill(title: String(y), active: false, opensMenu: false, link: true) { model.push(language.map { .languageCategory($0.rawValue, ExploreCategoryKind.year.rawValue, String(y)) } ?? .category(ExploreCategoryKind.year.rawValue, String(y))) } } }
                }
            }
            ExploreShelf(title: isTagOnly ? Localized.string("Releases tagged “%@”", category?.name ?? "") : (heading ?? Localized.string("Catalogue"))) {
                VStack(alignment: .leading, spacing: MusicSpace.md) {
                    MusicChipFlow(spacing: MusicSpace.sm) {
                        ExplorePill(title: Localized.string("Albums"), active: kind == .albums && !showArtists, opensMenu: false) { kind = .albums; showArtists = false }
                        if !isLanguage { ExplorePill(title: Localized.string("Songs"), active: kind == .songs, opensMenu: false) { kind = .songs; showArtists = false } }
                        ExplorePill(title: Localized.string("Artists"), active: showArtists, opensMenu: false) { kind = .albums; showArtists = true }
                        if offersNew { ExplorePill(title: Localized.string("New releases"), active: kind == .newReleases, opensMenu: false) { kind = .newReleases; showArtists = false } }
                        if kind == .newReleases { windowMenu }
                        if (kind == .albums && !showArtists) || kind == .newReleases { typeMenu }
                        if kind != .newReleases || category != nil, [.genre, .mood, .activity].contains(category?.kind) { instrumentalMenu }
                        if !isLanguage, category?.kind != .genre, !tags.isEmpty, kind == .albums { genreMenu }
                        if ((category?.kind == .genre) || (isLanguage && category == nil) || (category == nil && !isLanguage && (!scopeTags.isEmpty || baseType != nil))) && kind != .newReleases { eraMenu }
                    }
                    ExploreActiveFilters(chips: chips, clearAll: clearAll)
                    content
                }
            }
        }
        .onAppear { let changed = restore(); model.loadEraRange(); if !changed && loadedKey != token { load(more: false) } }
        .onChange(of: showArtists) { _, _ in remember() }
        #if DEBUG
        .onChange(of: model.debugCatalogueFilter) { _, v in
            guard let v else { return }
            let parts = v.split(separator: ":").map(String.init)
            switch parts.first ?? "" { case "type": type = parts.count > 1 ? parts[1] : nil; case "era": era = parts.count > 1 ? Int(parts[1]) : nil; case "instrumental": instrumental = true; case "window": window = parts.count > 1 ? Int(parts[1]) ?? 90 : 90; default: break }
            model.debugCatalogueFilter = nil
        }
        .onChange(of: model.debugCatalogueTab) { _, v in
            guard let v else { return }
            switch v { case "songs": kind = .songs; showArtists = false; case "artists": kind = .albums; showArtists = true; case "new": kind = .newReleases; showArtists = false; default: kind = .albums; showArtists = false }
            model.debugCatalogueTab = nil
        }
        #endif
        .onChange(of: token) { _, _ in remember(); albums = []; songs = []; newReleases = []; finished = false; load(more: false) }
    }

    private var typeNames: [String?: String] { [nil: Localized.string("All types"), "album": Localized.string("Albums"), "single": Localized.string("Singles"), "ep": Localized.string("EPs"), "live": Localized.string("Live"), "compilation": Localized.string("Compilations"), "soundtrack": Localized.string("Soundtracks")] }

    /// The filters that are on, as removable chips (a default choice never is one).
    private var chips: [ExploreActiveFilters.Chip] {
        var c: [ExploreActiveFilters.Chip] = []
        if let t = type { c.append(.init(id: "type", title: typeNames[t] ?? t, remove: { type = nil })) }
        if let g = genre { c.append(.init(id: "genre", title: g.capitalized, remove: { genre = nil })) }
        if let e = era { c.append(.init(id: "era", title: String(e) + "s", remove: { era = nil })) }
        if kind == .newReleases, window != 90 { c.append(.init(id: "window", title: window < 0 ? Localized.string("Upcoming") : window == 1 ? Localized.string("Today") : window == 7 ? Localized.string("This week") : Localized.string("This month"), remove: { window = 90 })) }
        if instrumental == true { c.append(.init(id: "instrumental", title: Localized.string("Instrumental"), remove: { instrumental = nil })) }
        return c
    }
    private func clearAll() { type = nil; genre = nil; era = nil; window = 90; instrumental = nil }

    private var typeMenu: some View {
        Menu {
            Button(Localized.string("All types")) { type = nil }.atlas("control.music.exploreCatalogueFilter")
            Button(Localized.string("Albums")) { type = "album" }.atlas("control.music.exploreCatalogueFilter")
            Button(Localized.string("Singles")) { type = "single" }.atlas("control.music.exploreCatalogueFilter")
            Button(Localized.string("EPs")) { type = "ep" }.atlas("control.music.exploreCatalogueFilter")
            Button(Localized.string("Live")) { type = "live" }.atlas("control.music.exploreCatalogueFilter")
            Button(Localized.string("Compilations")) { type = "compilation" }.atlas("control.music.exploreCatalogueFilter")
            Button(Localized.string("Soundtracks")) { type = "soundtrack" }.atlas("control.music.exploreCatalogueFilter")
        } label: {
            let names: [String?: String] = [nil: Localized.string("All types"), "album": Localized.string("Albums"), "single": Localized.string("Singles"), "ep": Localized.string("EPs"), "live": Localized.string("Live"), "compilation": Localized.string("Compilations"), "soundtrack": Localized.string("Soundtracks")]
            ExploreDropdownLabel(title: names[type] ?? "", active: type != nil)
        }
            .exploreDropdown().atlas("control.music.exploreCatalogueFilter")
    }

    private var windowMenu: some View {
        let options: [(Int, String)] = [(1, Localized.string("Today")), (7, Localized.string("This week")), (30, Localized.string("This month")), (90, Localized.string("Last 90 days")), (-90, Localized.string("Upcoming"))]
        return Menu {
            ForEach(options, id: \.0) { o in Button(o.1) { window = o.0 }.atlas("control.music.exploreCatalogueFilter") }
        } label: { ExploreDropdownLabel(title: options.first { $0.0 == window }?.1 ?? "", active: window != 90) }.exploreDropdown().atlas("control.music.exploreCatalogueFilter")
    }

    /// Only "instrumental" is offered: a release with no instrumental tag is unknown, not vocal, so there is no Vocal choice.
    private var instrumentalMenu: some View {
        Menu {
            Button(Localized.string("All music")) { instrumental = nil }.atlas("control.music.exploreCatalogueFilter")
            Button(Localized.string("Instrumental")) { instrumental = true }.atlas("control.music.exploreCatalogueFilter")
        } label: { ExploreDropdownLabel(title: instrumental == true ? Localized.string("Instrumental") : Localized.string("All music"), active: instrumental == true) }.exploreDropdown().atlas("control.music.exploreCatalogueFilter")
    }

    private var genreMenu: some View {
        Menu {
            Button(Localized.string("All genres")) { genre = nil }.atlas("control.music.exploreCatalogueFilter")
            ForEach(tags, id: \.name) { t in Button(t.name.capitalized) { genre = t.name }.atlas("control.music.exploreCatalogueFilter") }
        } label: { ExploreDropdownLabel(title: genre?.capitalized ?? Localized.string("All genres"), active: genre != nil) }.exploreDropdown().atlas("control.music.exploreCatalogueFilter")
    }

    private var eraMenu: some View {
        let decades = stride(from: ExploreCategoryCatalog.currentYear / 10 * 10, through: model.eraStart ?? 1950, by: -10).map { $0 }
        return Menu {
            Button(Localized.string("All eras")) { era = nil }.atlas("control.music.exploreCatalogueFilter")
            ForEach(decades, id: \.self) { d in Button(String(d) + "s") { era = d }.atlas("control.music.exploreCatalogueFilter") }
        } label: { ExploreDropdownLabel(title: era.map { String($0) + "s" } ?? Localized.string("All eras"), active: era != nil) }.exploreDropdown().atlas("control.music.exploreCatalogueFilter")
    }

    @ViewBuilder private var content: some View {
        if loading && (kind == .songs ? songs.isEmpty : kind == .newReleases ? newReleases.isEmpty : (showArtists ? artists.isEmpty : albums.isEmpty)) { ExploreShelfSkeleton() }
        else if failed { ExploreCollectionsMessage(text: Localized.string("Nothing found for this yet."), retry: { load(more: false) }) }
        else if showArtists {
            LazyVGrid(columns: MusicLayout.gridColumns, alignment: .leading, spacing: MusicSpace.md) { ForEach(Array(artists.enumerated()), id: \.offset) { MusicCard(result: .artist($0.element), hub: hub) } }
        } else if kind == .newReleases {
            LazyVGrid(columns: MusicLayout.gridColumns, alignment: .leading, spacing: MusicSpace.md) { ForEach(newReleases, id: \.uid) { MusicCard(result: .album($0), hub: hub) } }
            more
        } else if kind == .albums {
            LazyVGrid(columns: MusicLayout.gridColumns, alignment: .leading, spacing: MusicSpace.md) { ForEach(albums, id: \.uid) { MusicCard(result: .album($0), hub: hub) } }
            more
        } else {
            LazyVStack(spacing: 0) { ForEach(Array(songs.enumerated()), id: \.element.uid) { i, t in MusicTrackRow(track: t, index: i, queue: songs, hub: hub) } }
            more
        }
    }

    @ViewBuilder private var more: some View {
        if !finished { Button(Localized.string("Show more")) { load(more: true) }.musicButton(.secondary, size: .compact).disabled(loading).atlas("control.music.exploreCatalogueFilter") }
    }
}
