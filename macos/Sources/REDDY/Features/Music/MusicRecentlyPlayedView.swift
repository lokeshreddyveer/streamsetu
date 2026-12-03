import SwiftUI

/// Recently Played: the person's own listening history, as a timeline (one row per play, repeats kept) or as unique items, for All, Songs, Albums or Artists, over a period, grouped by their own
/// calendar. It reads the history the library already records (private listening is never recorded there) and changes nothing but the history itself: removing a play or clearing the history leaves
/// every saved song, favorite, download, playlist and album as it was. Search and the sort come from the Library page's own controls; the rest is chosen here and remembered.
struct MusicRecentlyPlayedView: View {
    let hub: MusicHub
    let query: String
    let order: MusicRecentPlays.Order
    var mode: MusicLibraryViewMode = .list
    var now: Date = Date()

    @AppStorage("music.recent.kind") private var kindRaw = MusicRecentPlays.Kind.all.rawValue
    @AppStorage("music.recent.period") private var periodRaw = MusicRecentPlays.Period.allTime.storedName
    @AppStorage("music.recent.mode") private var modeRaw = MusicRecentPlays.Mode.timeline.rawValue
    @State private var custom: (from: Date, to: Date)?
    @State private var editingRange = false
    @State private var rangeFrom = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    @State private var rangeTo = Date()
    @State private var pages = 1
    @State private var confirmClear = false
    @State private var computed: Computed?

    /// The list worked out once per change of what it depends on, off the main actor, so a body pass (hovering, scrolling) never sorts or groups 50,000 plays again.
    private struct Computed: Sendable {
        var key: String
        var total: Int
        var plays: [PlayRecord]
        var timeline: [PlayRecord]
        var starts: [Int: String]
        var entries: [MusicRecentPlays.Entry]
    }
    private var computeKey: String {
        "\(hub.library.historyRevision)|\(kindRaw)|\(period.storedName)|\(String(describing: custom?.from.timeIntervalSince1970))|\(String(describing: custom?.to.timeIntervalSince1970))|\(query)|\(order.rawValue)|\(viewMode.rawValue)"
    }

    private var kind: MusicRecentPlays.Kind { MusicRecentPlays.Kind(rawValue: kindRaw) ?? .all }
    private var period: MusicRecentPlays.Period { custom.map { .custom(from: $0.from, to: $0.to) } ?? MusicRecentPlays.Period.stored(periodRaw) }
    /// Albums and artists are always unique items; songs may be either.
    private var viewMode: MusicRecentPlays.Mode { kind == .albums || kind == .artists ? .unique : (MusicRecentPlays.Mode(rawValue: modeRaw) ?? .timeline) }

