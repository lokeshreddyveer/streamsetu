import SwiftUI

/// What tapping a Listen Now item does. Songs and mixes play; albums, artists, playlists and films open. Everything goes through `hub.play`,
/// `hub.open` and `MusicEntityActions`, as on the other pages.
@MainActor
enum MusicHomeActions {
    static func entity(of item: HomeItem) -> MusicEntity? {
        switch item.kind {
        case .track: return item.track.map { .track($0) }
        case .album: return item.album.map { .album($0) }
        case .artist: return item.artist.map { .artist($0) }
        case .playlist:
            if let p = item.playlist { return .playlist(p) }
            if let id = item.localPlaylistID { return .playlist(MusicPlaylist(id: id.uuidString, providerID: MusicStatsRules.localProviderID, name: item.title, thumbnails: item.thumbnails)) }
            return nil
        case .mix, .entity: return nil
        }
    }

    /// For an artist: the subject the picture sources are asked with: the artist (its source and id), a singer or group, and albums of theirs the person played. Nothing for the other kinds (they derive their own).
    static func artworkSubject(of item: HomeItem) -> MusicArtworkSubject? {
        guard item.kind == .artist, let a = item.artist else { return nil }
        var s = MusicArtworkSubject.derive(a)
        s.roles = [.singer, .group]
        s.works = Array((item.works ?? []).prefix(4))
        return s
    }

    /// What a tile calls its item: a song by its clean title (no "(Official Video)", no "Full Video Song | Film | Singer"), the same name every other page of Music shows.
    static func shownTitle(of item: HomeItem) -> String { item.track.flatMap { MusicDisplayTitle.display(for: $0)?.title } ?? item.title }
    static func shownSubtitle(of item: HomeItem) -> String? {
        if let t = item.track { let line = t.displayArtistLine; return line.isEmpty ? (item.subtitle.isEmpty ? nil : item.subtitle) : line }
        return item.subtitle.isEmpty ? nil : item.subtitle
    }

    /// The tap on a tile.
    static func tap(_ item: HomeItem, queue: [MusicTrack], hub: MusicHub) {
        MusicDebugLog.log("home", "tile tapped: \(item.kind.rawValue) '\(item.title)'")
        switch item.kind {
        case .track:
            guard let t = item.track else { return }
            if let i = queue.firstIndex(where: { $0.uid == t.uid }) { hub.play(queue, at: i) } else { hub.play([t], at: 0) }
        case .mix: playMix(item, hub: hub)
        default: open(item, hub: hub)
        }
    }

    static func open(_ item: HomeItem, hub: MusicHub) {
        if item.kind == .entity, let raw = item.entityRaw, let id = MusicEntityID(rawValue: raw) { hub.open(id); return }
        guard let e = entity(of: item) else { return }
        MusicEntityActions.open(e, hub: hub)
    }

    static func play(_ item: HomeItem, hub: MusicHub) {
        MusicDebugLog.log("home", "play tapped: \(item.kind.rawValue) '\(item.title)'")
        switch item.kind {
        case .mix: playMix(item, hub: hub)
        case .entity: open(item, hub: hub)
        case .playlist where item.localPlaylistID != nil:
            if let id = item.localPlaylistID, let p = hub.library.playlist(id: id), !p.tracks.isEmpty { hub.play(p.tracks, at: 0, sourceName: p.name, sourceID: p.sourceID) }
        default:
            guard let e = entity(of: item) else { return }
            Task { await MusicEntityActions.play(e, hub: hub) }
        }
    }

    static func playMix(_ item: HomeItem, hub: MusicHub, shuffled: Bool = false) {
        guard !item.mixTracks.isEmpty else { return }
        if shuffled { hub.playShuffled(item.mixTracks, sourceName: item.title) } else { hub.play(item.mixTracks, at: 0, sourceName: item.title) }
    }

    static func startRadio(_ item: HomeItem, hub: MusicHub) {
        MusicDebugLog.log("home", "radio from \(item.kind.rawValue) '\(item.title)'")
        guard let e = entity(of: item) else { return }
        Task { await MusicEntityActions.startRadio(e, hub: hub) }
    }
}

