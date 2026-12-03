import SwiftUI

/// One chart's rows: the first few on a page, all of them on request (or all of them, under a full header, on the Charts tab); the source's ranks, named by the source, with how old the list is.
struct ExploreChartBlock: View {
    let list: ExploreRankedList<MusicBrowseItem>
    let hub: MusicHub
    let id: String
    var previewCount = 10
    var forceAll = false
    var titleOverride: String?
    /// A chart opened in full gets its own compact header (cover, name, source, size, Play all and Shuffle) instead of a title line.
    var fullHeader: (title: String, source: String)?
    @Binding var showAll: Set<String>
    @AppStorage(ExploreChartLayout.key) private var layoutChoice = ExploreChartLayout.grid.rawValue

    private var songs: [MusicTrack] { list.rows.compactMap { if case .track(let t) = $0.item { t } else { nil } } }

    var body: some View {
        let open = forceAll || showAll.contains(id)
        // a preview looks at a few more songs than it shows, so a song that cannot play is replaced by the next in order; an opened or full chart lists every song with its own place
        let isPreview = !open
        let rows = open ? list.rows : list.preview(MusicAvailabilityPolicy.candidatePool(forVisible: previewCount))
        let isSongPreview = isPreview && rows.allSatisfy { if case .track = $0.item { true } else { false } }
        VStack(alignment: .leading, spacing: MusicSpace.sm) {
            if let fullHeader { ExploreChartHeader(list: list, title: fullHeader.title, source: fullHeader.source, hub: hub) }
            else {
                HStack(alignment: .firstTextBaseline) {
                    MusicSectionTitle(title: titleOverride ?? list.title)
                    Spacer()
                }
            }
            let shown: [MusicTrack] = rows.compactMap { if case .track(let t) = $0.item { t } else { nil } }
            let gridRows = isPreview && !isSongPreview ? Array(rows.prefix(previewCount)) : rows
            if shown.count == rows.count, !shown.isEmpty {
                // Songs play through the app's chart path (checked for a playable copy first); the source's rank stays when nothing is hidden.
                MusicChartSongs(hub: hub, tracks: shown, chartID: "explore:" + id, numbered: true, showsHeader: fullHeader != nil, movements: list.movements, sourceRanks: Dictionary(rows.map { (ExploreItemKey.key($0.item), $0.rank) }, uniquingKeysWith: { a, _ in a }), capacity: isSongPreview ? previewCount : nil)
                    .environment(\.musicRowRankWithArtwork, true)
            } else if layoutChoice == ExploreChartLayout.list.rawValue {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(gridRows, id: \.self) { row in ExploreChartListRow(row: row, movement: list.movements[ExploreItemKey.key(row.item)], hub: hub) }
                }
            } else {
                LazyVGrid(columns: MusicLayout.gridColumns, alignment: .leading, spacing: MusicSpace.md) {
                    ForEach(gridRows, id: \.self) { row in MusicCard(result: row.item, queue: [], hub: hub).overlay(alignment: .topLeading) { ExploreRankBadge(rank: row.rank, movement: list.movements[ExploreItemKey.key(row.item)]) } }
                }
            }
            HStack(spacing: MusicSpace.sm) {
                if list.count > previewCount, !forceAll {
                    Button(open ? Localized.string("Show fewer") : Localized.string("Show all %lld", list.count)) {
                        if open { showAll.remove(id) } else { showAll.insert(id) }
                    }.buttonStyle(.plain).foregroundStyle(ColorTokens.accentText).atlas("control.music.exploreShowAll")
                }
                if list.hiddenByFilters > 0 {
                    Text(Localized.string("%lld hidden by your filters", list.hiddenByFilters)).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
                }
            }
        }
    }
}

/// The top of a chart opened in full: its cover, what it is, where it is from and when it was read, and what can be done with the whole chart.
struct ExploreChartHeader: View {
    let list: ExploreRankedList<MusicBrowseItem>
    let title: String
    let source: String
    let hub: MusicHub

    private func save() {
        _ = hub.library.createPlaylist(name: title + " · " + list.asOf.formatted(date: .abbreviated, time: .omitted), tracks: songs)
        saved = true
    }

    private var songs: [MusicTrack] { list.rows.compactMap { if case .track(let t) = $0.item { t } else { nil } } }
    private var count: Int { list.count + list.hiddenByFilters }
    @State private var saved = false

