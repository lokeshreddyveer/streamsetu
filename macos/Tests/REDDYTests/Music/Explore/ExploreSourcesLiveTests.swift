import Testing
import Foundation
@testable import REDDY

/// Explore's sources on LIVE data: each source in the capability registry is asked for what the registry says it can give, with random countries and languages drawn from the app's own
/// catalogue (none named here), and what comes back is audited: how many rows, whether they are complete, how much language evidence the rows carry. Off unless STREAMSETU_LIVE_EXPLORE is set.
/// STREAMSETU_LIVE_SEED fixes the draw (printed, so a failure can be run again). Prints counts and shares, never a song or an artist.
private enum XL {
    static let on = ProcessInfo.processInfo.environment["STREAMSETU_LIVE_EXPLORE"] != nil

    struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }
    static var seed: UInt64 { UInt64(ProcessInfo.processInfo.environment["STREAMSETU_LIVE_SEED"] ?? "") ?? UInt64(Date().timeIntervalSince1970) }

    static func tracks(_ sections: [MusicBrowseSection]) -> [MusicTrack] { sections.flatMap { tracks(in: $0) } }
    static func tracks(in section: MusicBrowseSection) -> [MusicTrack] { section.items.compactMap { if case .track(let t) = $0 { t } else { nil } } }
    /// The most duplicates inside any one list of the sections (a song may be in two different lists of a source).
    static func duplicatesWithinLists(_ sections: [MusicBrowseSection]) -> Int { sections.map { audit(tracks(in: $0)).duplicates }.max() ?? 0 }

    struct Audit { var rows: Int; var withTitle: Int; var withArtist: Int; var withArt: Int; var duplicates: Int; var stated: Int; var script: Int; var unknown: Int; var explicit: Int }

    static func audit(_ list: [MusicTrack]) -> Audit {
        var a = Audit(rows: list.count, withTitle: 0, withArtist: 0, withArt: 0, duplicates: 0, stated: 0, script: 0, unknown: 0, explicit: 0)
        var seen = Set<String>()
        for t in list {
            if !t.title.isEmpty { a.withTitle += 1 }
            if !t.artists.isEmpty && !(t.artists.first?.name.isEmpty ?? true) { a.withArtist += 1 }
            if !t.thumbnails.isEmpty { a.withArt += 1 }
            if !seen.insert(t.providerID + ":" + t.id).inserted { a.duplicates += 1 }
            if t.explicit { a.explicit += 1 }
            let v = ExploreLanguageEvidence.verdict(for: t)
            if v.isVerified { a.stated += 1 } else if v.titleScript != nil { a.script += 1 } else { a.unknown += 1 }
        }
        return a
    }

    static func line(_ name: String, _ a: Audit) -> String {
        "LIVE explore \(name): rows \(a.rows), title \(a.withTitle), artist \(a.withArtist), art \(a.withArt), duplicates \(a.duplicates), explicit \(a.explicit); language evidence: stated \(a.stated), title script only \(a.script), none \(a.unknown)"
    }
}

@Suite("Explore: the sources on live data", .serialized, .enabled(if: XL.on))
struct ExploreSourcesLiveTests {
    @Test(.timeLimit(.minutes(6)))
    func appleChartsForRandomCountriesMatchWhatTheRegistrySays() async throws {
        let seed = XL.seed
        var rng = XL.SplitMix(state: seed)
        let countries = MusicDiscoveryRegion.supported.map(\.code).shuffled(using: &rng).prefix(14).map { $0 }
        print("LIVE explore apple: seed \(seed), countries \(countries)")
        let provider = ITunesChartsDiscoveryProvider()
        let registry = ExploreCapabilityRegistry.builtIn()
        let cap = try #require(registry.capability(ITunesChartsDiscoveryProvider.id))
        var answered = 0, silent: [String] = []
        for cc in countries {
            #expect(cap.serves(region: cc), "the registry says Apple serves any country")
            let started = Date()
            let sections = (try? await provider.featured(region: cc)) ?? []
            let songs = XL.tracks(sections)
            let took = Date().timeIntervalSince(started)
            if songs.isEmpty { silent.append(cc); print("LIVE explore apple \(cc): no chart (\(String(format: "%.1f", took)) s)"); continue }
            answered += 1
            let a = XL.audit(songs)
            print(XL.line("apple \(cc)", a) + ", \(String(format: "%.1f", took)) s")
            #expect(XL.duplicatesWithinLists(sections) == 0 && a.withTitle == a.rows && a.withArt >= a.rows * 9 / 10, "\(cc): incomplete rows or a song twice in one list")
            #expect(songs.count <= cap.maxRows + 25, "\(cc): more rows than Apple's limit")
        }
        print("LIVE explore apple: \(answered) of \(countries.count) countries answered; silent: \(silent)")
        #expect(answered >= countries.count * 6 / 10, "fewer than 60% of random countries have an Apple chart: \(silent)")
        #expect(!cap.serves(region: ""), "Apple publishes per country: no worldwide chart")
        #expect((try? await provider.featured(region: "")) == nil, "asked for worldwide, Apple says so and does not answer with a country")
    }

