import Testing
import Foundation
@testable import REDDY

/// The most widely spoken languages through the Explore page's model, each in the countries where it is spoken and in the world: what the page shows, from which source, how the list is justified (the
/// source's own list for the language, or songs of a chart checked to be in it) and what it says when there is nothing. The language-to-country pairs come from the app's own language table (`MusicLanguageCatalog`),
/// not from this file. Off unless STREAMSETU_LIVE_EXPLORE is set. Prints counts and reasons, never a song or an artist.
@MainActor @Suite("Explore: the most spoken languages on live data", .enabled(if: ProcessInfo.processInfo.environment["STREAMSETU_LIVE_EXPLORE"] != nil), .serialized)
struct ExploreTopLanguagesLiveTests {
    /// Languages by number of speakers worldwide (a ranking, not a claim about any one song), by name, read through the app's language catalogue; one that the catalogue does not know is skipped and said.
    private let ranking = ["english", "mandarin", "hindi", "spanish", "french", "arabic", "bengali", "portuguese", "russian", "urdu", "indonesian", "german", "japanese", "korean", "turkish", "vietnamese", "italian", "thai", "persian", "polish"]

    private func model(region: String) -> (ExploreModel, () -> Void) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("exploretop-\(UUID().uuidString)", isDirectory: true)
        let suite = "exploretop.\(UUID().uuidString)"
        let defaults = UserDefaults.test(suiteName: suite)!
        defaults.set(region, forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        for id in [ITunesChartsDiscoveryProvider.id, JioSaavnDiscoveryProvider.id, DeezerDiscoveryProvider.id, ListenBrainzDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id, ExploreCapabilityRegistry.spotifyRegistryID] { hub.registry.setEnabled(true, id: id) }
        let m = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults))
        return (m, { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) })
    }

    private func settle(_ m: ExploreModel) async {
        try? await Task.sleep(nanoseconds: 300_000_000)
        let end = Date().addingTimeInterval(40)
        while Date() < end, m.chart.isLoading { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    @Test(.timeLimit(.minutes(15))) func eachTopLanguageInItsCountriesAndTheWorld() async {
        let (m, done) = model(region: ""); defer { done() }
        m.choose(tab: .charts)
        var summary: [(String, Int, Int)] = []   // language, places asked, places with a list
        for raw in ranking {
            guard let lang = MusicLanguage(stated: raw) else { print("LIVE explore top: \(raw) is not in the app's language catalogue"); continue }
            let homes = MusicLanguageCatalog.countries(of: lang).prefix(3).map { $0 }
            var asked = 0, answered = 0
            for place in homes + [""] {
                m.choose(region: place); m.choose(languages: [lang.rawValue]); await settle(m)
                asked += 1
                let r = m.chart.result
                let name = place.isEmpty ? "world" : place
                if let list = r?.primary {
                    answered += 1
                    print("LIVE explore top \(raw) in \(name): \(list.providerID) \(list.count) rows, \(list.scope), unknown-language rows \(r?.unknownLanguage ?? 0)")
                    #expect(list.rows.map(\.rank).first == 1)
                } else {
                    print("LIVE explore top \(raw) in \(name): none (\(String(describing: r?.noData))), buttons \(r?.alternatives.map { String(describing: $0.kind) } ?? []), unknown-language rows \(r?.unknownLanguage ?? 0)")
                    #expect(r?.noData != nil && !(r?.alternatives.isEmpty ?? true))
                }
            }
            summary.append((raw, asked, answered))
        }
        print("LIVE explore top summary: " + summary.map { "\($0.0) \($0.2)/\($0.1)" }.joined(separator: ", "))
    }
}
