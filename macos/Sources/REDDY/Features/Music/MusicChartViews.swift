import SwiftUI

// The chart pieces of the Music screens: a chart's rows are resolved to playable copies (see `MusicChartResolver`), rows still being looked up show a
// quiet spinner and stay tappable, and a copy that differs from the chart's row says so in a small note. Songs with no copy are simply not listed (no banner, no button): a preview
// is filled from the next songs in order instead (see `MusicChartSession.published`), and a full chart keeps each song's own place.

/// What a row of a chart list is told: its status line and what a tap does (resolve this row first, then play).
struct MusicChartRowHooks {
    var status: MusicChartRowStatus
    var play: @MainActor () -> Void
    /// Every copy of this song the chart listed, preferred first; empty or one entry when there is only one.
    var versions: [MusicChartVersionChoice] = []
    /// Makes a copy the row's copy and plays it.
    var choose: (@MainActor (MusicTrack) -> Void)?
    /// How the song moved since a comparable earlier reading of this chart; nil when there is none.
    var movement: ExploreChartMovement?
    /// The place the source gave this song, shown whatever order or filter the list is in; nil for the session's own numbering.
    var sourceRank: Int?
}

/// Connects the shared chart resolver to this app: the lock, the Never play list, the network rules, the stream checks and the pre-resolver.
@MainActor enum MusicChartBinding {
    private static var boundHub: ObjectIdentifier?

    @discardableResult
    static func resolver(for hub: MusicHub) -> MusicChartResolver {
        let r = MusicCatalogRuntime.shared.charts
        guard boundHub != ObjectIdentifier(hub) else { return r }
        boundHub = ObjectIdentifier(hub)
        var d = MusicChartDependencies.standard()
        let own = d.verifyOwn
        d.gated = { [weak hub] in await MainActor.run { hub?.gated ?? true } }
        d.blacklisted = { [weak hub] t in await MainActor.run { hub?.library.isBlacklisted(t) ?? false } }
        d.online = { await MainActor.run { MusicNetwork.watch.isOnline } }
        d.backgroundAllowed = { await MainActor.run { MusicNetwork.watch.link != .cellular } }
        d.providesAudio = { [weak hub] id in await MainActor.run { hub?.registry.audio.contains { $0.id == id } ?? false } }
        let opens: @Sendable (MusicTrack) async -> Bool = { [weak hub] t in
            guard let hub else { return false }
            let quality = await MainActor.run { hub.library.settings.audioQuality }
            do { _ = try await MusicStreamResolver.withDeadline(7) { try await hub.resolver.resolve(t, quality: quality) }; return true } catch { return false }
        }
        d.verifyOwn = { t in
            if (t.directStreams ?? []).isEmpty { return await opens(t) }
            return await own(t)
        }
        d.verifyTwin = opens
        d.prewarm = { [weak hub] tracks in await MainActor.run { hub?.player.preResolve(tracks) } }
        r.configure(d)
        return r
    }

    static func session(hub: MusicHub, chartID: String, tracks: [MusicTrack] = []) -> MusicChartSession {
        resolver(for: hub).session(chartID: chartID, tracks: tracks)
    }

    /// The chart's own rows carry its name ("Playing from", "Back to"); rows confirmed after Play join the list as its own, never as "Add to queue" rows.
    static func playerHooks(_ hub: MusicHub, chartID: String? = nil) -> MusicChartPlayerHooks {
        let name = Localized.string("Chart")
        return MusicChartPlayerHooks(play: { tracks, i in hub.play(tracks, at: i, sourceName: name, sourceID: chartID) },
                                     enqueue: { hub.player.extendContext($0) },
                                     currentUID: { hub.player.current?.uid },
                                     playShuffled: { hub.playShuffled($0, sourceName: name, sourceID: chartID) },
                                     enqueueShuffled: { hub.player.extendContext($0, shuffled: true) })
    }
}

/// Play and Shuffle for a chart: only verified playable songs are queued, in chart order; later rows join as they are confirmed.
struct MusicChartPlayButtons: View {
    let hub: MusicHub
    let session: MusicChartSession

    var body: some View {
        Button { Task { await session.play(player: MusicChartBinding.playerHooks(hub, chartID: session.chartID)) } } label: { Label("Play", systemImage: "play.fill") }
            .musicButton(.hero, size: .large).disabled(session.entries.isEmpty).accessibilityLabel("Play the chart").atlas("control.music.chartPlay")
        Button {
            Task { await session.play(shuffle: true, player: MusicChartBinding.playerHooks(hub, chartID: session.chartID)) }
        } label: { Label("Shuffle", systemImage: "shuffle") }
            .musicButton(.secondary, size: .large).disabled(session.entries.isEmpty).accessibilityLabel("Shuffle the chart").atlas("control.music.chartShuffle")
    }
}

