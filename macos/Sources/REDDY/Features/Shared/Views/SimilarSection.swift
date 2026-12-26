import SwiftUI

/// "More Like This" under a movie or series: titles from the library that share its franchise, director, genre, cast or story, each with the reason it was chosen.
struct SimilarSection: View {
    let item: LibraryItem
    @Environment(\.container) private var container
    @Environment(AppState.self) private var state
    @Environment(AppRouter.self) private var router
    @State private var suggestions: [SimilarSuggestion] = []

    var body: some View {
        // A task on an empty view never runs, so something always exists here: a one-point clear line holds the loading step until there is a row to show.
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 1)
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    TitleSectionHeader(title: "More Like This")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: Spacing.md) {
                            ForEach(suggestions) { s in
                                VStack(alignment: .leading, spacing: 4) {
                                    MarkedPosterCard(item: s.item, width: 120,
                                                     onOpen: { PlayActions.open(s.item, router: router) },
                                                     onPlay: { if let c = container { PlayActions(container: c, toasts: state.toasts).play(s.item) } })
                                    Text(s.reason).font(Typography.caption).foregroundStyle(ColorTokens.textSecondary).lineLimit(1).frame(width: 120, alignment: .leading)
                                }
                            }
                        }.padding(.vertical, 4)
                    }
                }
            }
        }
        .task(id: item.id) {
            guard let c = container else { return }
            // The first row comes at once from the catalog; when the provider sends the cast and director, a second, sharper one replaces it.
            let service = SimilarService(catalog: c.catalog)
            let first = await Task.detached { service.suggestions(for: item, extras: nil) }.value
            suggestions = first
            let extras: ProviderExtras? = item.isSeries ? await c.details.extras(series: item.id) : await c.details.extras(movie: item.id)
            if let extras, !extras.cast.isEmpty || !extras.directors.isEmpty {
                suggestions = await Task.detached { service.suggestions(for: item, extras: extras) }.value
            }
        }
    }
}

/// A poster whose heart, tick, NEW and progress come from the title's own `TitleMarks`, read in this view's body: it draws again only when this title's marks change.
/// (Read by the screen around it, the app-wide sets made every poster on screen draw again for one heart or for each resume point saved during playback.)
struct MarkedPosterCard: View {
    let item: LibraryItem
    let width: CGFloat
    /// A fraction the screen knows better (Continue Watching's own), used before the saved one.
    var progress: Double? = nil
    /// Replaces the line under the title (a search that matched somebody in the title says who).
    var note: String? = nil
    let onOpen: () -> Void
    let onPlay: () -> Void
    @Environment(\.container) private var container
    @Environment(AppState.self) private var state

    var body: some View {
        let _ = Perf.bump("GridTileBody")
        let marks = TitleMarksStore.shared.marks(for: item.id, state: state, queue: container?.watchQueue).values
        var model = PosterCardModel(item: item, progress: progress, isFavorite: marks.isFavorite, isNew: marks.isNew, isWatched: marks.isWatched)
        model.liveProgressID = item.id          // the bar follows the title's own progress cell (see TitleProgressOverlay)
        if let note { model.subtitle = note }
        return ReddyPosterCard(model: model, width: width, onOpen: onOpen, onPlay: onPlay)
    }
}