    var body: some View {
        HStack(alignment: .center, spacing: MusicSpace.md) {
            ZStack(alignment: .bottomLeading) {
                ExploreCardStyle.gradient(list.providerID + String(describing: list.scope))
                Image(systemName: "chart.bar.fill").font(.title2).foregroundStyle(Color.white.opacity(0.85)).padding(12)
            }
            .frame(width: 132, height: 90).clipShape(RoundedRectangle(cornerRadius: MusicCorner.panel, style: .continuous)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                MusicSectionTitle(title: title)
                Text(verbatim: Localized.plural(count, one: "%@ entry", other: "%@ entries")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary)
                    .help(Localized.string("%1$@ · retrieved %2$@", source, list.asOf.formatted(.relative(presentation: .named))))
                if songs.count >= 2 {
                    HStack(spacing: MusicSpace.xs) {
                        Button { hub.play(songs, at: 0, sourceName: title) } label: { Label(Localized.string("Play all"), systemImage: "play.fill") }
                            .musicButton(.hero, size: .compact).atlas("control.music.exploreChartPlay")
                        Button { hub.playShuffled(songs, sourceName: title) } label: { Label(Localized.string("Shuffle"), systemImage: "shuffle") }
                            .musicButton(.secondary, size: .compact).atlas("control.music.exploreShuffleChart")
                        // Keeps the songs as a playlist of the person's own (their library, by their own action); the chart itself is not changed.
                        Button { save() } label: { Label(saved ? Localized.string("Saved") : Localized.string("Save"), systemImage: saved ? "checkmark" : "plus") }
                            .musicButton(.secondary, size: .compact).disabled(saved).atlas("control.music.exploreChartSave")
                            .accessibilityLabel(saved ? Localized.string("Saved as a playlist") : Localized.string("Save this chart as a playlist"))
                    }.padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// The answer of a choice: its list, other labelled lists, a language being checked, or why there is none with buttons for what else could be shown.
struct ExploreResultView: View {
    let state: ExploreChartState
    @Bindable var model: ExploreModel
    let hub: MusicHub
    @Binding var showAll: Set<String>
    var previewCount = 10
    var idPrefix = "chart"
    /// A name that replaces the list's own (a list that is not the chosen place's, named for what it is).
    var title: String?
    /// How far the language check has got, when one is running for this result.
    var verification: ExploreVerification?
    /// Other sources' lists of the same place sit behind one button on a full chart page, and are not shown at all on a preview (a page of previews shows each thing once).
    var showsOtherSources = true
    /// The whole chart under its own header (the Charts tab), not a preview.
    var fullChart = false
    @State private var otherOpen = false
    @Environment(\.exploreLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A list is named by its source and what it is, so two lists of one source never share a toggle or a chart session.
    static func blockID(_ prefix: String, _ list: ExploreRankedList<MusicBrowseItem>) -> String { prefix + ":" + list.providerID + ":" + String(describing: list.scope) }

    private var languageNames: String { model.selection.languageSet.map(\.displayName).joined(separator: ", ") }

    var body: some View {
        content
    }

    @ViewBuilder private var content: some View {
        if let r = state.result {
            VStack(alignment: .leading, spacing: MusicSpace.xl) {
                if let primary = r.primary {
                    do {
                        ExploreChartBlock(list: primary, hub: hub, id: Self.blockID(idPrefix, primary), previewCount: previewCount, forceAll: fullChart, titleOverride: title,
                                          fullHeader: fullChart ? (title ?? ExploreTitles.chartName(type: model.selection.type, region: model.selection.region), model.capabilities.capability(primary.providerID)?.name ?? primary.providerID) : nil, showAll: $showAll)
                    }
                    status(r)
                    if showsOtherSources, !r.additional.isEmpty {
                        HStack(spacing: MusicSpace.md) {
                            Button(otherOpen ? Localized.string("Hide other sources") : Localized.string("Other sources (%lld)", r.additional.count)) { otherOpen.toggle() }
                                .buttonStyle(.plain).foregroundStyle(ColorTokens.accentText).atlas("control.music.exploreShowAll")
                        }
                        if otherOpen {
                            ForEach(r.additional.indices, id: \.self) { i in
                                ExploreChartBlock(list: r.additional[i], hub: hub, id: Self.blockID(idPrefix, r.additional[i]), previewCount: previewCount, showAll: $showAll)
                            }
                        }
                    }
                } else if r.noData == .noVerifiedLanguage, r.pendingCheck > 0 || verification != nil {
                    checking(r)
                } else if let reason = r.noData {
                    VStack(alignment: .leading, spacing: MusicSpace.sm) {
                        MusicEmptyState(glyph: .emptySearch, title: ExploreTitles.message(for: reason, selection: model.selection))
                        HStack(spacing: MusicSpace.xs) {
                            ForEach(r.alternatives, id: \.self) { alt in
                                Button(ExploreTitles.title(for: alt)) { model.apply(alt) }.musicButton(.secondary, size: .regular).atlas("control.music.exploreAlternative")
                            }
                            if reason == .offline || reason == .sourcesFailed { Button(Localized.string("Try again")) { model.reload() }.musicButton(.secondary, size: .regular).atlas("control.music.exploreRetry") }
                        }.frame(maxWidth: .infinity)
                    }
                }
            }
            .opacity(state.isLoading ? 0.45 : 1).animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: state.isLoading)
        } else if state.isLoading {
            VStack(alignment: .leading, spacing: MusicSpace.xs) { ForEach(0..<6, id: \.self) { _ in MusicSkeletonBlock(width: nil, height: 44) } }
        }
    }

    /// Under a list: how the language check is going, what else the chart held, and how many songs have no known language.
    @ViewBuilder private func status(_ r: ExploreResolver.Result<MusicBrowseItem>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let v = verification ?? (r.pendingCheck > 0 ? ExploreVerification(done: 0, total: r.pendingCheck) : nil) {
                Text(Localized.string("Checking languages: %1$lld of %2$lld songs", v.done, v.total)).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
            }
            if let notes = ExploreTitles.languageNotes(r.languageNotes) { Text(verbatim: notes).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary) }
            if r.unknownLanguage > 0 {
                Text(Localized.string("%lld songs have no known language and are not counted here.", r.unknownLanguage)).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
            }
        }
    }

    /// The chart has no verified song yet because they are still being checked: said so, with the progress, not as "none".
    @ViewBuilder private func checking(_ r: ExploreResolver.Result<MusicBrowseItem>) -> some View {
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            HStack(spacing: MusicSpace.xs) {
                ProgressView().controlSize(.small)
                Text(Localized.string("Checking which songs are in %@…", languageNames)).font(Typography.body)
            }
            if let v = verification { Text(Localized.string("%1$lld of %2$lld songs checked", v.done, v.total)).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary) }
            VStack(alignment: .leading, spacing: MusicSpace.xs) { ForEach(0..<3, id: \.self) { _ in MusicSkeletonBlock(width: nil, height: 44) } }
        }
    }
}

// MARK: grid or list

/// How a chart of albums, artists or playlists is laid out: the cards (default) or rows. One choice for the app, kept on this Mac.
enum ExploreChartLayout: String, CaseIterable, Sendable {
    case grid, list
    static let key = "music.explore.chartLayout"
    var title: String { self == .grid ? Localized.string("Grid") : Localized.string("List") }
}

/// One entry of a list-style chart: its place and movement, its cover, name and a quiet line, opening the same page its card opens. The menu is the card's.
struct ExploreChartListRow: View {
    let row: ExploreRow<MusicBrowseItem>
    var movement: ExploreChartMovement?
    let hub: MusicHub

