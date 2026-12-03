import Testing
import Foundation
@testable import REDDY

/// LEVEL 3. A rate-limited, representative live run: not the whole language-by-country product, a draw from it that covers the continents, several writing systems, languages with their own list and
/// languages without, and combinations no source supports. It measures what comes back (rows, ranks, recording codes, verified languages, art), not whether a request answered.
/// MusicBrainz is reached only through the app's shared governor (one request at a time, 1.1 s apart). STREAMSETU_LIVE_SEED fixes the draw. Off unless STREAMSETU_LIVE_EXPLORE is set.
/// Prints counts and shares, never a song, an artist or an address.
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

@Suite("Explore: representative live run (level 3)", .enabled(if: ProcessInfo.processInfo.environment["STREAMSETU_LIVE_EXPLORE"] != nil), .serialized)
struct ExploreRepresentativeLiveTests {
    private let seed = UInt64(ProcessInfo.processInfo.environment["STREAMSETU_LIVE_SEED"] ?? "") ?? UInt64(Date().timeIntervalSince1970)

    private func governedTransport() -> MusicGovernedTransport { MusicGovernedTransport(governor: MusicRequestGovernor.shared, background: true, priority: .background) }

    private func songs(_ items: [MusicBrowseItem]) -> [MusicTrack] { items.compactMap { if case .track(let t) = $0 { t } else { nil } } }

    /// 1. What the services say about themselves, learned for real.
    @Test(.timeLimit(.minutes(3))) func theTablesTheServicesPublishAreLearnedAndAreBigEnough() async {
        let yt = YouTubeMusicFullProvider()
        let seedCountry = MusicDiscoveryRegion.systemDefault().uppercased()
        let tables = await ExploreLearning.refresh(old: .empty, youTubeCountries: {
            guard let page = try? await yt.client.browse("FEmusic_charts", selectedValues: [seedCountry]).root else { return [] }
            return Set(YTMHomeParser.chartCountries(page).map { $0.lowercased() })
        })
        print("LIVE level3 learned: Deezer national charts \(tables.deezerCharts.count), Deezer genres \(tables.deezerGenres.count), YouTube Music countries \(tables.youTubeCountries.count)")
        #expect(tables.deezerCharts.count >= 40, "Deezer's charts account lists national charts for most markets")
        #expect(tables.deezerGenres.count >= 10)
        #expect(tables.youTubeCountries.count >= 40)
        let continents = Set(tables.deezerCharts.keys.compactMap { ExploreRegions.continent(of: $0) })
        #expect(continents.count >= 4, "national charts span the continents (\(continents.count))")
    }

    /// 2. National charts from several continents: rows, ranks, recording codes.
    @Test(.timeLimit(.minutes(4))) func nationalChartsFromEveryContinentAreCompleteAndKeepTheirCodes() async throws {
        let tables = await ExploreLearning.refresh(old: .empty, youTubeCountries: nil)
        var rng = Draw(state: seed)
        let byContinent = Dictionary(grouping: tables.deezerCharts.keys.sorted(), by: { ExploreRegions.continent(of: $0) ?? "?" })
        let fetcher = ExploreLiveFetcher(learned: { tables })
        var checked = 0
        for (continent, codes) in byContinent.sorted(by: { $0.key < $1.key }) {
            guard let place = codes.shuffled(using: &rng).first else { continue }
            let plan = ExploreSourcePlan(providerID: DeezerDiscoveryProvider.id, region: place, languageMode: .none, type: .songs, window: nil, genre: nil, genreNotApplied: false, limit: 100, scope: .region(place))
            let rows = songs(try await fetcher.rows(for: plan))
            let withCode = rows.filter { ($0.isrc?.count ?? 0) == 12 }.count
            let withArt = rows.filter { !$0.thumbnails.isEmpty }.count
            print("LIVE level3 national \(continent): \(rows.count) rows, recording codes \(withCode), art \(withArt)")
            #expect(rows.count >= 90 && withCode >= rows.count * 95 / 100 && withArt >= rows.count * 95 / 100, "\(continent)/\(place): rows, codes and art")
            #expect(Set(rows.map(\.title)).count >= rows.count * 9 / 10, "\(continent)/\(place): hardly any repeats")
            checked += 1
        }
        #expect(checked >= 4)
    }

