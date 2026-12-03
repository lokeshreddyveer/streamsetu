import SwiftUI

// The Search screen's additions: the filter bar, the In Your Library shelf, podcasts (Shows and Episodes), and the recently viewed results. They read what the search model already holds;
// none of them asks a source for anything of its own except the podcast directory in the Podcasts scope, and the filters never ask anyone.

extension MusicSearchKind {
    /// The tabs a scope offers: the same words, narrowed to what that place can answer.
    static func tabs(for scope: MusicSearchScope) -> [MusicSearchKind] {
        switch scope {
        case .everything: [.all, .songs, .artists, .albums, .films, .playlists, .podcasts]
        case .music, .local: [.all, .songs, .artists, .albums, .films, .playlists]
        case .library: [.all, .songs, .artists, .albums, .playlists]
        case .podcasts: []
        }
    }
}

extension MusicRecentlyViewed.Item {
    static func make(_ r: MusicRoute, now: Date = Date()) -> MusicRecentlyViewed.Item? {
        switch r {
        case .album(let a): return .init(kind: .album, id: a.uid, title: a.title, subtitle: a.artists.first?.name ?? "", thumbnail: a.thumbnails.last?.url, at: now)
        case .artist(let a): return .init(kind: .artist, id: a.uid, title: a.name, subtitle: "", thumbnail: a.thumbnails.last?.url, at: now)
        case .playlist(let p): return .init(kind: .playlist, id: p.uid, title: p.name, subtitle: "", thumbnail: p.thumbnails.last?.url, at: now)
        default: return nil
        }
    }
    static func make(track t: MusicTrack, now: Date = Date()) -> MusicRecentlyViewed.Item {
        .init(kind: .song, id: t.uid, title: t.title, subtitle: t.artistLine, thumbnail: t.thumbnails.last?.url, at: now)
    }
}

// MARK: filters

struct MusicSearchFilterBar: View {
    let model: MusicSearchModel

