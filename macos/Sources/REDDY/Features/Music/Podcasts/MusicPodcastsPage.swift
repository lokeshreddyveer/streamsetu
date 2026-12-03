import SwiftUI

/// Podcasts inside Music. This is the existing Podcasts screen, not a copy: the same pages, the same hub, the same player. The only addition is the row that stands where the Podcasts sidebar was:
/// Discover, Following, Recently Played and Up Next, as the quiet underlined row the Music pages use. It is drawn only on a section's own page; a show or a category (which has its own Back) shows
/// the page alone, as it did.
struct MusicPodcastsPage: View {
    @Bindable var hub: MusicHub
    var podcasts: PodcastsHub = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if podcasts.nav.top == nil {
                ExploreSegmented(items: PodcastsSection.allCases, selection: podcasts.nav.section, title: { title($0) }, select: { podcasts.select($0) }, atlasID: "control.music.podcastsSection")
                    .padding(.horizontal, 24).padding(.top, 14)
            }
            PodcastsMainView(hub: podcasts)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func title(_ s: PodcastsSection) -> String {
        let name = Localized.string(s.titleText)
        return s == .upNext && !podcasts.library.queue.isEmpty ? "\(name) \(podcasts.library.queue.count)" : name
    }
}