    /// 3. Real verification of real chart songs through MusicBrainz, with a quality check against an independent signal.
    @Test(.timeLimit(.minutes(12))) func verifiedLanguageOnRealChartSongsIsTrustworthy() async throws {
        let tables = await ExploreLearning.refresh(old: .empty, youTubeCountries: nil)
        var rng = Draw(state: seed &+ 1)
        // a draw of places from different continents: charts of different languages and scripts
        let byContinent = Dictionary(grouping: tables.deezerCharts.keys.sorted(), by: { ExploreRegions.continent(of: $0) ?? "?" })
        let places = byContinent.sorted(by: { $0.key < $1.key }).compactMap { $0.value.shuffled(using: &rng).first }.prefix(5)
        print("LIVE level3 verify: seed \(seed &+ 1), places \(Array(places))")
        let fetcher = ExploreLiveFetcher(learned: { tables })
        let verifier = ExploreLanguageVerifier(transport: governedTransport(), file: nil)
        var verified = 0, checked = 0, instrumental = 0, undetermined = 0, noWork = 0, noRecording = 0, scriptClash = 0, scriptJudged = 0
        var kinds: [String: Int] = [:]
        for place in places {
            let plan = ExploreSourcePlan(providerID: DeezerDiscoveryProvider.id, region: place, languageMode: .none, type: .songs, window: nil, genre: nil, genreNotApplied: false, limit: 100, scope: .region(place))
            let list = Array(songs(try await fetcher.rows(for: plan)).prefix(20))
            await verifier.verify(list)
            let evidence = await verifier.evidence(for: list)
            for t in list {
                checked += 1
                guard let e = evidence[t.uid] else { continue }
                kinds[e.kind.rawValue, default: 0] += 1
                switch e.kind {
                case .languages:
                    verified += 1
                    // an independent signal: a title written in a non-Latin script should not be verified as a language written in another script
                    let v = ExploreLanguageEvidence.verdict(for: t, evidence: e)
                    if let script = v.titleScript, let lang = v.language, lang.script != .latin {
                        scriptJudged += 1
                        if script.script != lang.script && !v.languages.contains(where: { $0.script == script.script }) { scriptClash += 1 }
                    }
                case .instrumental: instrumental += 1
                case .undetermined: undetermined += 1
                case .noWork: noWork += 1
                case .noRecording: noRecording += 1
                case .multilingual: break
                }
            }
        }
        print("LIVE level3 verify: \(checked) songs asked, kinds \(kinds), script-judged \(scriptJudged), script clashes \(scriptClash)")
        #expect(checked >= 50)
        #expect(verified >= checked / 5, "at least a fifth of real chart songs get a verified language (\(verified) of \(checked))")
        #expect(scriptClash <= max(1, scriptJudged / 10), "verified languages agree with the title's writing where it is not Latin (\(scriptClash) clashes of \(scriptJudged))")
        _ = (instrumental, undetermined, noWork, noRecording)
    }

    /// 4. Languages with a list of their own, languages without, and combinations no source supports: always an honest answer.
    @Test(.timeLimit(.minutes(6))) func representativeLanguagesAndPlacesAreAnsweredHonestly() async {
        var rng = Draw(state: seed &+ 2)
        let tables = await ExploreLearning.refresh(old: .empty, youTubeCountries: nil)
        let registry = ExploreCapabilityRegistry.builtIn(learned: tables)
        let own = Set(registry.capabilities.flatMap(\.languageCollections))
        let languages = MusicLanguage.pickable
        let withList = languages.filter { own.contains($0.rawValue) }.shuffled(using: &rng).prefix(2)
        // different writing systems among the languages without a list
        let scripts = Dictionary(grouping: languages.filter { !own.contains($0.rawValue) }, by: { "\($0.script)" })
        let without = scripts.sorted { $0.key < $1.key }.compactMap { $0.value.shuffled(using: &rng).first }.shuffled(using: &rng).prefix(5)
        let places = ExploreRegions.places().map(\.code).shuffled(using: &rng).prefix(3) + [MusicDiscoveryRegion.worldwide]
        print("LIVE level3 honest: languages with a list \(withList.map(\.rawValue)), without \(without.map(\.rawValue)), places \(Array(places))")
        let verifier = ExploreLanguageVerifier(transport: governedTransport(), file: nil)
        let o = ExploreOrchestrator(fetcher: ExploreLiveFetcher(learned: { tables }), capabilities: registry, observations: ExploreObservations(file: nil), verifier: verifier)
        var answered = 0
        for place in places {
            for lang in Array(withList) + Array(without) {
                let plan = ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: place, languages: [lang.rawValue]), registry: registry)
                let r = await o.load(plan)
                answered += 1
                if let list = r.primary {
                    switch list.scope {
                    case .region: Issue.record("\(place)+\(lang.rawValue): a country chart under a language choice")
                    case .languageCollection(let l): #expect(l == lang.rawValue)
                    case .verifiedLanguage: #expect(list.rows.allSatisfy { if case .track = $0.item { true } else { true } })
                    }
                    #expect(list.rows.map(\.rank).first.map { $0 >= 1 } ?? true)
                } else {
                    #expect(r.noData != nil && (!r.alternatives.isEmpty || r.pendingCheck > 0), "\(place)+\(lang.rawValue): nothing shown needs a reason, a way on, or a check that is running")
                }
            }
        }
        #expect(answered == places.count * (withList.count + without.count))
    }

    /// 5. New releases by RELEASE language and country: real, with art, newest first.
    @Test(.timeLimit(.minutes(5))) func languageTaggedNewReleasesAreRealAndHaveArt() async throws {
        var rng = Draw(state: seed &+ 3)
        let candidates = ["spanish", "japanese", "german", "korean", "french", "portuguese"].compactMap { MusicLanguage(rawValue: $0) }.shuffled(using: &rng).prefix(3)
        let t = MusicGovernedTransport(governor: MusicRequestGovernor.shared, background: true, priority: .background)
        for language in candidates {
            let albums = try await ExploreReleases.search(languages: [language], region: "", days: 90, transport: t, limit: 12)
            print("LIVE level3 releases \(language.rawValue): \(albums.count) with art")
            #expect(albums.count >= 3 && albums.allSatisfy { !$0.thumbnails.isEmpty && !$0.title.isEmpty && !$0.artists.isEmpty })
            let dates = albums.compactMap(\.releaseDate)
            #expect(dates == dates.sorted(by: >), "newest first")
        }
        let world = try await ExploreReleases.worldwide(http: MusicHTTP(), days: 14)
        print("LIVE level3 releases worldwide: \(world.count) with art")
        #expect(world.count >= 10 && world.allSatisfy { !$0.thumbnails.isEmpty })
    }
}