    @Test(.timeLimit(.minutes(4)))
    func theWorldwideSourcesAnswerAndTheirRowsAreComplete() async throws {
        let registry = ExploreCapabilityRegistry.builtIn()
        let sources: [(String, any MusicRegionalDiscovery & MusicMetadataProvider)] = []
        _ = sources
        for (name, load): (String, () async throws -> [MusicBrowseSection]) in [
            (DeezerDiscoveryProvider.id, { try await DeezerDiscoveryProvider().featured() }),
            (ListenBrainzDiscoveryProvider.id, { try await ListenBrainzDiscoveryProvider().featured() }),
            (AudiusTrendingDiscoveryProvider.id, { try await AudiusTrendingDiscoveryProvider().featured() })] {
            let cap = try #require(registry.capability(name))
            let sections = try await load()
            let songs = XL.tracks(sections)
            let a = XL.audit(songs)
            print(XL.line(name, a) + ", sections \(sections.count), registry says worldwide \(cap.servesWorldwide)")
            #expect(cap.servesWorldwide && !cap.serves(region: "us"), "\(name): the registry's claim about countries")
            #expect(!sections.isEmpty, "\(name): nothing came back")
            let albums = sections.flatMap { $0.items }.filter { if case .album = $0 { true } else { false } }.count
            if a.rows > 0 { #expect(XL.duplicatesWithinLists(sections) == 0 && a.withTitle == a.rows && a.withArtist >= a.rows * 9 / 10, "\(name): incomplete rows or a song twice in one list") }
            #expect(a.rows + albums > 0, "\(name): neither songs nor albums came back")
        }
    }

    @Test(.timeLimit(.minutes(8)))
    func jioSaavnsListsForRandomLanguagesAreTheLanguagesTheRegistryNames() async throws {
        let seed = XL.seed
        var rng = XL.SplitMix(state: seed)
        let registry = ExploreCapabilityRegistry.builtIn()
        let cap = try #require(registry.capability(JioSaavnDiscoveryProvider.id))
        let languages = cap.languageCollections.sorted().shuffled(using: &rng).prefix(8).compactMap { MusicLanguage(rawValue: $0) }
        print("LIVE explore jiosaavn: seed \(seed), languages \(languages.map(\.rawValue))")
        let provider = JioSaavnDiscoveryProvider()
        var fellBack: [String] = []
        for l in languages {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let sections = (try? await provider.featured(region: "in", languages: [l])) ?? []
            let songs = XL.tracks(sections)
            let a = XL.audit(songs)
            print(XL.line("jiosaavn \(l.rawValue)", a) + ", sections \(sections.count)")
            if songs.isEmpty { fellBack.append(l.rawValue); continue }
            #expect(XL.duplicatesWithinLists(sections) == 0 && a.withTitle == a.rows, "\(l.rawValue): incomplete rows or a song twice in one list")
            // what the language evidence says about a list that was made for the language: songs whose provider states another language would show it
            let wrong = songs.filter { ExploreLanguageEvidence.verdict(for: $0).language.map { $0 != l && $0 != .latin } ?? false }.count
            #expect(wrong <= max(1, songs.count / 4), "\(l.rawValue): \(wrong) of \(songs.count) songs state another language")
        }
        print("LIVE explore jiosaavn: languages with no answer: \(fellBack)")
        #expect(fellBack.count <= languages.count / 2, "most of the languages the registry names gave nothing: \(fellBack)")
    }

    @Test(.timeLimit(.minutes(5)))
    func howMuchLanguageEvidenceRealChartRowsCarry() async throws {
        var rng = XL.SplitMix(state: XL.seed)
        let countries = MusicDiscoveryRegion.supported.map(\.code).shuffled(using: &rng).prefix(6).map { $0 }
        var total = XL.Audit(rows: 0, withTitle: 0, withArtist: 0, withArt: 0, duplicates: 0, stated: 0, script: 0, unknown: 0, explicit: 0)
        for cc in countries {
            let a = XL.audit(XL.tracks((try? await ITunesChartsDiscoveryProvider().featured(region: cc)) ?? []))
            total.rows += a.rows; total.stated += a.stated; total.script += a.script; total.unknown += a.unknown
        }
        let share = total.rows == 0 ? 0 : Double(total.stated) / Double(total.rows)
        print("LIVE explore language evidence in Apple's chart rows (\(countries.count) countries): \(total.rows) rows, stated by the source \(total.stated) (\(Int(share * 100))%), title script only \(total.script), none \(total.unknown)")
        // The finding, not a pass mark: Apple's chart rows state no language, so with the owner's evidence rule a language filter over a country chart can only cut by verified songs,
        // and says how many had none. The test records the share and fails only if rows came back with nothing to judge.
        #expect(total.rows > 0)
    }
}

@Suite("Explore: plans on live data, end to end", .serialized, .enabled(if: XL.on))
struct ExploreEndToEndLiveTests {
    private let registry = ExploreCapabilityRegistry.builtIn()
    private func orchestrator() -> ExploreOrchestrator { ExploreOrchestrator(fetcher: ExploreLiveFetcher(), capabilities: registry) }