    private var parts: (title: String, line: String?, thumbs: [MusicThumbnail], round: Bool, entity: MusicEntity?) {
        switch row.item {
        case .album(let a): (a.title, MusicHeroText.cardCredit(a.artists), a.thumbnails, false, .album(a))
        case .artist(let a): (a.name, Localized.string("Artist"), MusicArtistPortrait.portraits(a.thumbnails), true, .artist(a))
        case .playlist(let p): (p.name, MusicPlaylistCaption.line(p), p.thumbnails, false, .playlist(p))
        case .track(let t): (t.title, t.artists.map(\.name).joined(separator: ", "), t.thumbnails, false, .track(t))
        }
    }

    private func open() {
        switch row.item {
        case .album(let a): hub.open(.album(a))
        case .artist(let a): hub.open(.artist(a))
        case .playlist(let p): MusicEntityActions.open(.playlist(p), hub: hub)
        case .track(let t): hub.play([t], at: 0)
        }
    }

    var body: some View {
        let p = parts
        Button(action: open) {
            HStack(spacing: MusicSpace.sm) {
                HStack(spacing: 4) { Text(verbatim: "\(row.rank)"); if let movement { ExploreRankMovementBadge(movement: movement) } }
                    .font(Typography.captionMedium).monospacedDigit().foregroundStyle(ColorTokens.textSecondary).frame(minWidth: 44, alignment: .trailing)
                MusicCoverImage(thumbs: p.thumbs, size: 48, corner: p.round ? 24 : 6)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: p.title).font(Typography.bodyMedium).foregroundStyle(ColorTokens.textPrimary).lineLimit(1)
                    if let line = p.line, !line.isEmpty { Text(verbatim: line).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4).contentShape(Rectangle())
        }
        .buttonStyle(.plain).atlas("control.music.exploreChartRow")
        .contextMenu { if let e = p.entity { MusicCardMenu(entity: e, hub: hub) } }
    }
}