    var body: some View {
        let total = hub.library.history.count
        VStack(alignment: .leading, spacing: MusicSpace.md) {
            controls(total: total)
            if total == 0 { MusicEmptyState(symbol: "clock", title: Localized.string("Nothing played yet"), message: Localized.string("Songs you play are listed here, on this device only.")) }
            else if let c = computed {
                if c.plays.isEmpty { MusicEmptyState(symbol: "magnifyingglass", title: Localized.string("No plays match"), message: Localized.string("Nothing was played in this period, or nothing matches the words typed.")) }
                else if viewMode == .timeline { timeline(c) }
                else { uniqueList(c.entries, plays: c.plays) }
            } else { MusicLibrarySkeleton(mode: .list) }
        }
        .task(id: computeKey) { await recompute() }
        .confirmationDialog(Localized.string("Clear your listening history?"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(Localized.string("Clear History"), role: .destructive) { hub.library.clearHistory(); pages = 1 }.atlas("control.music.historyClearConfirm")
        } message: { Text(Localized.string("This removes the list of what you played. Your saved songs, favorites, downloads and playlists are not touched.")) }
        .onChange(of: kindRaw) { _, _ in pages = 1 }
        .onChange(of: periodRaw) { _, _ in pages = 1 }
        .onChange(of: query) { _, _ in pages = 1 }
    }

    private func recompute() async {
        let key = computeKey, history = hub.library.history
        let period = self.period, query = self.query, order = self.order, kind = self.kind, mode = viewMode, now = self.now
        let c = await Task.detached(priority: .userInitiated) { () -> Computed in
            let plays = MusicRecentPlays.filtered(history, period: period, query: query, now: now)
            if mode == .timeline {
                let ordered = MusicRecentPlays.timeline(plays, order: order)
                // Only the page the person sees is grouped; more is grouped as it is asked for.
                let groups = order == .mostPlayed ? [] : MusicRecentPlays.groups(dates: ordered.map(\.at), now: now)
                return Computed(key: key, total: history.count, plays: plays, timeline: ordered, starts: Dictionary(groups.map { ($0.start, $0.heading.title) }, uniquingKeysWith: { a, _ in a }), entries: [])
            }
            return Computed(key: key, total: history.count, plays: plays, timeline: [], starts: [:], entries: MusicRecentPlays.unique(plays, kind: kind, order: order))
        }.value
        if !Task.isCancelled { computed = c }
    }

    // MARK: controls

    private func controls(total: Int) -> some View {
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            HStack(spacing: MusicSpace.md) {
                ExploreSegmented(items: MusicRecentPlays.Kind.allCases, selection: kind, title: { $0.title }, select: { kindRaw = $0.rawValue }, atlasID: "control.music.historyKind")
                Spacer(minLength: MusicSpace.sm)
                Menu {
                    ForEach(MusicRecentPlays.Period.presets, id: \.self) { p in
                        Button { custom = nil; periodRaw = p.storedName } label: { if custom == nil && period == p { Label(p.title, systemImage: "checkmark") } else { Text(p.title) } }.atlas("control.music.historyPeriod")
                    }
                    Divider()
                    Button(MusicRecentPlays.Period.custom(from: rangeFrom, to: rangeTo).title + "…") { editingRange = true }.atlas("control.music.historyPeriod")
                } label: { ExploreDropdownLabel(title: periodTitle, active: period != .allTime) }.exploreDropdown().atlas("control.music.historyPeriod")
                if kind == .all || kind == .songs {
                    Menu {
                        ForEach(MusicRecentPlays.Mode.allCases) { m in
                            Button { modeRaw = m.rawValue } label: { if viewMode == m { Label(m.title, systemImage: "checkmark") } else { Text(m.title) } }.atlas("control.music.historyMode")
                        }
                    } label: { ExploreDropdownLabel(title: viewMode.title, active: false) }.exploreDropdown().atlas("control.music.historyMode")
                }
                Menu {
                    Button(Localized.string("Clear History…"), role: .destructive) { confirmClear = true }.disabled(total == 0).atlas("control.music.historyClear")
                } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(Localized.string("More")).atlas("control.music.historyMore")
            }
        }
        .popover(isPresented: $editingRange) { rangePicker }
    }

    private var periodTitle: String {
        if let c = custom { return c.from.formatted(date: .abbreviated, time: .omitted) + " – " + c.to.formatted(date: .abbreviated, time: .omitted) }
        return period.title
    }

    private var rangePicker: some View {
        VStack(alignment: .leading, spacing: MusicSpace.sm) {
            DatePicker(Localized.string("From"), selection: $rangeFrom, in: ...Date(), displayedComponents: .date)
            DatePicker(Localized.string("To"), selection: $rangeTo, in: ...Date(), displayedComponents: .date)
            HStack {
                Spacer()
                Button(Localized.string("Apply")) { custom = (min(rangeFrom, rangeTo), max(rangeFrom, rangeTo)); editingRange = false; pages = 1 }.musicButton(.primary, size: .compact).atlas("control.music.historyRangeApply")
            }
        }
        .padding(MusicSpace.md).frame(width: 300)
    }

    // MARK: timeline

    private func timeline(_ c: Computed) -> some View {
        let ordered = c.timeline
        let count = MusicLibraryHistoryPaging.visible(total: ordered.count, pages: pages)
        let slice = Array(ordered.prefix(count))
        let queue = slice.map(\.track)
        let starts = c.starts
        return LazyVStack(alignment: .leading, spacing: MusicSpace.xxs) {
            ForEach(slice.indices, id: \.self) { i in
                if let title = starts[i] {
                    Text(verbatim: title).musicText(.caption).foregroundStyle(ColorTokens.textTertiary).padding(.top, MusicSpace.sm).accessibilityAddTraits(.isHeader)
                }
                if mode == .compact {
                    MusicLibraryDenseRow(track: slice[i].track, index: i, queue: queue, hub: hub, style: .compact, columns: MusicTrackColumns(shown: [.artist, .duration]))
                        .contextMenu { Button(Localized.string("Remove from History"), systemImage: "trash", role: .destructive) { hub.library.removeHistory([slice[i]]) }.atlas("control.music.historyRemove") }
                        .atlasCovers("control.music.historyRemove")
                } else {
                    MusicTrackRow(track: slice[i].track, index: nil, queue: queue, hub: hub, hostRemove: (Localized.string("Remove from History"), { hub.library.removeHistory([slice[i]]) }))
                }
            }
            showMore(count: count, total: ordered.count)
        }
    }