    @Test(.timeLimit(.minutes(8)))
    func randomCountriesAndEveryChartTypeThroughTheRealOrchestrator() async throws {
        let seed = XL.seed
        var rng = XL.SplitMix(state: seed)
        let countries = MusicDiscoveryRegion.supported.map(\.code).shuffled(using: &rng).prefix(10).map { $0 } + [""]
        print("LIVE explore end-to-end: seed \(seed), places \(countries.map { $0.isEmpty ? "worldwide" : $0 })")
        let o = orchestrator()
        for region in countries {
            for type in ExploreChartType.allCases {
                let plan = ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: region, type: type), registry: registry)
                let started = Date()
                let r = await o.load(plan)
                let took = Date().timeIntervalSince(started)
                let label = "\(region.isEmpty ? "worldwide" : region) \(type.rawValue)"
                if let list = r.primary {
                    let ranks = list.rows.map(\.rank)
                    print("LIVE explore \(label): \(list.providerID) \(list.count) rows (+\(r.additional.count) more lists), \(String(format: "%.1f", took)) s")
                    #expect(ranks == Array(1...list.count), "\(label): ranks are not 1...n in the source's order")
                    #expect(list.count <= (registry.capability(list.providerID)?.maxRows ?? 100), "\(label): more rows than the source gives")
                    #expect(took < 20, "\(label): \(took) s")
                } else {
                    print("LIVE explore \(label): none (\(String(describing: r.noData)))")
                    #expect(r.noData != nil && r.additional.isEmpty, "\(label): empty with no reason")
                }
            }
        }
    }

    @Test(.timeLimit(.minutes(8)))
    func randomLanguagesInRandomCountriesAreNeverFilledWithAnotherLanguage() async throws {
        let seed = XL.seed
        var rng = XL.SplitMix(state: seed)
        let countries = MusicDiscoveryRegion.supported.map(\.code).shuffled(using: &rng).prefix(4).map { $0 } + ["", "in"]
        let languages = MusicLanguage.pickable.map(\.rawValue).shuffled(using: &rng).prefix(5).map { $0 } + ["telugu", "hindi"]
        print("LIVE explore languages: seed \(seed), places \(countries), languages \(languages)")
        let o = orchestrator()
        var empty = 0, filled = 0
        for region in countries {
            for language in languages {
                let plan = ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: region, languages: [language]), registry: registry)
                let r = await o.load(plan)
                let label = "\(region.isEmpty ? "worldwide" : region) + \(language)"
                guard let list = r.primary else { empty += 1; #expect(r.noData != nil, "\(label): empty with no reason"); continue }
                filled += 1
                // What came back is either a list a source made for the language or songs of the chart verified to be in it; never a chart under the language's name
                switch list.scope {
                case .languageCollection(let l): #expect(l == language, "\(label): a list for another language")
                case .verifiedLanguage(let l, let place):
                    #expect(l == language && place == region, "\(label): scope \(l) in \(place)")
                    let wanted = Set([language])
                    for row in list.rows { if case .track(let t) = row.item { #expect(ExploreLanguageEvidence.matches(ExploreLanguageEvidence.verdict(for: t), wanted: wanted), "\(label): a song with no verified language") } }
                case .region: Issue.record("\(label): a plain \(list.scope) list under a language")
                }
                print("LIVE explore \(label): \(list.count) rows from \(list.providerID), scope \(list.scope)")
            }
        }
        print("LIVE explore languages: \(filled) combinations with a list, \(empty) honestly empty")
    }
}
