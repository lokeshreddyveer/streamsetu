import SwiftUI

/// New releases in full: by kind of release, grouped by when they came out.
struct ExploreReleasesPage: View {
    @Bindable var model: ExploreModel
    let hub: MusicHub
    enum Kind: CaseIterable { case all, album, single, ep }
    @State private var kind: Kind = .all
    @State private var newestFirst = true
    @State private var asList = false

    private func name(_ k: Kind) -> String { switch k { case .all: Localized.string("All"); case .album: Localized.string("Albums"); case .single: Localized.string("Singles"); case .ep: Localized.string("EPs") } }
    private func matches(_ a: MusicAlbum) -> Bool {
        let t = (a.albumType ?? "").lowercased()
        switch kind { case .all: return true; case .album: return t.contains("album"); case .single: return t.contains("single"); case .ep: return t == "ep" || t.contains(" ep") }
    }

    /// The date of a release when it is known to the day; nil for a release dated only by a month or a year (it is not "this week" on that evidence).
    private func day(_ a: MusicAlbum) -> Date? {
        guard let d = a.releaseDate, d.count >= 10 else { return nil }
        return Self.dayFormatter.date(from: String(d.prefix(10)))
    }
    /// One formatter for the page (creating one per call, inside a sort, was the cost).
    private static let dayFormatter: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()

    var body: some View {
        VStack(alignment: .leading, spacing: MusicSpace.lg) {
            if let list = model.releases.list {
                if case .search(_, let languages) = list.scope, !languages.isEmpty {
                    Text(Localized.string("Tagged with this language as the release's language; it does not say what is sung.")).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary)
                }
                MusicChipFlow(spacing: MusicSpace.sm) {
                    ExploreFilterToolbar(model: model)
                    ExploreSegmented(items: Kind.allCases, selection: kind, title: { name($0) }, select: { kind = $0 }, atlasID: "control.music.exploreChartType")
                    ExploreSegmented(items: [false, true], selection: asList, title: { $0 ? Localized.string("List") : Localized.string("Grid") }, select: { asList = $0 }, atlasID: "control.music.exploreReleaseLayout")
                    ExploreSegmented(items: [true, false], selection: newestFirst, title: { $0 ? Localized.string("Newest first") : Localized.string("Oldest first") }, select: { newestFirst = $0 }, atlasID: "control.music.exploreReleaseOrder")
                }
                let days = Dictionary(list.albums.map { ($0.id, day($0) ?? .distantPast) }, uniquingKeysWith: { a, _ in a })          // each release's day read once, not in every comparison
                let dayOf: (MusicAlbum) -> Date = { days[$0.id] ?? .distantPast }
                let albums = list.albums.filter(matches).sorted { dayOf($0) == dayOf($1) ? false : (newestFirst ? dayOf($0) > dayOf($1) : dayOf($0) < dayOf($1)) }
                let week = Date().addingTimeInterval(-7 * 86_400)
                let recent = albums.filter { dayOf($0) >= week }, earlier = albums.filter { dayOf($0) < week }
                if albums.isEmpty { Text(Localized.string("No releases of this kind")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) }
                if !recent.isEmpty { grid(Localized.string("This week"), recent) }
                if !earlier.isEmpty { grid(recent.isEmpty ? Localized.string("Recent releases") : Localized.string("Earlier"), earlier) }
            } else if model.releases.isLoading { MusicSkeletonBlock(width: nil, height: 200) }
            else if case .failed = model.releases { Text(Localized.string("New releases could not be loaded.")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) }
            else { Text(Localized.string("No source has new releases for this choice.")).font(Typography.body).foregroundStyle(ColorTokens.textSecondary) }
        }
        .onAppear { if model.releases.list == nil { model.loadReleases() } }
    }

    private func grid(_ title: String, _ albums: [MusicAlbum]) -> some View {
        VStack(alignment: .leading, spacing: MusicSpace.sm) {
            MusicSectionTitle(title: title)
            if asList {
                LazyVStack(alignment: .leading, spacing: MusicSpace.xs) {
                    ForEach(albums, id: \.uid) { a in
                        HStack(spacing: MusicSpace.sm) {
                            Button { hub.open(.album(a)) } label: {
                                HStack(spacing: MusicSpace.sm) {
                                    MusicArtwork(a.thumbnails, size: 44, corner: MusicTokens.radiusRow)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: a.title).font(Typography.bodyMedium).lineLimit(1)
                                        Text(verbatim: [MusicHeroText.cardCredit(a.artists), a.albumType?.capitalized].compactMap { $0 }.joined(separator: " · ")).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary).lineLimit(1)
                                    }
                                    Spacer(minLength: MusicSpace.sm)
                                    if let d = a.releaseDate { Text(verbatim: d).font(Typography.caption).monospacedDigit().foregroundStyle(ColorTokens.textTertiary) }
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel(a.title).atlas("control.music.exploreReleaseRow")
                        }.padding(.horizontal, MusicSpace.xs).padding(.vertical, 4)
                    }
                }
            } else {
                LazyVGrid(columns: MusicLayout.gridColumns, alignment: .leading, spacing: MusicSpace.md) { ForEach(albums, id: \.uid) { MusicCard(album: $0, hub: hub) } }
            }
        }
    }
}
