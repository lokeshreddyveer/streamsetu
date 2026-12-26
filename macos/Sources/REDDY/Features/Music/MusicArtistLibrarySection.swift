import SwiftUI

/// "In Your Library" on an artist's page: how many of their songs and albums the person saved, and Play and Shuffle that use only those. Local data only; nothing is requested.
/// It is drawn only when the library holds something by this artist.
struct MusicArtistLibrarySection: View {
    let hub: MusicHub
    let artist: MusicArtist?
    let sourceName: String
    /// Imported files, read from the Local Files source on this Mac (no network). nil until read.
    @State private var imported: [MusicTrack]?
    @State private var identityRevision = 0
    /// What the library holds by this artist, worked out when what it depends on changes (not on every draw of the page).
    @State private var heldBox: MusicArtistLibrary?

    private var inputsKey: String {
        "\(artist?.uid ?? "")|\(hub.library.likedRevision)|\(hub.library.savedAlbums.count)|\(hub.library.followedArtists.count)|\(hub.downloads.items.count)|\(imported?.count ?? -1)|\(identityRevision)"
    }

    var body: some View {
        content
            .task { await load() }
            .task(id: inputsKey) { recompute() }
    }

    private func recompute() {
        guard let artist else { heldBox = nil; return }
        heldBox = MusicArtistLibrary.make(artist: artist,
                                          songs: MusicLibraryStats.librarySongs(liked: hub.library.liked, downloaded: hub.downloads.items.filter { $0.state == .done }.map(\.track), local: imported ?? []),
                                          savedAlbums: hub.library.savedAlbums, followed: hub.library.followedArtists.contains { MusicLibraryIdentity.shared.canonical($0.uid) == MusicLibraryIdentity.shared.canonical(artist.uid) }, favoriteUIDs: Set(hub.library.liked.map(\.uid)))
    }

    @ViewBuilder private var content: some View {
        if artist != nil, let held = heldBox {
            if !held.isEmpty {
                HStack(spacing: MusicSpace.sm) {
                    VStack(alignment: .leading, spacing: MusicSpace.xxs) {
                        MusicSectionTitle(title: Localized.string("In Your Library"))
                        Text(verbatim: line(held)).musicText(.secondary).foregroundStyle(ColorTokens.textSecondary)
                    }
                    Spacer(minLength: MusicSpace.sm)
                    if !held.songs.isEmpty {
                        Button { hub.play(held.songs, at: 0, sourceName: sourceName) } label: { Label(Localized.string("Play Saved"), systemImage: "play.fill") }
                            .musicButton(.secondary, size: .compact).atlas("control.music.artistLibraryPlay")
                        Button { hub.playShuffled(held.songs, sourceName: sourceName) } label: { Label(Localized.string("Shuffle Saved"), systemImage: "shuffle") }
                            .musicButton(.secondary, size: .compact).atlas("control.music.artistLibraryShuffle")
                    }
                }
                .accessibilityElement(children: .contain)
            }
        }
    }

    /// Reads the imported files (Local Files, on this Mac; nothing is requested) and the graph's verified identity of this artist, so imported recordings and the same artist saved
    /// through another provider are counted. Playing them uses the local files; no remote source is asked.
    private func load() async {
        if let artist { _ = await MusicLibraryIdentity.shared.warm([artist.uid] + MusicLibraryIdentity.artistUIDs(of: hub.library.liked), kinds: [.person, .group]); identityRevision &+= 1 }
        guard imported == nil else { return }
        let p = (hub.registry.provider(id: MusicStatsRules.localProviderID) as? LocalFilesProvider) ?? LocalFilesProvider()
        let all = await p.allTracks()
        if !Task.isCancelled { imported = all; _ = await MusicLibraryIdentity.shared.warm(MusicLibraryIdentity.artistUIDs(of: all), kinds: [.person, .group]); identityRevision &+= 1 }
    }

    private func line(_ h: MusicArtistLibrary) -> String {
        var parts: [String] = []
        if h.followed { parts.append(Localized.string("Following")) }
        if !h.songs.isEmpty { parts.append(Localized.plural(h.songs.count, one: "%@ saved song", other: "%@ saved songs")) }
        if !h.albums.isEmpty { parts.append(Localized.plural(h.albums.count, one: "%@ saved album", other: "%@ saved albums")) }
        return parts.joined(separator: " · ")
    }
}
