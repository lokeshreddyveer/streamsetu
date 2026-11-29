import SwiftUI

/// "New releases" with a time frame: This week, This month, 3 months, This year. One component for every page that shows what is new (a language's page, Recently Added), so they read the same dates the same way.
/// It opens on the narrowest window with enough releases; a release dated only to the month or the year is never shown under a window it might not belong to (see `MusicReleaseDate`).
struct MusicNewReleasesSection: View {
    let hub: MusicHub
    let title: String
    let pool: [MusicAlbum]
    /// A row that scrolls sideways (Recently Added) instead of a grid (a language's page).
    var shelf = false
    var now: Date = Date()
    @State private var chosen: MusicNewWindow?

    private var window: MusicNewWindow { chosen ?? MusicFreshPool.defaultWindow(pool, now: now) }

    var body: some View {
        let w = window
        let items = MusicFreshPool.releases(pool, in: w, now: now)
        VStack(alignment: .leading, spacing: MusicSpace.xs) {
            MusicSectionTitle(title: title)
            HStack(spacing: MusicSpace.xs) {
                ForEach(MusicNewWindow.allCases, id: \.self) { option in
                    Button { chosen = option } label: { Text(verbatim: option.title).musicText(.caption) }
                        .musicButton(option == w ? .hero : .secondary, size: .compact)
                        .accessibilityLabel(option.title).accessibilityAddTraits(option == w ? .isSelected : []).atlas("control.music.newReleasesWindow")
                }
            }
            if items.isEmpty {
                Text(Localized.string("No releases in this time frame. Try a wider one.")).musicText(.caption).foregroundStyle(ColorTokens.textSecondary)
            } else {
                Text(Localized.plural(items.count, one: "%@ release", other: "%@ releases")).musicText(.caption).foregroundStyle(ColorTokens.textTertiary)
                if shelf {
                    MusicShelf(title: "") { ForEach(items, id: \.uid) { MusicCard(album: $0, hub: hub, width: nil) } }
                } else {
                    MusicCardGrid { ForEach(items, id: \.uid) { MusicCard(album: $0, hub: hub, width: nil) } }
                }
            }
        }
    }
}
