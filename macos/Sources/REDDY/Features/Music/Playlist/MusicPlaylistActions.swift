import SwiftUI

/// How the songs of a playlist are drawn: the full rows with artwork, the compact rows, or the table with an album column. Remembered for every playlist.
enum MusicPlaylistViewMode: String, CaseIterable, Identifiable, Sendable {
    case comfortable, compact, table
    var id: String { rawValue }
    static let key = "music.playlistViewMode"

    var rowStyle: MusicTrackRowStyle {
        switch self { case .comfortable: .standard; case .compact: .compact; case .table: .table }
    }
    var title: String {
        switch self {
        case .comfortable: Localized.string("With artwork")
        case .compact: Localized.string("Compact")
        case .table: Localized.string("Table")
        }
    }
    var symbol: String {
        switch self { case .comfortable: "list.bullet.below.rectangle"; case .compact: "list.bullet"; case .table: "tablecells" }
    }

    static func load(_ defaults: UserDefaults = .app) -> MusicPlaylistViewMode {
        defaults.string(forKey: key).flatMap(MusicPlaylistViewMode.init(rawValue:)) ?? .comfortable
    }
    func save(_ defaults: UserDefaults = .app) { defaults.set(rawValue, forKey: Self.key) }
}

/// The icon buttons that follow Play and Shuffle: add to queue, play next, download, share, and the choice of how the songs are drawn. The page decides
/// what each one does (a service's list loads its remaining pages first), so one row serves the person's own playlists and a service's.
struct MusicPlaylistIconRow: View {
    let enabled: Bool
    let onQueue: () -> Void
    let onNext: () -> Void
    var onDownload: (() -> Void)?
    let onShare: () -> Void
    @Binding var mode: MusicPlaylistViewMode

    var body: some View {
        MusicPlaylistIconButton(symbol: "text.append", label: "Add to Queue", atlasID: "control.music.playlistAddToQueue", disabled: !enabled, action: onQueue)
        MusicPlaylistIconButton(symbol: "text.insert", label: "Play Next", atlasID: "control.music.playlistPlayNext", disabled: !enabled, action: onNext)
        if let onDownload {
            MusicPlaylistIconButton(symbol: "arrow.down.circle", label: "Download", atlasID: "control.music.playlistDownload", disabled: !enabled, action: onDownload)
        }
        MusicPlaylistIconButton(symbol: "square.and.arrow.up", label: "Share…", atlasID: "control.music.playlistShare", action: onShare)
        Menu {
            Picker("View as", selection: Binding(get: { mode }, set: { mode = $0; $0.save() })) {
                ForEach(MusicPlaylistViewMode.allCases) { m in Label(m.title, systemImage: m.symbol).tag(m) }
            }.atlas("control.music.playlistViewAs")
            .pickerStyle(.inline)
        } label: { Image(systemName: mode.symbol).font(MusicTokens.iconLarge) }
            .menuStyle(.button).menuIndicator(.hidden).musicButton(.glassIcon, size: .large).fixedSize()
            .accessibilityLabel("View as").help("View as").atlas("control.music.playlistViewAs")
    }
}

/// Loads every remaining page of a service's playlist, so Play, Shuffle, Save and Download cover the whole list and not just the pages shown
/// (a shuffle of 10,000 songs that only mixed the first 100 is a known complaint). Stops at a failed page.
@MainActor
enum MusicPlaylistLoadAll {
    static let pageLimit = 400
    static func run(_ list: MusicPagedList<MusicTrack>) async -> [MusicTrack] {
        var pages = 0
        while list.hasMore, !list.loadMoreFailed, list.state == .loaded, pages < pageLimit, !Task.isCancelled {
            let before = list.items.count
            await list.loadMore()
            pages += 1
            if list.items.count == before { break }
        }
        let all = list.items, loadedPages = pages
        MusicDebugLog.log("playlist", "loaded all pages: \(all.count) songs after \(loadedPages) more pages")
        return all
    }
}

/// Play and Shuffle of a playlist page: start from what the first page already holds, and let the remaining pages join the playing list as they arrive. The same `extendContext` a long chart uses
/// adds them (no queued mark, ordered by the shuffle engine when shuffling), so the list is never waited for. Nothing here plays by itself: the caller passes what starts, what extends, and how to tell that
/// this press is no longer the current one or that this list is no longer what is playing.
enum MusicPlaylistProgressivePlay {
    /// Returns false when nothing in the list can play.
    @MainActor static func run(list: MusicPagedList<MusicTrack>, failed: @MainActor () -> Set<String>,
                               start: @MainActor ([MusicTrack]) -> Void, extend: @MainActor ([MusicTrack]) -> Void,
                               stillPlaying: @MainActor (Set<String>) -> Bool, superseded: @MainActor () -> Bool) async -> Bool {
        var head = MusicPlaylistListLogic.playable(list.items, failed: failed())
        if head.isEmpty, list.hasMore {
            // the first page has nothing that can play: look further before giving up (the old behaviour, but only in this case)
            let all = MusicPlaylistListLogic.playable(await MusicPlaylistLoadAll.run(list), failed: failed())
            guard !all.isEmpty, !superseded() else { return false }
            start(all)
            return true
        }
        guard !head.isEmpty else { return false }
        start(head)
        guard list.hasMore else { return true }
        let loaded = await MusicPlaylistLoadAll.run(list)
        guard !superseded() else { return true }
        let headUIDs = Set(head.map(\.uid))
        head = []
        let tail = MusicPlaylistListLogic.playable(loaded, failed: failed()).filter { !headUIDs.contains($0.uid) }
        if !tail.isEmpty, stillPlaying(headUIDs) { extend(tail) }
        return true
    }
}