/// A chart's songs: the note, then the rows. Rows are drawn by the standard track list with chart hooks.
struct MusicChartList: View {
    let hub: MusicHub
    let session: MusicChartSession
    var numbered = true
    /// The album column of the rows: on by default (a chart page), off for a compact preview.
    var showsAlbum = true
    /// Headings above the rows (a full chart page); off for a preview.
    var showsHeader = false
    /// By `ExploreItemKey`; empty when the chart has no comparable earlier reading.
    var movements: [String: ExploreChartMovement] = [:]
    /// By `ExploreItemKey`: the source's place of each song, kept when the list is filtered or reordered. Not used by a preview, which numbers its rows in order.
    var sourceRanks: [String: Int] = [:]
    /// A preview of this many rows, filled from verified songs only (see `MusicChartSession.published`); nil lists every row the chart has.
    var capacity: Int?
    /// Rows numbered 1, 2, 3 ... in the order shown (a collection, not a ranking); off keeps each song's own place.
    var continuousNumbers = false
    var hasMore = false
    var loadingMore = false
    var loadFailed = false
    var loadMore: (() -> Void)?
    var retry: (() -> Void)?
    var emptyMessage = Localized.string("There are no songs here.")

    private var tracks: [MusicTrack] { capacity.map { session.publishedTracks(capacity: $0) } ?? session.shownTracks }

    var body: some View {
        let shown = tracks
        // A preview (capacity) fills its rows from playable songs only, so a song the source ranks between two shown ones can be left out: it numbers its rows
        // 1, 2, 3 ... in the order shown, never 1, 2, 3, 5. A full list keeps each song's own place (its unplayable rows stay, marked).
        let positions: [String: Int] = continuousNumbers || capacity != nil ? Dictionary(shown.enumerated().map { ($1.uid, $0 + 1) }, uniquingKeysWith: { a, _ in a }) : [:]
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            MusicTrackList(hub: hub, tracks: shown, showsTools: false, numbered: numbered, canSort: false, showsAlbumByDefault: showsAlbum,
                           hasMore: hasMore, loadingMore: loadingMore, loadFailed: loadFailed, loadMore: loadMore, retry: retry,
                           emptyMessage: session.isResolving ? Localized.string("Checking which songs can play…") : emptyMessage,
                           showsColumnHeader: showsHeader, chartHooks: { hooks(for: $0, positions: positions) }, onRowVisible: { session.noteVisible(uid: $0.uid, $1) })
        }
        .onChange(of: hub.player.failedUIDs) { old, failed in
            for uid in failed.subtracting(old) { session.noteFailed(uid: uid) }
            for uid in old.subtracting(failed) { session.clearFailed(uid: uid) }
        }
    }

    private func hooks(for t: MusicTrack, positions: [String: Int] = [:]) -> MusicChartRowHooks? {
        guard let e = session.entry(forUID: t.uid) else { return nil }
        let uid = t.uid
        let choices = ([e.original] + e.alternates).map(MusicChartVersionChoice.init)
        let play: @MainActor () -> Void = { Task { await session.play(from: uid, player: MusicChartBinding.playerHooks(hub, chartID: session.chartID)) } }
        var chooser: (@MainActor (MusicTrack) -> Void)?
        if choices.count > 1 {
            chooser = { pick in
                guard session.chooseVersion(rowUID: uid, pick: pick) else { return }
                Task { await session.play(from: pick.uid, player: MusicChartBinding.playerHooks(hub, chartID: session.chartID)) }
            }
        }
        return MusicChartRowHooks(status: e.status, play: play, versions: choices, choose: chooser, movement: movements[ExploreItemKey.key(.track(t))], sourceRank: capacity != nil ? (positions[t.uid] ?? positions[e.original.uid]) : (sourceRanks[ExploreItemKey.key(.track(t))] ?? positions[t.uid] ?? positions[e.original.uid]))
    }
}

/// Loading, error and loaded states of a chart playlist's pages; the session follows the list as pages arrive and stops when the page is left.
struct MusicChartTracks: View {
    let hub: MusicHub
    let list: MusicPagedList<MusicTrack>
    let session: MusicChartSession
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            switch list.state {
            case .idle, .loading: MusicLoadingView().frame(height: 160)
            case .failed(let m): MusicErrorView(message: m) { Task { await list.reload() } }.frame(height: 200)
            case .loaded:
                MusicChartList(hub: hub, session: session, hasMore: list.hasMore, loadingMore: list.loadingMore, loadFailed: list.loadMoreFailed,
                               loadMore: { Task { await list.loadMore() } }, retry: { Task { await list.loadMore() } })
            }
        }
        .task {
            await list.loadIfNeeded()
            session.update(tracks: list.items)
            session.setActive(phase == .active)
            session.start()
        }
        .onChange(of: list.items.count) { _, _ in session.update(tracks: list.items) }
        .onChange(of: phase) { _, p in session.setActive(p == .active) }
        .onDisappear { session.cancel() }
    }
}

