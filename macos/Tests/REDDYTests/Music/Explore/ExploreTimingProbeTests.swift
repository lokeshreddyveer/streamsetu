import Testing
import Foundation
@testable import REDDY

/// Live timing of what a person waits for: from choosing a place to the first list on the page. Off unless STREAMSETU_LIVE_EXPLORE is set. Prints seconds only.
@MainActor @Suite("Explore: how long the first list takes", .enabled(if: ProcessInfo.processInfo.environment["STREAMSETU_LIVE_EXPLORE"] != nil), .serialized)
struct ExploreTimingProbeTests {
    @Test func timeToFirstList() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tp-\(UUID().uuidString)", isDirectory: true)
        let suite = "tp.\(UUID().uuidString)"; let defaults = UserDefaults.test(suiteName: suite)!
        defaults.set("us", forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        for id in [ITunesChartsDiscoveryProvider.id, JioSaavnDiscoveryProvider.id, DeezerDiscoveryProvider.id, ListenBrainzDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id, ExploreCapabilityRegistry.spotifyRegistryID] { hub.registry.setEnabled(true, id: id) }
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let m = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults))
        func wait(_ label: String, _ done: () -> Bool) async {
            let t0 = Date(); let end = t0.addingTimeInterval(40)
            while Date() < end, !done() { try? await Task.sleep(nanoseconds: 50_000_000) }
            print("TIMING \(label): \(String(format: "%.2f", Date().timeIntervalSince(t0))) s\(done() ? "" : " (not ready after 40 s)")")
        }
        m.choose(tab: .discover); m.reload()
        await wait("discover top songs, cold") { m.preview.result?.primary != nil || m.preview.result?.noData != nil }
        await wait("discover new releases") { m.releases.list != nil }
        m.ensureLoaded(.asides); m.ensureLoaded(.community); m.ensureLoaded(.categories)
        await wait("albums shelf") { m.albums.result != nil }
        await wait("community shelf") { m.community.result != nil }
        await wait("moods and genres shelf") { m.categories != nil }
        m.choose(tab: .charts)
        await wait("charts tab") { m.chart.result?.primary != nil || m.chart.result?.noData != nil }
        m.choose(region: "jp")
        await wait("charts, another country") { !m.chart.isLoading && m.chart.result?.primary?.scope == .region("jp") }
        m.push(.country("fr"))
        await wait("country page top songs") { !m.preview.isLoading && m.preview.result != nil }
        await wait("country page albums") { !m.albums.isLoading && m.albums.result != nil }
        m.pop(); m.choose(tab: .charts); m.choose(languages: ["hindi"])
        await wait("charts, a language") { !m.chart.isLoading && m.chart.result != nil }
    }
}
