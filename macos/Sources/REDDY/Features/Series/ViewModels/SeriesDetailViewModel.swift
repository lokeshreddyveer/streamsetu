import SwiftUI
import Observation

@MainActor @Observable
final class SeriesDetailViewModel {
    var detail: SeriesDetail? { didSet { refilter() } }
    var progress: [String: WatchProgress] = [:]
    var selectedSeason = 1 { didSet { if selectedSeason != oldValue { refilter() } } }
    var loading = true
    var error: String?
    var resumeTarget: Episode?

    /// The chosen season's episodes, worked out when the details or the season change (the page reads it several times per update; a long-running show has thousands of episodes).
    private(set) var episodesInSeason: [Episode] = []
    /// Counts progress reads, so an older read that finishes late never overwrites a newer one.
    private var progressGeneration = 0

    private func refilter() { episodesInSeason = detail?.episodes.filter { $0.seasonNumber == selectedSeason } ?? [] }

    func load(_ series: Series, _ c: AppContainer) async {
        loading = true
        do {
            let d = try await c.details.series(id: series.id)
            detail = d
            if !d.seasons.contains(where: { $0.number == selectedSeason }) { selectedSeason = d.seasons.first?.number ?? 1 }
            error = nil
        } catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        loading = false
        await reloadProgress(series, c)
        if let t = resumeTarget { selectedSeason = t.seasonNumber }
    }

    /// The series' resume points and the episode Play starts, read off the main thread (the resume target reads every episode of the series).
    func reloadProgress(_ series: Series, _ c: AppContainer) async {
        await refreshProgress(series.id, c) {}
    }

    /// The write runs off the main thread too: it waits for the database writer, which a playlist sync can hold for a while.
    func markWatched(_ e: Episode, _ series: Series, _ c: AppContainer, watched: Bool) {
        let id = e.id, seriesID = series.id, duration = e.durationSeconds ?? 1
        Task {
            await refreshProgress(seriesID, c) {
                if watched { try? c.historyRepo.markWatched(itemID: id, kind: .episode, seriesID: seriesID, duration: duration) }
                else { try? c.historyRepo.clearProgress(itemID: id) }
            }
        }
    }

    /// Runs `before` (a write, or nothing), then reads the progress and the resume target on a background thread, and applies the answer unless a newer read started meanwhile.
    private func refreshProgress(_ seriesID: String, _ c: AppContainer, before: @escaping @Sendable () -> Void) async {
        progressGeneration += 1
        let gen = progressGeneration
        let (list, target) = await Task.detached(priority: .userInitiated) { () -> ([WatchProgress], Episode?) in
            before()
            return ((try? c.historyRepo.progress(forSeries: seriesID)) ?? [], try? c.history.resumeTarget(seriesID: seriesID))
        }.value
        guard gen == progressGeneration else { return }
        progress = Dictionary(list.map { ($0.itemID, $0) }, uniquingKeysWith: { a, _ in a })
        resumeTarget = target
    }
}
