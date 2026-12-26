import SwiftUI

/// The Songs table: the library's songs as columns the person arranges. Title is always there; the other columns can be shown, hidden, resized and reordered, and the
/// arrangement is remembered. Selection (Command-click, Shift-click, Command-A, arrows), Return to play and Escape to clear come from the table itself. Rows are lazy.
struct MusicSongsTable: View {
    let hub: MusicHub
    let tracks: [MusicTrack]
    var canRemove: Bool
    var onRemove: ([MusicTrack]) -> Void

    @State private var rows: [MusicSongRow] = []
    @State private var selection = Set<String>()
    @State private var confirmRemove = false
    @State private var signature = ""

    private var picked: [MusicTrack] { rows.filter { selection.contains($0.id) }.map(\.track) }

    var body: some View {
        MusicSongsNativeTable(rows: rows, likedRevision: hub.library.likedRevision, isLiked: { hub.library.isLiked($0) }, selection: $selection, hub: hub, canRemove: canRemove,
                              onPlay: { play($0) }, onRemoveRequest: { ids in selection = ids; confirmRemove = true })
            .frame(minHeight: 320, idealHeight: 640)
            .onChange(of: tracks.map(\.uid)) { _, _ in rebuild() }
            .onChange(of: hub.library.historyRevision) { _, _ in rebuild() }
            .onAppear { rebuild() }
            .confirmationDialog(Localized.string("Remove from favorites?"), isPresented: $confirmRemove, titleVisibility: .visible) {
                Button(Localized.string("Remove from Favorites"), role: .destructive) { onRemove(picked); selection = [] }.atlas("control.music.songsTableRemoveConfirm")
            } message: { Text(Localized.string("The songs stop being favorites. They stay in Your Library if they are downloaded, imported or in a playlist, and no file is deleted.")) }
            .accessibilityLabel(Localized.string("Songs table")).atlas("control.music.songsTable")
    }

    private func play(_ ids: Set<String>) {
        let chosen = rows.filter { ids.contains($0.id) }.map(\.track)
        guard let first = chosen.first else { return }
        if chosen.count > 1 { hub.play(chosen, at: 0, sourceName: Localized.string("Songs")) }
        else if let i = rows.firstIndex(where: { $0.id == first.uid }) { hub.play(rows.map(\.track), at: i, sourceName: Localized.string("Songs")) }
    }

    private func rebuild() {
        // Every id in order, and every download's state and size: a reorder in the middle, an edited song or a finished download changes the signature too
        // (hashing 100,000 ids measured 3 ms).
        var h = Hasher()
        for t in tracks { h.combine(t.uid) }
        for i in hub.downloads.items { h.combine(i.track.uid); h.combine(i.state == .done); h.combine(i.bytes); h.combine(i.fileName) }
        let sig = "\(tracks.count)|\(h.finalize())|\(hub.library.historyRevision)|\(hub.downloads.items.count)"
        guard sig != signature else { return }
        signature = sig
        let history = hub.library.history
        var done: [String: (fileName: String?, bytes: Int64)] = [:]
        for i in hub.downloads.items where i.state == .done { done[i.track.uid] = (i.fileName, i.bytes) }
        let local = Set(tracks.filter { $0.providerID == MusicStatsRules.localProviderID }.map(\.uid))
        rows = MusicSongRows.rows(tracks, added: { hub.library.addedAt(.song, $0.uid) }, last: MusicLibraryEngine.lastPlayed(history), counts: MusicLibraryEngine.playCounts(history),
                                  downloads: done, imported: local)
        selection = selection.intersection(Set(rows.map(\.id)))
    }
}

/// The arrangement of the Songs table (which columns, their order and widths), saved as the table's own Codable value.
enum MusicSongsTableLayout {
    static let key = "music.songs.nativeTableLayout"
    /// One column's remembered state, in display order.
    struct Entry: Codable, Equatable { var id: String; var width: Double; var hidden: Bool }
    static func load(_ defaults: UserDefaults = .app) -> [Entry] {
        guard let d = defaults.data(forKey: key), let e = try? JSONDecoder().decode([Entry].self, from: d) else { return [] }
        return e
    }
    static func save(_ e: [Entry], _ defaults: UserDefaults = .app) {
        if let d = try? JSONEncoder().encode(e) { defaults.set(d, forKey: key) }
    }
}