/// The small things a chart row adds to a title line: a quiet spinner while it resolves and the note when the copy differs from the chart's row.
struct MusicChartRowAccessory: View {
    let status: MusicChartRowStatus

    var body: some View {
        switch status.phase {
        case .resolving:
            MusicLoadingIcon(size: MusicIconSize.tiny).accessibilityLabel("Checking this song")
        case .ready:
            if let note = status.note {
                Text(verbatim: note).font(Typography.caption).foregroundStyle(ColorTokens.textTertiary).lineLimit(1)
            }
        case .unavailable:
            Image(systemName: "minus.circle").font(MusicTokens.iconSmall).foregroundStyle(ColorTokens.textTertiary)
                .accessibilityLabel(status.reason ?? Localized.string("Not available right now"))
        }
    }
}

/// A plain list of songs on a page (a mood or genre section, a featured list) resolved to verified playable copies, rows in view first.
struct MusicChartSongs: View {
    let hub: MusicHub
    let tracks: [MusicTrack]
    let chartID: String
    var numbered = false
    var showsAlbum = true
    var showsHeader = false
    var movements: [String: ExploreChartMovement] = [:]
    var sourceRanks: [String: Int] = [:]
    /// A preview of this many rows: `tracks` is then the candidate pool (see `MusicAvailabilityPolicy.candidatePool`), and only verified songs are shown, in order, with the space held until they are.
    var capacity: Int?
    var continuousNumbers = false
    @State private var session: MusicChartSession?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let session {
                VStack(alignment: .leading, spacing: MusicSpace.xs) {
                    MusicChartList(hub: hub, session: session, numbered: numbered, showsAlbum: showsAlbum, showsHeader: showsHeader, movements: movements, sourceRanks: sourceRanks, capacity: capacity, continuousNumbers: continuousNumbers)
                    // the room the preview will fill stays held while its songs are checked: nothing appears and is taken away, and nothing below moves
                    if let capacity, session.isFilling(capacity: capacity) {
                        ForEach(0..<max(0, capacity - session.published(capacity: capacity).count), id: \.self) { _ in MusicSkeletonRow().frame(height: MusicSpace.huge + MusicSpace.sm) }
                    }
                }
            } else if let capacity {
                VStack(alignment: .leading, spacing: MusicSpace.xs) { ForEach(0..<capacity, id: \.self) { _ in MusicSkeletonRow().frame(height: MusicSpace.huge + MusicSpace.sm) } }
            } else { MusicTrackList(hub: hub, tracks: tracks, showsTools: false, numbered: numbered, canSort: false, showsAlbumByDefault: showsAlbum, showsColumnHeader: showsHeader) }
        }
        .task(id: tracks.map(\.uid)) {
            let s = session ?? MusicChartBinding.session(hub: hub, chartID: chartID, tracks: tracks)
            s.update(tracks: tracks)
            s.setActive(phase == .active)
            session = s
            s.start()
        }
        .onChange(of: phase) { _, p in session?.setActive(p == .active) }
        .onDisappear { session?.cancel() }
    }
}


/// The heading row of a ranked song list. It is built with the rows' own rules (rank cell, cover, a title of bounded width, a flexible album, a fixed length, then the room the like and more buttons take) so every heading sits over its column.
struct MusicRankedColumnHeader: View {
    var showsArtist = false
    let showsAlbum: Bool
    let showsLength: Bool
    @Environment(\.reddyDensity) private var density
    @Environment(\.musicRowRankWithArtwork) private var withArtwork

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 12) {
                HStack(spacing: 12) {
                    Text(verbatim: "#").frame(width: 28)
                    if withArtwork { Color.clear.frame(width: density.musicCover, height: 1) }
                }
                Text("Title").frame(minWidth: 120, maxWidth: (showsArtist || showsAlbum) ? MusicTrackRow.titleColumnMax : nil, alignment: .leading).layoutPriority(1)
                if showsArtist { Text("Artist").frame(minWidth: 80, maxWidth: .infinity, alignment: .leading) }
                if showsAlbum { Text("Album").frame(minWidth: 80, maxWidth: .infinity, alignment: .leading) }
                if !showsArtist && !showsAlbum { Spacer(minLength: 8) }
                if showsLength { Text("Length").frame(width: 48, alignment: .trailing) }
            }
            Color.clear.frame(width: MusicTokens.hitTarget, height: 1)
            // the borderless More menu is a little narrower than its hit target
            Color.clear.frame(width: MusicTokens.hitTarget - 8, height: 1)
        }
        .font(Typography.caption).foregroundStyle(ColorTokens.textTertiary)
        .padding(.horizontal, 8).padding(.bottom, MusicSpace.xxs)
        .accessibilityHidden(true)
    }
}