    var body: some View {
        let f = model.filters, o = model.options
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            HStack(spacing: MusicSpace.xs) {
                Menu {
                    if !o.languages.isEmpty {
                        Menu(Localized.string("Language")) {
                            ForEach(o.languages, id: \.self) { l in
                                Button(name(l)) { model.filters.language = (model.filters.language == l ? nil : l) }.atlas("control.music.searchFilterLanguageChoice")
                            }
                        }.atlasCovers("control.music.searchFilterLanguage")
                    }
                    if !o.genres.isEmpty {
                        Menu(Localized.string("Genre")) {
                            ForEach(o.genres.prefix(30), id: \.self) { g in
                                Button(g.capitalized) { model.filters.genre = (model.filters.genre == g ? nil : g) }.atlas("control.music.searchFilterGenreChoice")
                            }
                        }.atlasCovers("control.music.searchFilterGenre")
                    }
                    if !o.releaseTypes.isEmpty {
                        Menu(Localized.string("Release type")) {
                            ForEach(o.releaseTypes, id: \.self) { t in
                                Button(Self.typeTitle(t)) { model.filters.releaseType = (model.filters.releaseType == t ? nil : t) }.atlas("control.music.searchFilterTypeChoice")
                            }
                        }.atlasCovers("control.music.searchFilterType")
                    }
                    if let years = o.years, years.lowerBound < years.upperBound {
                        Menu(Localized.string("Year")) {
                            ForEach(Array(decades(years)), id: \.self) { d in
                                Button(Localized.string("%@s", String(d))) { model.filters.yearFrom = d; model.filters.yearTo = d + 9 }.atlas("control.music.searchFilterYearChoice")
                            }
                        }.atlasCovers("control.music.searchFilterYear")
                    }
                    Divider()
                    Toggle(Localized.string("Favorites"), isOn: Bindable(model).filters.favorites).atlas("control.music.searchFilterFavorites")
                    Toggle(Localized.string("Downloaded"), isOn: Bindable(model).filters.downloaded).atlas("control.music.searchFilterDownloaded")
                    Toggle(Localized.string("In Your Library"), isOn: Bindable(model).filters.inLibrary).atlas("control.music.searchFilterInLibrary")
                    if o.hasExplicit || f.explicit {
                        Toggle(Localized.string("Explicit"), isOn: Bindable(model).filters.explicit).atlas("control.music.searchFilterExplicit")
                    }
                } label: {
                    Label(f.isActive ? Localized.string("Filters (%@)", String(f.chips.count)) : Localized.string("Filters"), systemImage: "line.3.horizontal.decrease.circle")
                }
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel(Localized.string("Filter results")).atlas("control.music.searchFilters")
                if f.isActive {
                    Button(Localized.string("Clear All")) { model.filters.clear() }.musicButton(.tertiary, size: .compact)
                        .accessibilityLabel(Localized.string("Clear all filters")).atlas("control.music.searchFiltersClear")
                }
                Spacer(minLength: 0)
            }
            if f.isActive {
                MusicChipFlow(spacing: MusicSpace.xs) {
                    ForEach(f.chips) { chip in
                        Button { model.filters.remove(chip) } label: {
                            HStack(spacing: 4) { Text(verbatim: title(chip)); Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                        }
                        .musicButton(.secondary, size: .compact).accessibilityLabel(Localized.string("Remove filter %@", title(chip))).atlas("control.music.searchFilterChip")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func name(_ raw: String) -> String { MusicLanguage(rawValue: raw)?.displayName ?? raw }
    private func decades(_ r: ClosedRange<Int>) -> StrideThrough<Int> { stride(from: (r.upperBound / 10) * 10, through: (r.lowerBound / 10) * 10, by: -10) }

    static func typeTitle(_ t: String) -> String {
        switch t {
        case "single": Localized.string("Singles"); case "ep": Localized.string("EPs"); case "compilation": Localized.string("Compilations")
        case "live": Localized.string("Live"); case "soundtrack": Localized.string("Soundtracks"); default: Localized.string("Albums")
        }
    }

    private func title(_ chip: MusicSearchFilters.Chip) -> String {
        switch chip {
        case .language(let l): name(l)
        case .genre(let g): g.capitalized
        case .releaseType(let t): Self.typeTitle(t)
        case .years(let a, let b): a == b ? String(a) : "\(a)–\(b)"
        case .favorites: Localized.string("Favorites")
        case .downloaded: Localized.string("Downloaded")
        case .inLibrary: Localized.string("In Your Library")
        case .explicit: Localized.string("Explicit")
        }
    }
}

// MARK: In Your Library

/// What Your Library holds for the words, under All and Music: a few songs and one row of artists, albums and playlists. Local only.
struct MusicSearchLibraryShelf: View {
    let hub: MusicHub
    let hits: MusicLibrarySearch.Hits
    let capacity: Int

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.sm) {
            MusicSectionTitle(title: Localized.string("In Your Library"))
            if !hits.tracks.isEmpty {
                MusicTrackList(hub: hub, tracks: Array(hits.tracks.prefix(4)), showsTools: false, numbered: false, hasMore: false, loadingMore: false, loadMore: {}, retry: {})
            }
            let cards = hits.artists.count + hits.albums.count + hits.playlists.count
            if cards > 0 {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: MusicSpace.md, alignment: .top), count: max(2, capacity)), alignment: .leading, spacing: MusicSpace.lg) {
                    ForEach(hits.artists.prefix(capacity), id: \.uid) { MusicCard(artist: $0, hub: hub, width: nil) }
                    ForEach(hits.albums.prefix(capacity), id: \.uid) { MusicCard(album: $0, hub: hub, width: nil) }
                    ForEach(hits.playlists.prefix(capacity), id: \.uid) { MusicCard(playlist: $0, hub: hub, width: nil) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: podcasts

/// Shows and Episodes from the podcast directory. Opening either opens the show inside Podcasts; nothing here plays, queues or counts toward music.
struct MusicSearchPodcasts: View {
    let hub: MusicHub
    let model: MusicSearchModel
    let capacity: Int
    var preview = false

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.sm) {
            if !preview {
                MusicQuietChoice(label: Localized.string("Show"), options: MusicPodcastKind.allCases, title: { $0.title }, selection: Bindable(model).podcastKind)
            }
            switch model.podcastState {
            case .loading? where !model.hasPodcastResults:
                VStack(alignment: .leading, spacing: MusicSpace.sm) { ForEach(0..<4, id: \.self) { _ in MusicSkeletonRow() } }
                    .musicSkeletonShimmer().accessibilityElement().accessibilityLabel(Localized.string("Loading"))
            case .failed(let m)? where !model.hasPodcastResults:
                MusicErrorView(message: m) { model.retryPodcasts() }
            default:
                if (preview || model.podcastKind == .shows) { shows } else { episodes }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var shows: some View {
        let list = preview ? Array(model.podcastShows.prefix(capacity)) : model.podcastShows
        if list.isEmpty, model.podcastState != nil, !preview {
            MusicEmptyState(symbol: "mic", title: Localized.string("No podcast shows found"), message: Localized.string("Check the spelling, or try the Episodes list."))
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: MusicSpace.md, alignment: .top), count: max(2, capacity)), alignment: .leading, spacing: MusicSpace.lg) {
                ForEach(list, id: \.feedURL) { show in
                    MusicCard(title: show.title, subtitle: show.author, thumbs: show.artwork.map { [MusicThumbnail(url: $0.absoluteString)] } ?? [], width: nil) { open(show) }
                }
            }
        }
    }

    @ViewBuilder private var episodes: some View {
        if model.podcastEpisodes.isEmpty, model.podcastState != nil {
            MusicEmptyState(symbol: "mic", title: Localized.string("No podcast episodes found"), message: Localized.string("Check the spelling, or try the Shows list."))
        } else {
            VStack(alignment: .leading, spacing: MusicSpace.xxs) {
                ForEach(model.podcastEpisodes) { e in
                    Button { open(e.show) } label: {
                        HStack(spacing: MusicSpace.sm) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: e.title).musicText(.body).foregroundStyle(ColorTokens.textPrimary).lineLimit(2)
                                Text(verbatim: [e.show.title, e.published.map { $0.formatted(date: .abbreviated, time: .omitted) }].compactMap { $0 }.joined(separator: " · "))
                                    .musicText(.caption).foregroundStyle(ColorTokens.textSecondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if let ms = e.durationMs, ms > 0 { Text(verbatim: Self.minutes(ms)).musicText(.caption).foregroundStyle(ColorTokens.textTertiary) }
                        }
                        .padding(.vertical, MusicSpace.xs).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(Localized.string("%1$@, %2$@", e.title, e.show.title)).atlas("control.music.searchPodcastEpisode")
                }
            }
        }
    }

    private func open(_ show: PodcastSubscription) {
        hub.openPodcasts()
        PodcastsHub.shared.open(show)
    }

    static func minutes(_ ms: Int64) -> String { Localized.string("%@ min", String(max(1, Int(ms / 60_000)))) }
}

// MARK: recently viewed

struct MusicSearchRecentlyViewed: View {
    let hub: MusicHub
    let model: MusicSearchModel

    var body: some View {
        let items = model.viewed.items
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: MusicSpace.xs) {
                HStack {
                    Spacer()
                    Button(Localized.string("Clear")) { model.clearViewed() }.musicButton(.tertiary, size: .compact)
                        .accessibilityLabel(Localized.string("Clear recently viewed")).atlas("control.music.searchClearRecentlyViewed")
                }
                MusicShelf(title: Localized.string("Recently viewed")) {
                    ForEach(items) { item in
                        MusicCard(title: item.title, subtitle: item.subtitle.isEmpty ? nil : item.subtitle, thumbs: item.thumbnail.map { [MusicThumbnail(url: $0)] } ?? [], round: item.kind == .artist, width: MusicCardGeometry.defaultWidth) { open(item) }
                            .contextMenu {
                                Button(Localized.string("Remove from Recently Viewed")) { model.removeViewed(item) }.atlas("control.music.searchRemoveViewed")
                            }
                            .atlasCovers("control.music.searchRemoveViewed")
                    }
                }
                Text("Recently viewed stays on this Mac.").musicText(.caption).foregroundStyle(ColorTokens.textTertiary)
            }
        }
    }

    /// Opens what was viewed from its stored identity: provider, id and name. The page loads itself; nothing is guessed.
    private func open(_ item: MusicRecentlyViewed.Item) {
        let parts = item.id.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        switch item.kind {
        case .album: hub.open(.album(MusicAlbum(id: parts[1], providerID: parts[0], title: item.title, artists: item.subtitle.isEmpty ? [] : [MusicArtistRef(id: "", name: item.subtitle)])))
        case .artist: hub.open(.artist(MusicArtist(id: parts[1], providerID: parts[0], name: item.title)))
        case .playlist: hub.open(.playlist(MusicPlaylist(id: parts[1], providerID: parts[0], name: item.title)))
        case .song, .film, .podcast: model.useRecent(item.title)
        }
    }
}