    // MARK: unique items

    @ViewBuilder private func uniqueList(_ entries: [MusicRecentPlays.Entry], plays: [PlayRecord]) -> some View {
        let count = MusicLibraryHistoryPaging.visible(total: entries.count, pages: pages)
        let slice = Array(entries.prefix(count))
        let queue = slice.map(\.track)
        LazyVStack(alignment: .leading, spacing: MusicSpace.xxs) {
            ForEach(slice) { e in
                let own = plays.filter { matches($0, e) }
                switch e.kind {
                case .songs, .all:
                    VStack(alignment: .leading, spacing: 0) {
                        MusicTrackRow(track: e.track, index: nil, queue: queue, hub: hub, hostRemove: (Localized.string("Remove from History"), { hub.library.removeHistory(own) }))
                        Text(verbatim: detail(e)).musicText(.caption).foregroundStyle(ColorTokens.textTertiary).padding(.leading, MusicSpace.huge + MusicSpace.md)
                    }
                case .albums:
                    MusicLibraryEntityRow(title: e.title, subtitle: [e.subtitle, detail(e)].filter { !$0.isEmpty }.joined(separator: " · "), trailing: "", thumbs: e.thumbnails, compact: mode == .compact,
                                          entity: albumEntity(e), hub: hub, remove: (Localized.string("Remove from History"), { hub.library.removeHistory(own) })) { if let a = albumEntity(e), case .album(let al) = a { hub.open(album: al) } }
                case .artists:
                    MusicLibraryEntityRow(title: e.title, subtitle: detail(e), trailing: "", thumbs: e.thumbnails, round: true, compact: mode == .compact,
                                          entity: artistEntity(e), hub: hub, remove: (Localized.string("Remove from History"), { hub.library.removeHistory(own) })) { if let a = artistEntity(e), case .artist(let ar) = a { hub.open(artist: ar) } }
                }
            }
            showMore(count: count, total: entries.count)
        }
    }

    private func matches(_ r: PlayRecord, _ e: MusicRecentPlays.Entry) -> Bool {
        switch e.kind {
        case .songs, .all: r.track.uid == e.id
        case .albums: MusicRecentPlays.albumKey(r.track) == e.id
        case .artists: r.track.artists.contains { MusicRecentPlays.artistKey($0, provider: r.track.providerID) == e.id }
        }
    }

    private func detail(_ e: MusicRecentPlays.Entry) -> String {
        let plays = Localized.plural(e.plays, one: "%@ play", other: "%@ plays")
        return Localized.string("Last played %@", e.lastPlayed.formatted(date: .abbreviated, time: .shortened)) + " · " + plays
    }

    private func albumEntity(_ e: MusicRecentPlays.Entry) -> MusicEntity? {
        guard let a = e.album else { return nil }
        return .album(MusicAlbum(id: a.id, providerID: e.track.providerID, title: a.title, artists: e.track.artists, thumbnails: a.thumbnails.isEmpty ? e.thumbnails : a.thumbnails))
    }
    private func artistEntity(_ e: MusicRecentPlays.Entry) -> MusicEntity? {
        guard let r = e.artist else { return nil }
        return .artist(MusicArtist(id: r.id, providerID: e.track.providerID, name: r.name))
    }

    @ViewBuilder private func showMore(count: Int, total: Int) -> some View {
        if count < total {
            Button { pages += 1 } label: { Text(verbatim: Localized.string("Show more (%d of %d)", count, total)) }
                .musicButton(.secondary, size: .compact).frame(maxWidth: .infinity).padding(.top, MusicSpace.sm)
                .accessibilityLabel(Localized.string("Show more history")).atlas("control.music.libraryShowMore")
        }
    }
}
