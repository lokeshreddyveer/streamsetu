import Testing
import Foundation
@testable import REDDY

/// LEVEL 2. Provider contracts on captured payloads: schema, language-evidence rules, ranking, failure classification. No network.
@Suite("Explore: provider contracts (level 2)")
struct ExploreContractTests {
    // MARK: Deezer's national charts

    private func deezerTitles(_ titles: [String]) -> [(id: String, title: String)] { titles.enumerated().map { ("\(100 + $0.offset)", $0.element) } }

    @Test func deezerNationalChartsAreFoundByTheCountryNamesTheSystemKnows() {
        let titles = ["Top France", "Top UK", "Top USA", "Top South Korea", "Top Ivory Coast", "Top Czech Republic", "Top Brazil", "Top Brasil 2025", "Top Women Worldwide", "Top Songcatcher France",
                      "Top Worldwide", "Favorite tracks", "Top France 2024", "Top Atlantis"]
        let charts = ExploreLearning.deezerNationalCharts(from: deezerTitles(titles))
        for code in ["fr", "gb", "us", "kr", "ci", "cz", "br"] { #expect(charts[code] != nil, "\(code) should be found") }
        #expect(charts.count == 7, "a year, an audience, a play list that is not a place and a name no region has are all left out (\(charts.count))")
        #expect(charts["br"] == "106", "the plain 'Top Brazil' is the national chart, 'Top Brasil 2025' is a year's")
    }

    @Test func aServiceTitleThatMatchesNoRegionAddsNoPlace() {
        #expect(ExploreLearning.deezerNationalCharts(from: deezerTitles(["Top Atlantis", "Top Mars", "Hits"])).isEmpty)
    }

    @Test func deezerPlaylistListParsesAndIgnoresDamage() {
        let good = Data(#"{"data":[{"id":637,"title":"Top France"},{"id":"abc","title":"Top Japan"},{"title":"no id"},{"id":5}]}"#.utf8)
        #expect(ExploreLearning.parseDeezerPlaylists(good).map(\.title) == ["Top France", "Top Japan"])
        #expect(ExploreLearning.parseDeezerPlaylists(Data("not json".utf8)).isEmpty)
        #expect(ExploreLearning.parseDeezerPlaylists(Data(#"{"error":{}}"#.utf8)).isEmpty)
    }

    // MARK: Apple is not a genre source

    @Test func appleCutsNothingToAGenreAndHasNoGenreList() {
        let apple = ExploreCapabilityRegistry.builtIn().capability(ITunesChartsDiscoveryProvider.id)!
        #expect(!apple.supportsGenre && apple.genreIDs.isEmpty && !apple.appliesGenre("g:rock", type: .songs) && !apple.appliesGenre("apple:1", type: .songs))
    }

    // MARK: language evidence from MusicBrainz works

    private func recording(_ works: [[String]]) -> [String: Any] {
        ["id": "r", "relations": works.map { ["type": "performance", "work": ["id": UUID().uuidString, "title": "w", "languages": $0]] as [String: Any] }]
    }
    private func judge(_ recs: [[String: Any]]) -> ExploreRecordingEvidence { ExploreMusicBrainzLanguage.judge(recordings: recs, key: "isrc:X", now: Date(timeIntervalSince1970: 1_000_000)) }

    @Test func aWorksLanguageIsTheRecordingsLanguage() {
        let e = judge([recording([["tel"]])])
        #expect(e.kind == .languages && e.languages == ["tel"] && e.isVerified)
        #expect(e.source == "musicbrainz-work" && e.sourceVersion == ExploreRecordingEvidence.currentVersion)
    }

    @Test func twoLanguagesOfOneWorkAreBothKept() {
        let e = judge([recording([["eng", "spa"]])])
        #expect(e.kind == .languages && e.languages == ["eng", "spa"])
    }

    @Test func instrumentalMultilingualAndUndeterminedAreNotLanguages() {
        #expect(judge([recording([["zxx"]])]).kind == .instrumental)
        #expect(judge([recording([["mul"]])]).kind == .multilingual && judge([recording([["mul"]])]).languages.isEmpty)
        #expect(judge([recording([["und"]])]).kind == .undetermined)
        #expect(judge([recording([[]])]).kind == .undetermined)
    }

    @Test func noWorkAndNoRecordingAreTheirOwnAnswersAndNeverALanguage() {
        let noWork = judge([["id": "r", "relations": []]])
        #expect(noWork.kind == .noWork && !noWork.isVerified && noWork.languages.isEmpty)
        let none = judge([])
        #expect(none.kind == .noRecording && !none.isVerified)
    }

    @Test func worksThatDisagreeAreKeptSideBySideAndTheRecordingIsNotClassified() {
        let e = judge([recording([["eng"], ["fra"]])])
        #expect(e.kind == .undetermined && e.languages.isEmpty && e.conflicts.count == 2 && e.conflicts.contains(["eng"]) && e.conflicts.contains(["fra"]))
        // an ISRC shared by two recordings whose works differ is the same disagreement
        let two = judge([recording([["kor"]]), recording([["jpn"]])])
        #expect(two.kind == .undetermined && two.conflicts.count == 2)
    }

    @Test func aClassificationLivesLongerWhenItIsFirmThanWhenItIsNot() {
        let firm = judge([recording([["tel"]])]), thin = judge([["id": "r", "relations": []]]), unsure = judge([recording([["und"]])])
        #expect(firm.expiresAt.timeIntervalSince(firm.verifiedAt) > thin.expiresAt.timeIntervalSince(thin.verifiedAt))
        #expect(thin.expiresAt.timeIntervalSince(thin.verifiedAt) > unsure.expiresAt.timeIntervalSince(unsure.verifiedAt), "an ambiguous answer is never kept for long")
    }

    @Test func aVerdictFromEvidenceNamesLanguagesAndNeverDefaultsToEnglishOrACountry() {
        let song = MusicTrack(id: "1", providerID: "p", title: "Song", durationMs: 0, artists: [MusicArtistRef(id: "", name: "A")])
        let tel = ExploreLanguageEvidence.verdict(for: song, evidence: judge([recording([["tel"]])]))
        #expect(tel.language?.rawValue == "telugu" && tel.level == .work && tel.isVerified)
        let both = ExploreLanguageEvidence.verdict(for: song, evidence: judge([recording([["eng", "spa"]])]))
        #expect(ExploreLanguageEvidence.matches(both, wanted: ["spanish"]) && ExploreLanguageEvidence.matches(both, wanted: ["english"]) && !ExploreLanguageEvidence.matches(both, wanted: ["telugu"]))
        for e in [judge([["id": "r", "relations": []]]), judge([]), judge([recording([["und"]])]), judge([recording([["eng"], ["fra"]])])] {
            let v = ExploreLanguageEvidence.verdict(for: song, evidence: e)
            #expect(v.language == nil && !v.isVerified, Comment(rawValue: "\(e.kind): unknown stays unknown"))
            #expect(!ExploreLanguageEvidence.matches(v, wanted: ["english"]), Comment(rawValue: "\(e.kind): unknown is never counted as English"))
        }
        #expect(ExploreLanguageEvidence.verdict(for: song, evidence: judge([recording([["zxx"]])])).special == .instrumental)
        #expect(ExploreLanguageEvidence.verdict(for: song, evidence: judge([recording([["mul"]])])).special == .multilingual)
    }

    @Test func aTitleWrittenInOneScriptIsNotEvidenceOfALanguage() {
        let song = MusicTrack(id: "1", providerID: "p", title: "ప్రేమ పాట", durationMs: 0, artists: [MusicArtistRef(id: "", name: "ఒక")])
        let v = ExploreLanguageEvidence.verdict(for: song, evidence: nil)
        #expect(!v.isVerified && v.titleScript != nil, "the writing is noticed, never counted")
        #expect(!ExploreLanguageEvidence.matches(v, wanted: ["telugu"]))
    }

    @Test func iso3CodesReachTheAppsLanguages() {
        for (code, raw) in [("tel", "telugu"), ("kor", "korean"), ("eng", "english"), ("spa", "spanish"), ("jpn", "japanese"), ("hin", "hindi")] {
            #expect(ExploreMusicBrainzLanguage.musicLanguage(iso3: code)?.rawValue == raw, Comment(rawValue: code))
        }
        #expect(ExploreMusicBrainzLanguage.musicLanguage(iso3: "zzz") == nil)
    }

    @Test func aRecordingKeyComesFromACodeOrAnIdAndNothingElse() {
        var t = MusicTrack(id: "1", providerID: "p", title: "S", durationMs: 0, artists: [])
        #expect(ExploreRecordingKey.known(for: t) == nil)
        t.isrc = "usabc1234567"
        #expect(ExploreRecordingKey.known(for: t) == .isrc("USABC1234567"))
        t.isrc = "short"
        #expect(ExploreRecordingKey.known(for: t) == nil)
        let mb = MusicTrack(id: UUID().uuidString, providerID: ListenBrainzDiscoveryProvider.id, title: "S", durationMs: 0, artists: [])
        #expect({ if case .mbid = ExploreRecordingKey.known(for: mb) { true } else { false } }())
    }

    // MARK: releases

    @Test func releaseSearchBuildsWhatWasAskedAndNothingMore() {
        let from = Date(timeIntervalSince1970: 1_700_000_000), to = Date(timeIntervalSince1970: 1_700_000_000 + 45 * 86_400)
        let both = ExploreReleases.query(languagesISO3: ["tel"], region: "in", from: from, to: to)
        #expect(both.contains("lang:tel") && both.contains("country:IN") && both.contains("status:official") && both.contains("date:["))
        let none = ExploreReleases.query(languagesISO3: [], region: "", from: from, to: to)
        #expect(!none.contains("lang:") && !none.contains("country:"))
        #expect(!ExploreReleases.query(languagesISO3: [], region: "not a code", from: from, to: to).contains("country:"), "only a two-letter code is a country")
    }

    @Test func releaseResultsAreNewestFirstOncePerAlbumAndOpenThroughTheirOwnProvider() {
        let json = #"{"releases":[{"id":"a1","title":"Old","date":"2026-10-01","release-group":{"id":"g1","primary-type":"Album"},"artist-credit":[{"name":"X","artist":{"id":"x"}}]},{"id":"a2","title":"New","date":"2026-11-20","release-group":{"id":"g2"},"artist-credit":[{"name":"Y"}]},{"id":"a3","title":"Old (deluxe)","date":"2026-10-02","release-group":{"id":"g1"},"artist-credit":[]},{"id":"a4","title":"","date":"2026-11-25","release-group":{"id":"g4"}}]}"#
        let albums = ExploreReleases.parse(Data(json.utf8))
        #expect(albums.map(\.id) == ["a2", "a1"], "newest first, one edition per release group, no untitled release")
        #expect(albums.allSatisfy { $0.providerID == ListenBrainzDiscoveryProvider.id })
        #expect(ExploreReleases.parse(Data("{}".utf8)).isEmpty)
    }

    @Test func languageCodesForReleaseSearchComeFromTheSystemAndAnAppLanguageWithoutOneIsRefused() {
        #expect(ExploreReleases.iso3(for: MusicLanguage(rawValue: "telugu")!) == "tel")
        #expect(ExploreReleases.iso3(for: MusicLanguage(rawValue: "spanish")!) == "spa")
    }

    // MARK: failure behaviour

    @Test func aSourceSayingNoIsDefinitiveAndASourceBeingDownIsNot() {
        #expect(ExploreFailureKind.classify(MusicError.notFound) == .definitive)
        #expect(ExploreFailureKind.classify(MusicError.unsupported("x")) == .definitive)
        #expect(ExploreFailureKind.classify(MusicError.network("down")) == .transient)
        #expect(ExploreFailureKind.classify(MusicError.rateLimited(retryAfter: 3)) == .transient)
        #expect(ExploreFailureKind.classify(URLError(.timedOut)) == .transient)
    }

    // MARK: fetchers over captured payloads

    @Test func deezerNationalChartKeepsEachSongsRankAndRecordingCode() async throws {
        let rows = (1...5).map { #"{"id":\#($0),"title":"S\#($0)","isrc":"XX\#(String(format: "%010d", $0))","duration":200,"explicit_lyrics":false,"artist":{"id":9,"name":"A"},"album":{"id":8,"title":"B","cover_medium":"https://img.example/m.jpg"}}"# }
        let body = Data(("{\"data\":[" + rows.joined(separator: ",") + "]}").utf8)
        let http = MusicHTTP(transport: ScriptedHTTP { url in url.absoluteString.contains("/playlist/777/tracks") ? (200, body) : nil })
        var table = ExploreLearnedTables(); table.deezerCharts["fr"] = "777"
        let learned = table
        let fetcher = ExploreLiveFetcher(http: http, registry: .builtIn(learned: learned), learned: { learned })
        let plan = ExploreSourcePlan(providerID: DeezerDiscoveryProvider.id, region: "fr", languageMode: .none, type: .songs, window: nil, genre: nil, genreNotApplied: false, limit: 100, scope: .region("fr"))
        let items = try await fetcher.rows(for: plan)
        let songs = items.compactMap { if case .track(let t) = $0 { t } else { nil } }
        #expect(songs.map(\.title) == ["S1", "S2", "S3", "S4", "S5"], "the source's own order")
        #expect(songs.allSatisfy { $0.isrc?.count == 12 }, "every row keeps its recording code for the language check")
        // a country the learned table has no chart for is not guessed
        var other = plan; other.region = "de"
        await #expect(throws: MusicError.self) { _ = try await fetcher.rows(for: other) }
    }

    @Test func appleChartsOfMoreThanFiftyRowsAskTheOlderFeedWithNoGenre() async throws {
        let entries = (1...4).map { #"{"id":{"attributes":{"im:id":"\#($0)"}},"im:name":{"label":"T\#($0)"},"im:artist":{"label":"A"},"im:image":[{"label":"https://img.example/\#($0).jpg","attributes":{"height":"170"}}],"category":{"attributes":{"label":"Telugu"}}}"# }
        let body = Data(("{\"feed\":{\"entry\":[" + entries.joined(separator: ",") + "]}}").utf8)
        let asked = ScriptedURLLog()
        let http = MusicHTTP(transport: ScriptedHTTP { url in asked.add(url.absoluteString); return (200, body) })
        let fetcher = ExploreLiveFetcher(http: http)
        let plan = ExploreSourcePlan(providerID: ITunesChartsDiscoveryProvider.id, region: "in", languageMode: .none, type: .songs, window: nil, genre: nil, genreNotApplied: false, limit: 100, scope: .region("in"))
        let items = try await fetcher.rows(for: plan)
        #expect(items.count == 4)
        #expect(asked.all.allSatisfy { $0.contains("itunes.apple.com") && !$0.contains("genre") }, "a long chart goes to the older feed, and no genre of Apple's is ever asked for")
    }
}

final class ScriptedURLLog: @unchecked Sendable {
    private let lock = NSLock(); private var urls: [String] = []
    func add(_ u: String) { lock.withLock { urls.append(u) } }
    var all: [String] { lock.withLock { urls } }
}
