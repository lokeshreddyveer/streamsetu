import SwiftUI

/// What Home's last load produced, kept outside the view: the iPad builds Home again on every sidebar switch, and a rebuilt Home shows this at once
/// instead of reading the library again. One instance for the process, holding exactly what Home showed (replaced by each load, never added to).
@MainActor @Observable final class HomeStore {
    static let shared = HomeStore()
    var content: DiscoverContent?
    var featured: [LibraryItem] = []
    var resume: [ContinueItem] = []
    var recentChannels: [Channel] = []
    var topChannels: [Channel] = []
    var upNext: [HistoryService.UpNextEntry] = []
    var watchLater: [LibraryItem] = []
    var nowPlaying: [String: String] = [:]
    var loaded = false
    /// Where each row was scrolled to sideways. Kept here with the rest, so a Home built again (iPad sidebar switch) puts every row back.
    @ObservationIgnored let shelves = ShelfMemory()
    /// Not observed: the inputs the content was loaded for, the count of second taps on Home it was loaded under, and which load is the newest
    /// (loads overlap; only the newest may publish).
    @ObservationIgnored var loadedKey = ""
    @ObservationIgnored var resets = 0
    @ObservationIgnored var latestLoad = 0

    /// Shown content may be reused when nothing it was built from has changed and Home was not taken back to its start.
    func reusable(key: String, resets now: Int) -> Bool { loaded && loadedKey == key && resets == now }

    /// A second tap on Home takes it back to its start: nothing is kept.
    func clear() {
        content = nil; featured = []; resume = []; recentChannels = []; topChannels = []; upNext = []; watchLater = []; nowPlaying = [:]
        loaded = false; loadedKey = ""; shelves.clear()
    }
}
