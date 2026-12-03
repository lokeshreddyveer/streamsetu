import SwiftUI

/// Your Library at a glance: what is pinned, what was saved last, favorite songs and artists, saved albums, playlists, downloaded and imported music. Every shelf reads data the
/// Library already holds, makes no request, and opens the same tab and scope the full list lives in. A section with nothing in it is not drawn.
struct MusicLibraryOverview: View {
    let hub: MusicHub
    let albums: [MusicAlbum]
    let artists: [MusicArtist]
    let imported: [MusicTrack]
    var showAll: (MusicLibraryTab, String?) -> Void
    @Environment(\.musicLayoutClass) private var layoutClass

    private var library: MusicLibrary { hub.library }
    private var downloaded: [MusicTrack] { hub.downloads.items.filter { $0.state == .done }.map(\.track) }
    private var favorites: [MusicTrack] { library.liked.filter { $0.isPodcast != true } }

    private var pinnedEntities: [MusicEntity] {
        let pins = library.pins
        let a = MusicLibraryPins.pinned(albums, kind: .album, pins: pins, key: \.uid).map(MusicEntity.album)
        let r = MusicLibraryPins.pinned(artists, kind: .artist, pins: pins, key: \.uid).map(MusicEntity.artist)
        let p = MusicLibraryPins.pinned(library.playlists.map(playlist), kind: .playlist, pins: pins, key: \.uid).map(MusicEntity.playlist)
        // One list in the person's own order, whatever the kind.
        let by = Dictionary((a + r + p).compactMap { e in MusicLibraryPins.target(e).map { (MusicLibraryPins.key($0.kind, $0.key), e) } }, uniquingKeysWith: { x, _ in x })
        return pins.compactMap { by[$0] }
    }

    private func playlist(_ p: LocalPlaylist) -> MusicPlaylist {
        MusicPlaylist(id: p.id.uuidString, providerID: MusicStatsRules.localProviderID, name: p.name, thumbnails: p.tracks.first?.thumbnails ?? [], trackCount: p.tracks.count)
    }

    private var counts: MusicLibraryOverviewSection.Counts {
        .init(pinned: pinnedEntities.count, saved: favorites.count + library.savedAlbums.count, favoriteSongs: favorites.count,
              favoriteArtists: library.followedArtists.count, savedAlbums: library.savedAlbums.count, playlists: library.playlists.count,
              downloaded: downloaded.count, imported: imported.count)
    }

    var body: some View {
        let visible = MusicLibraryOverviewSection.visible(counts)
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            ForEach(visible) { s in section(s) }
        }
        .atlas("control.music.libraryOverview")
    }

    @ViewBuilder private func section(_ s: MusicLibraryOverviewSection) -> some View {
        let limit = MusicLibraryOverviewSection.previewLimit
        switch s {
        case .pinned:
            shelf(s) { ForEach(pinnedEntities, id: \.key) { e in card(e) } }
                .overlay(alignment: .topTrailing) { arrange }
        case .recentlySaved:
            shelf(s) {
                ForEach(Array(library.savedAlbums.prefix(limit / 2)), id: \.uid) { MusicCard(album: $0, hub: hub) }
                ForEach(Array(favorites.prefix(limit / 2)), id: \.uid) { MusicCard(track: $0, queue: favorites, hub: hub) }
            }
        case .favoriteSongs:
            shelf(s) { ForEach(Array(favorites.prefix(limit)), id: \.uid) { MusicCard(track: $0, queue: favorites, hub: hub) } }
        case .favoriteArtists:
            shelf(s) { ForEach(Array(library.followedArtists.prefix(limit)), id: \.uid) { MusicCard(artist: $0, hub: hub) } }
        case .savedAlbums:
            shelf(s) { ForEach(Array(library.savedAlbums.prefix(limit)), id: \.uid) { MusicCard(album: $0, hub: hub) } }
        case .playlists:
            shelf(s) { ForEach(Array(library.playlists.prefix(limit))) { p in card(.playlist(playlist(p))) } }
        case .downloaded:
            shelf(s) { ForEach(Array(downloaded.prefix(limit)), id: \.uid) { MusicCard(track: $0, queue: downloaded, hub: hub) } }
        case .imported:
            shelf(s) { ForEach(Array(imported.prefix(limit)), id: \.uid) { MusicCard(track: $0, queue: imported, hub: hub) } }
        }
    }

    @ViewBuilder private func card(_ e: MusicEntity) -> some View {
        switch e {
        case .album(let a): MusicCard(album: a, hub: hub)
        case .artist(let a): MusicCard(artist: a, hub: hub)
        case .track(let t): MusicCard(track: t, hub: hub)
        case .playlist(let p):
            if p.providerID == MusicStatsRules.localProviderID, let id = UUID(uuidString: p.id) {
                MusicCard(title: p.name, subtitle: Localized.string("%d songs", p.trackCount ?? 0), thumbs: p.thumbnails, entity: e, hub: hub) { hub.open(.localPlaylist(id)) }
            } else { MusicCard(playlist: p, hub: hub) }
        }
    }

    @ViewBuilder private func shelf<C: View>(_ s: MusicLibraryOverviewSection, @ViewBuilder _ content: () -> C) -> some View {
        if let tab = s.tab {
            MusicShelf(title: s.title, content: content).onSeeAll { showAll(tab, s.scope) }
        } else {
            MusicShelf(title: s.title, content: content)
        }
    }

    /// Reorder or unpin: one menu that lists the pinned items, each with Move Earlier, Move Later and Unpin.
    private var arrange: some View {
        Menu {
            let pins = library.pins
            ForEach(Array(pins.enumerated()), id: \.element) { i, pin in
                if let name = title(for: pin) {
                    Menu(name) {
                        Button(Localized.string("Move Earlier"), systemImage: "arrow.up") { library.movePins(from: IndexSet(integer: i), to: max(0, i - 1)) }.disabled(i == 0).atlas("control.music.libraryPinEarlier")
                        Button(Localized.string("Move Later"), systemImage: "arrow.down") { library.movePins(from: IndexSet(integer: i), to: i + 2) }.disabled(i == pins.count - 1).atlas("control.music.libraryPinLater")
                        Button(Localized.string("Unpin"), systemImage: "pin.slash") { library.unpin(pin) }.atlas("control.music.libraryUnpin")
                    }
                    .atlasCovers("control.music.libraryArrange")
                }
            }
        } label: { Text(Localized.string("Arrange")).musicText(.caption) }
            .menuStyle(.borderlessButton).fixedSize().padding(.trailing, 70).accessibilityLabel(Localized.string("Arrange pinned items")).atlas("control.music.libraryArrange")
    }

    private func title(for pin: String) -> String? {
        guard let t = MusicLibraryPins.split(pin) else { return nil }
        switch t.kind {
        case .album: return albums.first { $0.uid == t.key }?.title
        case .artist: return artists.first { $0.uid == t.key }?.name
        case .playlist: return library.playlists.first { "local:" + $0.id.uuidString == t.key }?.name
        default: return nil
        }
    }
}