/// A square artwork tile (round for an artist) with a title and a line under it. It wraps the shared card, so the hover stroke, the play disc, the
/// context menu and the drag are the same as everywhere; a mix, which has no page of its own, gets the same look and a play disc of its own.
struct MusicHomeTile: View {
    let item: HomeItem
    let hub: MusicHub
    var width: CGFloat? = MusicCardGeometry.defaultWidth
    /// The songs a song tile plays from (the shelf it sits on).
    var queue: [MusicTrack] = []

    var body: some View {
        switch item.kind {
        case .mix: MusicHomeMixTile(item: item, hub: hub, width: width)
        default:
            MusicCard(title: MusicHomeActions.shownTitle(of: item), subtitle: MusicHomeActions.shownSubtitle(of: item), thumbs: item.kind == .artist ? MusicArtistPortrait.portraits(item.thumbnails) : item.thumbnails,
                      round: item.kind == .artist, width: width, entity: MusicHomeActions.entity(of: item), hub: hub, subject: MusicHomeActions.artworkSubject(of: item), lastResort: item.fallbackArt ?? [],
                      // a song's Play disc plays from the shelf, like the tile itself
                      playAction: item.kind == .track ? { MusicHomeActions.tap(item, queue: queue, hub: hub) } : nil) {
                MusicHomeActions.tap(item, queue: queue, hub: hub)
            }
            .atlas("control.music.homeTile")
        }
    }
}

/// A mix: the cover of its first song, its name, its artists. Tap or the disc plays it; the menu plays it shuffled, next or in the queue.
private struct MusicHomeMixTile: View {
    let item: HomeItem
    let hub: MusicHub
    var width: CGFloat?
    @State private var hovering = false
    @Environment(\.reddyAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        MusicCard(title: item.title, subtitle: item.subtitle.isEmpty ? nil : item.subtitle, thumbs: item.thumbnails, width: width, entity: nil, hub: hub, subject: item.mixTracks.first.map { MusicArtworkSubject.derive($0) }) {
            MusicHomeActions.tap(item, queue: [], hub: hub)
        }
        .overlay(alignment: .top) {
            // sized by the card's own width: a square that fits, never fills
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .bottomTrailing) {
                    Button { MusicHomeActions.playMix(item, hub: hub) } label: {
                        Image(systemName: "play.fill").font(MusicTokens.iconMedium).foregroundStyle(ColorTokens.onAccent(accent))
                            .frame(width: MusicTokens.hitTarget + MusicSpace.xs, height: MusicTokens.hitTarget + MusicSpace.xs)
                            .background(accent, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(MusicSpace.sm)
                    .opacity(hovering ? 1 : 0).allowsHitTesting(hovering)
                    .accessibilityLabel(Localized.string("Play %@", item.title)).atlas("control.music.homeTilePlay")
                }
        }
        .onHover { hovering = $0 }
        .musicAnimation(.hover, reduce: reduceMotion, value: hovering)
        // The menu's actions for VoiceOver and the keyboard (the Play disc above shows only while the pointer is over the card).
        .accessibilityAction(named: Localized.string("Play")) { MusicHomeActions.playMix(item, hub: hub) }
        .accessibilityAction(named: Localized.string("Shuffle")) { MusicHomeActions.playMix(item, hub: hub, shuffled: true) }
        .accessibilityAction(named: Localized.string("Play next")) { _ = hub.player.playNext(item.mixTracks, from: item.title) }
        .accessibilityAction(named: Localized.string("Add to queue")) { _ = hub.player.enqueue(item.mixTracks, from: item.title) }
        .contextMenu {
            Button(Localized.string("Play"), systemImage: "play.fill") { MusicHomeActions.playMix(item, hub: hub) }.atlas("control.music.homeMixPlay")
            Button(Localized.string("Shuffle"), systemImage: "shuffle") { MusicHomeActions.playMix(item, hub: hub, shuffled: true) }.atlas("control.music.homeMixShuffle")
            Button(Localized.string("Play next"), systemImage: "text.insert") { if hub.player.playNext(item.mixTracks, from: item.title) { MusicToasts.shared.success(Localized.string("Playing next.")) } }.atlas("control.music.homeMixPlayNext")
            Button(Localized.string("Add to queue"), systemImage: "text.append") { if hub.player.enqueue(item.mixTracks, from: item.title) { MusicToasts.shared.success(Localized.string("Added to the queue.")) } }.atlas("control.music.homeMixQueue")
        }
        .atlas("control.music.homeTile")
    }
}
