import Testing
import Foundation
@testable import REDDY

/// The Explore page's own model on LIVE data: the same code the screen runs (ExploreModel with the real fetcher), driven through scenarios a person goes through. Countries and languages are drawn at random
/// from the app's catalogue (none named here); STREAMSETU_LIVE_SEED fixes the draw. Off unless STREAMSETU_LIVE_EXPLORE is set. Prints counts, never a song or an artist.
private struct Draw: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

@MainActor @Suite("Explore: the page on live data", .enabled(if: ProcessInfo.processInfo.environment["STREAMSETU_LIVE_EXPLORE"] != nil), .serialized)
struct ExploreScreenLiveTests {
    private let seed = UInt64(ProcessInfo.processInfo.environment["STREAMSETU_LIVE_SEED"] ?? "") ?? UInt64(Date().timeIntervalSince1970)

    private func model(region: String = "us") -> (ExploreModel, () -> Void) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("exploreliveui-\(UUID().uuidString)", isDirectory: true)
        let suite = "exploreliveui.\(UUID().uuidString)"
        let defaults = UserDefaults.test(suiteName: suite)!
        defaults.set(region, forKey: MusicDiscoveryRegion.defaultsKey)
        let hub = MusicHub(directory: root, defaults: defaults)
        for id in [ITunesChartsDiscoveryProvider.id, JioSaavnDiscoveryProvider.id, DeezerDiscoveryProvider.id, ListenBrainzDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id] { hub.registry.setEnabled(true, id: id) }
        hub.registry.setEnabled(true, id: ExploreCapabilityRegistry.spotifyRegistryID)
        let m = ExploreModel(hub: hub, defaults: defaults, choice: MusicRegionChoice(defaults: defaults))
        return (m, { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) })
    }

    private func settle(_ m: ExploreModel, timeout: TimeInterval = 40) async {
        try? await Task.sleep(nanoseconds: 300_000_000)
        let end = Date().addingTimeInterval(timeout)
        while Date() < end, m.chart.isLoading || m.preview.isLoading || m.community.isLoading { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    private func rowsOK(_ list: ExploreRankedList<MusicBrowseItem>, _ label: String) {
        let ranks = list.rows.map(\.rank)
        #expect(ranks == ranks.sorted() && Set(ranks).count == ranks.count && ranks.first == 1, "\(label): ranks are the source's, in order")
        var seen = Set<String>(); var dupes = 0
        for r in list.rows where !seen.insert(ExploreItemKey.key(r.item)).inserted { dupes += 1 }
        #expect(dupes <= max(2, list.count / 10), "\(label): \(dupes) repeated rows")
        let bare = list.rows.filter { switch $0.item { case .track(let t): t.title.isEmpty || t.artists.isEmpty; case .album(let a): a.title.isEmpty; case .artist(let a): a.name.isEmpty; case .playlist(let p): p.name.isEmpty } }.count
        #expect(bare == 0, "\(label): \(bare) rows without a name")
    }

    /// 1. The community list: ListenBrainz's songs, worldwide, whatever country is chosen, and never in the country's chart.
    @Test(.timeLimit(.minutes(3))) func communityPicksAreListenBrainzAndWorldwide() async {
        let (m, done) = model(region: "in"); defer { done() }
        m.loadCommunity(); await settle(m)
        let list = m.community.result?.primary
        print("LIVE explore page community: \(list?.providerID ?? "none") \(list?.count ?? 0) rows, scope \(String(describing: list?.scope)), as of \(String(describing: list?.asOf))")
        #expect(list?.providerID == ListenBrainzDiscoveryProvider.id)
        #expect(list?.scope == .region(MusicDiscoveryRegion.worldwide))
        if let list { #expect(list.count >= 10, "a week of listens gives at least ten songs"); rowsOK(list, "community"); #expect(list.rows.allSatisfy { if case .track = $0.item { true } else { false } }) }
        m.choose(region: "jp")
        #expect(m.community.result?.primary?.scope == .region(MusicDiscoveryRegion.worldwide), "choosing a country does not change the community list")
    }

    /// 2. Country by country: a random country's chart is that country's own, or an honest reason with buttons.
    @Test(.timeLimit(.minutes(8))) func randomCountriesGiveTheirOwnChartOrAReason() async {
        var rng = Draw(state: seed)
        let places = MusicDiscoveryRegion.supported.map(\.code).shuffled(using: &rng).prefix(8).map { $0 }
        print("LIVE explore page countries: seed \(seed), \(places)")
        let (m, done) = model(); defer { done() }
        m.choose(tab: .charts)
        for code in places {
            m.choose(region: code); await settle(m)
            let r = m.chart.result
            if let list = r?.primary {
                print("LIVE explore page \(code): \(list.providerID) \(list.count) rows")
                #expect(list.scope == .region(code), "\(code): the chart is the country's own")
                rowsOK(list, code)
            } else {
                print("LIVE explore page \(code): none (\(String(describing: r?.noData))), \(r?.alternatives.count ?? 0) buttons")
                #expect(r?.noData != nil && !(r?.alternatives.isEmpty ?? true), "\(code): no list needs a reason and a way on")
            }
            #expect(m.selection.region == code, "\(code): the choice stays what the person chose")
        }
    }

    /// 3. Language over a country: random languages in random countries. A list that is shown is the language's (by the source's own statement or checked rows), never another language's.
    @Test(.timeLimit(.minutes(8))) func randomLanguagesInRandomCountriesAreNeverFilledWithOthers() async {
        var rng = Draw(state: seed &+ 1)
        let countries = MusicDiscoveryRegion.supported.map(\.code).shuffled(using: &rng).prefix(4).map { $0 } + ["in", ""]
        let langs = MusicLanguage.allCases.filter { $0.script != .latin }.shuffled(using: &rng).prefix(4).map(\.rawValue) + ["telugu", "hindi"]
        print("LIVE explore page language: seed \(seed &+ 1), countries \(countries), languages \(langs)")
        let (m, done) = model(); defer { done() }
        m.choose(tab: .charts)
        for c in countries {
            for l in langs {
                m.choose(region: c); m.choose(languages: [l]); await settle(m)
                let r = m.chart.result
                if let list = r?.primary {
                    print("LIVE explore page \(c.isEmpty ? "world" : c)+\(l): \(list.providerID) \(list.count) rows, \(list.scope)")
                    switch list.scope {
                    case .region: Issue.record("\(c)+\(l): a country chart shown for a language choice")
                    case .languageCollection(let raw): #expect(raw == l, "\(c)+\(l): a list of another language")
                    case .verifiedLanguage(let raw, _): #expect(raw.contains(l))
                    }
                    rowsOK(list, "\(c)+\(l)")
                } else {
                    print("LIVE explore page \(c.isEmpty ? "world" : c)+\(l): none (\(String(describing: r?.noData))), \(r?.alternatives.count ?? 0) buttons")
                    #expect(r?.noData != nil && !(r?.alternatives.isEmpty ?? true), "\(c)+\(l): no list needs a reason and buttons")
                }
            }
        }
    }

    /// 4. Rapid switching: many choices in a row; only the last one is shown, and the page is not stuck loading.
    @Test(.timeLimit(.minutes(4))) func clickingThroughCountriesShowsOnlyTheLast() async {
        var rng = Draw(state: seed &+ 2)
        let places = MusicDiscoveryRegion.supported.map(\.code).shuffled(using: &rng).prefix(10).map { $0 }
        let (m, done) = model(); defer { done() }
        m.choose(tab: .charts)
        for c in places { m.choose(region: c); try? await Task.sleep(nanoseconds: 40_000_000) }
        await settle(m)
        let last = places.last!
        print("LIVE explore page rapid: ended on \(last), shows \(String(describing: m.chart.result?.primary?.scope))")
        #expect(!m.chart.isLoading, "the page stopped loading")
        if let scope = m.chart.result?.primary?.scope { #expect(scope == .region(last), "an answer for an earlier country was shown") }
    }

    /// 5. Every chart type and window for the chosen place, with explicit songs hidden and shown.
    @Test(.timeLimit(.minutes(6))) func chartTypesWindowsAndTheExplicitFilter() async {
        let (m, done) = model(region: ""); defer { done() }
        m.choose(tab: .charts)
        for type in [ExploreChartType.songs, .albums, .artists] {
            for window in ExploreTimeWindow.allCases {
                m.choose(type: type); m.choose(window: window); await settle(m)
                if let l = m.chart.result?.primary { print("LIVE explore page world \(type.rawValue)/\(window.rawValue): \(l.providerID) \(l.count) rows"); rowsOK(l, "\(type)/\(window)") }
                else { print("LIVE explore page world \(type.rawValue)/\(window.rawValue): none (\(String(describing: m.chart.result?.noData)))") }
            }
        }
        m.choose(type: .songs); m.set(hideExplicit: false); await settle(m)
        let shown = m.chart.result?.primary
        m.set(hideExplicit: true); await settle(m)
        let hidden = m.chart.result?.primary
        if let shown, let hidden {
            let explicitShown = shown.rows.filter { if case .track(let t) = $0.item { t.explicit == true } else { false } }.count
            print("LIVE explore page explicit: shown list has \(explicitShown) explicit of \(shown.count); with the filter \(hidden.count) rows, \(hidden.hiddenByFilters) hidden")
            #expect(hidden.rows.allSatisfy { if case .track(let t) = $0.item { t.explicit != true } else { true } }, "explicit rows remain with the filter on")
            #expect(hidden.rows.map(\.rank).allSatisfy { shown.rows.map(\.rank).contains($0) }, "ranks stay the source's after filtering")
            #expect(hidden.count + hidden.hiddenByFilters == shown.count || explicitShown == 0)
        }
        m.set(hideExplicit: false)
    }

    /// 6. The Discover page: songs preview for the chosen place, the community list and the language tiles, all at once.
    @Test(.timeLimit(.minutes(3))) func discoverFillsItsSectionsTogether() async {
        for region in ["us", "in", ""] {
            let (m, done) = model(region: region); defer { done() }
            m.reload(); await settle(m)
            let p = m.preview.result?.primary, c = m.community.result?.primary
            print("LIVE explore page discover \(region.isEmpty ? "world" : region): preview \(p?.count ?? 0) rows from \(p?.providerID ?? "none"), community \(c?.count ?? 0), language tiles \(m.languageTiles.count)")
            #expect(p != nil || m.preview.result?.noData != nil)
            #expect(c != nil, "the community list loads")
            #expect(m.languageTiles.count <= 8)
            if let p { #expect(p.count <= 50); rowsOK(p, "discover " + region) }
        }
    }

    /// 7. Offline: with no network and nothing saved, the page says so with a way to try again; it never invents a list.
    @Test func offlineWithNothingSavedSaysSo() async {
        let o = ExploreOrchestrator(fetcher: ExploreLiveFetcher(), capabilities: .builtIn())
        let plan = ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: "us"), registry: .builtIn())
        let r = await o.load(plan, preferences: ExplorePreferences(), offline: true)
        print("LIVE explore page offline: primary \(r.primary == nil ? "none" : "present"), reason \(String(describing: r.noData))")
        #expect(r.primary == nil && r.noData == .offline)
    }

    /// 8. After a list has been read, asking again at once costs no request (the cache), and the second read says when the list was made.
    @Test(.timeLimit(.minutes(2))) func theSecondAskIsFromTheCache() async {
        let (m, done) = model(region: "us"); defer { done() }
        m.choose(tab: .charts); await settle(m)
        let first = m.chart.result?.primary
        let started = Date()
        m.reload(); await settle(m)
        let again = m.chart.result?.primary
        print("LIVE explore page cache: first \(first?.count ?? 0) rows, second answered in \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
        #expect(first?.rows.map(\.rank) == again?.rows.map(\.rank))
        #expect(first?.asOf == again?.asOf, "the stored list was used, not read again")
    }
}
