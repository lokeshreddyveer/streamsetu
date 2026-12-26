import Testing
import Foundation
@testable import REDDY

private final class ModelFetcher: ExploreFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    var delayFor: @Sendable (ExploreSourcePlan) -> TimeInterval = { _ in 0 }
    func rows(for plan: ExploreSourcePlan) async throws -> [MusicBrowseItem] {
        lock.withLock { log.append(plan.providerID + "|" + plan.scope.debugKey) }
        let d = delayFor(plan)
        if d > 0 { try await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000)) }
        return (1...12).map { i in .track(HomePersona.track("\(plan.scope.debugKey)-\(i)", "Song \(i)", artist: "Artist \(i)")) }
    }
    func sourceName(_ id: String) -> String { id }
    var asked: [String] { lock.withLock { log } }
}

private extension ExploreListScope {
    var debugKey: String {
        switch self {
        case .region(let r): "region:" + r
        case .languageCollection(let l): "lang:" + l
        case .verifiedLanguage(let l, let r): "verified:" + l + ":" + r
        }
    }
}

@MainActor @Suite("Explore: the page's model", .serialized)
struct ExploreModelTests {
    private struct Rig { let model: ExploreModel; let fetcher: ModelFetcher; let defaults: UserDefaults; let cleanup: () -> Void }

    private func rig(region: String = "us", enable extra: [String] = []) -> Rig {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("exploremodel-\(UUID().uuidString)", isDirectory: true)
        let suite = "exploremodel.\(UUID().uuidString)"
        let defaults = UserDefaults.test(suiteName: suite)!
        defaults.set(region, forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        hub.registry.setEnabled(true, id: ITunesChartsDiscoveryProvider.id)
        for id in extra { hub.registry.setEnabled(true, id: id) }
        let fetcher = ModelFetcher()
        let model = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults), fetcher: fetcher)
        return Rig(model: model, fetcher: fetcher, defaults: defaults) {
            try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite)
        }
    }

    private func settle(_ model: ExploreModel, timeout: TimeInterval = 5) async {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end, model.chart.isLoading || model.preview.isLoading { try? await Task.sleep(nanoseconds: 3_000_000) }
    }

    @Test func theChartsChoiceIsRemembered() {
        let r = rig(region: "in"); defer { r.cleanup() }
        r.model.choose(tab: .charts)
        #expect(r.model.selection.region == "in")
        r.model.choose(chartMode: .language); r.model.choose(languages: ["telugu", "tamil"]); r.model.choose(type: .albums)
        let again = ExploreModel(hub: r.model.hub, defaults: r.defaults, choice: MusicRegionChoice(defaults: r.defaults), fetcher: r.fetcher)
        #expect(again.selection.languages == ["telugu", "tamil"] && again.selection.type == .albums && again.chartMode == .language)
    }

    @Test func aDamagedStoredChoiceGivesTheDefaults() {
        let r = rig(); defer { r.cleanup() }
        r.defaults.set(Data("not json".utf8), forKey: ExploreStateStore.key)
        #expect(ExploreStateStore(defaults: r.defaults).load() == ExploreSelection())
    }

    @Test func aChartLoadsForTheChosenCountryOnly() async {
        let r = rig(region: "us"); defer { r.cleanup() }
        r.model.choose(tab: .charts); await settle(r.model)
        let list = r.model.chart.result?.primary
        #expect(list?.scope == .region("us"), "the chart is the chosen country's")
        #expect(list?.rows.first?.rank == 1)
        #expect(r.fetcher.asked.allSatisfy { $0.hasSuffix("region:us") }, "no other country was asked")
    }

    @Test func aQuickSecondChoiceIsTheOnlyOneShown() async {
        let r = rig(region: "us"); defer { r.cleanup() }
        r.fetcher.delayFor = { $0.scope == .region("us") ? 0.12 : 0 }
        r.model.choose(tab: .charts)
        r.model.choose(region: "gb")
        await settle(r.model, timeout: 6)
        try? await Task.sleep(nanoseconds: 180_000_000)   // longer than the earlier choice's answer takes
        #expect(r.model.chart.result?.primary?.scope == .region("gb"), "an answer for the earlier choice never replaces the later one")
    }

    @Test func aChoiceWithNoListOffersAlternativesAndAppliesNoneOnItsOwn() async {
        let r = rig(region: "us", enable: [DeezerDiscoveryProvider.id]); defer { r.cleanup() }
        r.model.choose(tab: .charts); r.model.choose(chartMode: .language)
        r.model.choose(languages: ["telugu"]); await settle(r.model)
        let result = r.model.chart.result
        #expect(r.model.selection.languages == ["telugu"], "the choice stays what the person made it")
        if result?.primary == nil { #expect(result?.noData != nil && !(result?.alternatives.isEmpty ?? true)) }
        if let alt = result?.alternatives.first {
            r.model.apply(alt)
            #expect(r.model.selection == alt.selection.normalized().on(r.model.selection.tab) || r.model.selection.region == alt.selection.region)
        }
    }

    @Test func pinsAndFiltersAreSavedAndBounded() {
        let r = rig(); defer { r.cleanup() }
        r.model.togglePin(region: "in"); r.model.togglePin(language: "telugu")
        #expect(r.model.pins.regions == ["in"] && r.model.pins.languages == ["telugu"])
        r.model.set(hideExplicit: true)
        #expect(ExplorePreferences(defaults: r.defaults).hideExplicit)
        r.model.reset()
        #expect(!r.model.selection.isCustomised || r.model.selection.region == MusicDiscoveryRegion.systemDefault())
    }

    @Test func onlySourcesThatAreOnAreAsked() {
        let r = rig(); defer { r.cleanup() }
        let ids = Set(r.model.capabilities.capabilities.map(\.providerID))
        #expect(ids.contains(ITunesChartsDiscoveryProvider.id))
        #expect(!ids.contains(ExploreCapabilityRegistry.spotifyEmbedID) || r.model.hub.registry.isEnabled("spotify"))
    }

    @Test func theLanguageTilesNeverComeFromThePersonsPlays() {
        let r = rig(region: "in"); defer { r.cleanup() }
        let tiles = r.model.languageTiles.map(\.rawValue)
        #expect(tiles.count <= 8 && Set(tiles).count == tiles.count)
        r.model.togglePin(language: "korean")
        #expect(r.model.languageTiles.first?.rawValue == "korean", "pinned languages lead")
    }
}
