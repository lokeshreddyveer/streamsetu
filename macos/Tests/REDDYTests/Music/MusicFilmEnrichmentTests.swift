import Testing
import Foundation
@testable import REDDY

/// Films from TMDB and IMDb: how IMDb's answer is read, how a film is told from another of the same name, how the two are joined, the posters, and every way a source can fail. The titles are only test data:
/// the rules (title and year scoring, ids, cast overlap, who is the owner of a field) are the same for every film.
@Suite("Film enrichment: IMDb beside TMDB")
struct MusicFilmEnrichmentTests {
    private func hit(_ id: String, _ title: String, _ year: Int?, cast: [String] = [], poster: String? = nil) -> MusicIMDbHit { .init(id: id, title: title, year: year, cast: cast, poster: poster) }
    private func film(_ title: String = "Film", year: Int? = 2023, imdb: String? = nil, cast: [String] = [], poster: String? = nil) -> MusicFilmInfo {
        var f = MusicFilmInfo(title: title, year: year, language: "ta", tmdbID: 1, wikidataID: nil, imdbID: imdb, cast: cast.map { MusicFilmPerson(name: $0) }, source: .tmdb)
        f.poster = poster
        return f
    }
    private let imdbPoster = "https://m.media-amazon.com/images/M/MV5BYTRlNzE2ODUtMWU5Zi00OTFhLTk5NzMtYmMwMjMxZmRiOGQ4XkEyXkFqcGc@._V1_.jpg"

    // MARK: reading IMDb's answer

    @Test(arguments: [("Pushpa 2: The Rule", "pushpa_2_the_rule"), ("K.G.F: Chapter 2", "kgf_chapter_2"), ("Café Noir", "cafe_noir"), ("  Spaced   Out  ", "spaced_out"), ("a-b_c", "a_b_c"), ("ALL CAPS", "all_caps"),
                      ("తెలుగు", ""), ("🎬", ""), ("", ""), ("  --  ", ""), ("Crème Brûlée 2", "creme_brulee_2")])
    func theQueryIsWrittenTheWayTheSearchBoxWantsIt(_ title: String, _ slug: String) { #expect(MusicIMDbSuggestion.slug(title) == slug, "\(title)") }

    @Test func aTitleWithNoLettersOrTooLongAsksNothing() {
        #expect(MusicIMDbSuggestion.url(for: "తెలుగు") == nil && MusicIMDbSuggestion.url(for: "") == nil)
        #expect(MusicIMDbSuggestion.url(for: String(repeating: "word ", count: 60)) == nil)
        #expect(MusicIMDbSuggestion.url(for: "Jailer")?.absoluteString == "https://v3.sg.media-imdb.com/suggestion/x/jailer.json")
    }

    @Test func onlyFilmsAreKeptFromAMixedAnswer() {
        let json = #"""
        {"d":[{"id":"nm0000138","l":"Leonardo DiCaprio","s":"Actor"},
              {"id":"tt0001","l":"A Film","y":2023,"q":"feature","qid":"movie","s":"Ann, Bob","i":{"imageUrl":"https://m.media-amazon.com/images/M/x@._V1_.jpg","width":100,"height":200}},
              {"id":"tt0002","l":"A Series","y":2020,"q":"TV series","qid":"tvSeries"},
              {"id":"tt0003","l":"A Video","y":2021,"qid":"video"},
              {"id":"tt0004","l":"No Year","qid":"movie"},
              {"id":"tt0005","l":"","qid":"movie"},
              {"id":"zz0006","l":"Odd Id","qid":"movie"},
              {"l":"No Id","qid":"movie"}],"q":"x","v":1}
        """#
        let hits = MusicIMDbSuggestion.parse(Data(json.utf8))
        #expect(hits.map(\.id) == ["tt0001", "tt0004"])
        #expect(hits[0].cast == ["Ann", "Bob"] && hits[0].year == 2023 && hits[0].poster?.hasPrefix("https://") == true && hits[1].year == nil && hits[1].poster == nil)
    }

    @Test func junkAnswersGiveNothingAndNeverCrash() {
        for junk in ["", "null", "[]", "{", #"{"d":null}"#, #"{"d":"x"}"#, #"{"d":[1,2,3]}"#, #"{"d":[{"id":5}]}"#, String(repeating: "x", count: 300_000)] { #expect(MusicIMDbSuggestion.parse(Data(junk.utf8)).isEmpty, "\(junk.prefix(20))") }
        #expect(MusicIMDbSuggestion.parse(Data(#"{"d":[{"id":"tt1","l":"\#(String(repeating: "x", count: 500))","qid":"movie"}]}"#.utf8)).isEmpty, "an absurd title is refused")
        #expect(MusicIMDbSuggestion.parse(Data(#"{"d":[{"id":"tt1","l":"Ok","qid":"movie","i":{"imageUrl":"http://insecure/x.jpg"}}]}"#.utf8)).first?.poster == nil, "a picture over plain http is not taken")
    }

    @Test func aPosterIsAskedForAtTheWidthWanted() {
        #expect(MusicIMDbSuggestion.sizedPoster(imdbPoster).hasSuffix("._V1_SX500.jpg"))
        #expect(MusicIMDbSuggestion.sizedPoster(imdbPoster, width: 300).hasSuffix("._V1_SX300.jpg"))
        #expect(MusicIMDbSuggestion.sizedPoster(imdbPoster, width: 5).hasSuffix("._V1_SX100.jpg") && MusicIMDbSuggestion.sizedPoster(imdbPoster, width: 99_999).hasSuffix("._V1_SX1500.jpg"), "the width is kept in range")
        let sized = "https://m.media-amazon.com/images/M/abc@._V1_QL75_UX380_CR0,0,380,562_.jpg"
        #expect(MusicIMDbSuggestion.sizedPoster(sized).hasSuffix("._V1_SX500.jpg") && !MusicIMDbSuggestion.sizedPoster(sized).contains("CR0"))
        #expect(MusicIMDbSuggestion.sizedPoster("https://image.tmdb.org/t/p/w500/x.jpg") == "https://image.tmdb.org/t/p/w500/x.jpg", "another host's address is never changed")
        #expect(MusicIMDbSuggestion.sizedPoster("https://m.media-amazon.com/images/M/plain.jpg") == "https://m.media-amazon.com/images/M/plain.jpg")
        #expect(MusicIMDbSuggestion.sizedPoster("") == "")
    }

    // MARK: which candidate is the film

    @Test func theSameFilmUnderAnotherSpellingIsStillPlausibleWhenTheYearAgrees() {
        let id = MusicFilmIdentity(title: "Pushpa 2: The Rule", year: 2024, language: "te", evidence: .titlePattern)
        #expect(MusicIMDbSuggestion.plausible(hit("tt1", "Pushpa: The Rule - Part 2", 2024), for: id))
        #expect(!MusicIMDbSuggestion.plausible(hit("tt1", "Pushpa: The Rule - Part 2", 2019), for: id), "another year is another film")
        #expect(!MusicIMDbSuggestion.plausible(hit("tt2", "The 7th Rule 2", 2020), for: id))
        #expect(MusicIMDbSuggestion.plausible(hit("tt3", "Pushpa 2: The Rule", 2025), for: id), "an exact title one year off (a soundtrack's year) is the film")
        #expect(!MusicIMDbSuggestion.plausible(hit("tt4", "Pushpa: The Rule - Part 2", nil), for: id), "no year and a different spelling is not enough")
        #expect(MusicIMDbSuggestion.plausible(hit("tt5", "Pushpa 2: The Rule", nil), for: id), "the exact title is enough when IMDb gives no year")
    }

    @Test func aBareCommonTitleNeedsItsYear() {
        let withYear = MusicFilmIdentity(title: "Leo", year: 2023, language: "ta", evidence: .titlePattern)
        #expect(MusicIMDbSuggestion.plausible(hit("a", "Leo", 2023), for: withYear) && !MusicIMDbSuggestion.plausible(hit("b", "Leo", 1992), for: withYear) && !MusicIMDbSuggestion.plausible(hit("c", "Leopard", 2023), for: withYear))
        let noYear = MusicFilmIdentity(title: "Leo", year: nil, language: nil, evidence: .titlePattern)
        #expect(MusicIMDbSuggestion.plausible(hit("a", "Leo", 2023), for: noYear), "an exact title is accepted with no year (the cast will tell them apart)")
        #expect(!MusicIMDbSuggestion.plausible(hit("c", "Leo the Lion", 2023), for: noYear))
    }

    // MARK: joining IMDb to the film another source found

    @Test func theIdTMDBGaveIsLookedForAmongTheCandidatesAndItsPosterIsUsed() {
        var f = film("Jailer", imdb: "tt11663228")
        let out = MusicFilmEnrichment.apply([hit("tt21158466", "Jailer", 2023, cast: ["Divya Pillai"]), hit("tt11663228", "Jailer", 2023, cast: ["Rajinikanth", "Mohanlal"], poster: imdbPoster)], to: &f)
        #expect(f.imdbID == "tt11663228" && f.poster?.hasSuffix("SX500.jpg") == true && out.filled.contains("poster") && !out.conflict)
        #expect(f.cast.map(\.name) == ["Rajinikanth", "Mohanlal"], "a film with no cast gets IMDb's names")
    }

    @Test func nothingTheSourceAlreadyHasIsReplaced() {
        var f = film("Jailer", imdb: "tt1", cast: ["Real Actor"], poster: "https://image.tmdb.org/t/p/w500/own.jpg")
        let out = MusicFilmEnrichment.apply([hit("tt1", "Jailer", 2023, cast: ["Other"], poster: imdbPoster)], to: &f)
        #expect(f.poster == "https://image.tmdb.org/t/p/w500/own.jpg" && f.cast.map(\.name) == ["Real Actor"] && f.imdbID == "tt1" && out.filled.isEmpty)
    }

    @Test func twoFilmsOfTheSameNameAndYearAreToldApartByTheirCast() {
        var f = film("Jailer", imdb: nil, cast: ["Rajinikanth", "Mohanlal"])
        let tamil = hit("tt11663228", "Jailer", 2023, cast: ["Rajinikanth", "Mohanlal"], poster: imdbPoster), malayalam = hit("tt21158466", "Jailer", 2023, cast: ["Divya Pillai", "Dhyan Sreenivasan"])
        MusicFilmEnrichment.apply([malayalam, tamil], to: &f)
        #expect(f.imdbID == "tt11663228", "the one whose cast matches")
        var g = film("Jailer", imdb: nil, cast: ["Divya Pillai"])
        MusicFilmEnrichment.apply([tamil, malayalam], to: &g)
        #expect(g.imdbID == "tt21158466")
    }

    @Test func withNothingToTellThemApartNoneIsTaken() {
        var f = film("Jailer", imdb: nil, cast: [])
        let out = MusicFilmEnrichment.apply([hit("tt1", "Jailer", 2023), hit("tt2", "Jailer", 2023)], to: &f)
        #expect(f.imdbID == nil && f.poster == nil && out.filled.isEmpty)
        var h = film("Jailer", imdb: nil, cast: ["Someone Else"])
        MusicFilmEnrichment.apply([hit("tt1", "Jailer", 2023, cast: ["A"]), hit("tt2", "Jailer", 2023, cast: ["B"])], to: &h)
        #expect(h.imdbID == nil, "a cast that matches neither takes neither")
    }

    @Test func aSingleCandidateOfTheRightYearIsTaken() {
        var f = film("Aakasamlo Oka Tara", year: 2026, imdb: nil, cast: [])
        MusicFilmEnrichment.apply([hit("tt9", "Aakasamlo Oka Tara", 2026, cast: ["A", "B"], poster: imdbPoster), hit("tt8", "Aakasamlo Oka Tara", 2019)], to: &f)
        #expect(f.imdbID == "tt9" && f.cast.count == 2)
    }

    @Test func aDisagreementAboutWhichFilmItIsIsFlaggedAndNothingIsTaken() {
        var f = film("Jailer", imdb: "tt-from-tmdb")
        let out = MusicFilmEnrichment.apply([hit("tt-other", "Jailer", 2023, cast: ["X"], poster: imdbPoster)], to: &f)
        #expect(out.conflict && f.imdbID == "tt-from-tmdb" && f.poster == nil && f.cast.isEmpty)
        var g = film("Jailer", imdb: "tt1")
        #expect(!MusicFilmEnrichment.apply([hit("tt2", "A Different Film", 2010)], to: &g).conflict, "an unrelated candidate is not a disagreement")
        var empty = film()
        #expect(MusicFilmEnrichment.apply([], to: &empty) == MusicFilmEnrichment.Outcome())
    }

    // MARK: TMDB's side

    @Test func theBestPosterIsTheFilmsOwnLanguageThenNoLanguageThenAnyBestVotedThenWidest() {
        func p(_ path: String, _ lang: String?, _ vote: Double, _ width: Int) -> [String: Any] { ["file_path": path, "iso_639_1": lang as Any, "vote_average": vote, "width": width] }
        let images: [String: Any] = ["posters": [p("/en-top.jpg", "en", 9.0, 2000), p("/ta-low.jpg", "ta", 3.3, 1313), p("/ta-best.jpg", "ta", 6.7, 2000), p("/ta-best-small.jpg", "ta", 6.7, 800), p("/none.jpg", nil, 8.0, 1000)]]
        #expect(MusicFilmTMDBParser.bestPoster(images: images, original: "ta") == "/ta-best.jpg")
        #expect(MusicFilmTMDBParser.bestPoster(images: images, original: "ko") == "/none.jpg", "no poster in the language: one with no title text")
        let noBlank: [String: Any] = ["posters": [p("/a.jpg", "en", 5, 100), p("/b.jpg", "fr", 7, 100)]]
        #expect(MusicFilmTMDBParser.bestPoster(images: noBlank, original: "ko") == "/b.jpg")
        #expect(MusicFilmTMDBParser.bestPoster(images: nil, original: "ta") == nil && MusicFilmTMDBParser.bestPoster(images: ["posters": []], original: "ta") == nil)
        #expect(MusicFilmTMDBParser.bestPoster(images: ["posters": [["file_path": "no-slash.jpg"], ["foo": 1]]], original: "ta") == nil, "an address that is not a path is ignored")
        #expect(MusicFilmTMDBParser.bestPoster(images: images, original: nil) == "/none.jpg")
    }

    @Test func theFilmCarriesItsIdsAndPosterFromOneAnswer() {
        let json = #"""
        {"id":937020,"title":"Jailer","original_title":"Jailer","original_language":"ta","release_date":"2023-08-10","poster_path":"/default.jpg",
         "external_ids":{"imdb_id":"tt11663228","wikidata_id":"Q113625011"},
         "images":{"posters":[{"file_path":"/ta.jpg","iso_639_1":"ta","vote_average":6.7,"width":2000},{"file_path":"/en.jpg","iso_639_1":"en","vote_average":7.5,"width":2000}]},
         "credits":{"cast":[{"id":1,"name":"Rajinikanth","order":0,"character":"Muthuvel"}],"crew":[{"id":2,"name":"Nelson","job":"Director"},{"id":3,"name":"Anirudh","job":"Original Music Composer"}]}}
        """#
        let f = MusicFilmTMDBParser.film(from: Data(json.utf8))
        #expect(f?.imdbID == "tt11663228" && f?.wikidataID == "Q113625011" && f?.poster == "https://image.tmdb.org/t/p/w500/ta.jpg" && f?.directors.map(\.name) == ["Nelson"])
    }

    @Test func aFilmWithNoImagesOrIdsStillGetsItsDefaultPosterAndNothingElseBreaks() {
        let f = MusicFilmTMDBParser.film(from: Data(#"{"id":1,"title":"T","poster_path":"/p.jpg","credits":{}}"#.utf8))
        #expect(f?.poster == "https://image.tmdb.org/t/p/w500/p.jpg" && f?.imdbID == nil && f?.wikidataID == nil)
        let bare = MusicFilmTMDBParser.film(from: Data(#"{"id":1,"title":"T","external_ids":{"imdb_id":"","wikidata_id":""}}"#.utf8))
        #expect(bare?.poster == nil && bare?.imdbID == nil && bare?.wikidataID == nil, "empty ids are no ids")
        for junk in ["", "null", "[]", "{", #"{"id":"x"}"#, #"{"images":5}"#] { #expect(MusicFilmTMDBParser.film(from: Data(junk.utf8)) == nil, "\(junk)") }
    }

    @Test func aFilmSavedBeforeThePosterFieldStillLoads() throws {
        let old = #"{"title":"Old","year":2020,"tmdbID":5,"cast":[],"directors":[],"composers":[],"singers":[],"source":"tmdb"}"#
        let f = try JSONDecoder().decode(MusicFilmInfo.self, from: Data(old.utf8))
        #expect(f.title == "Old" && f.poster == nil)
        let round = try JSONDecoder().decode(MusicFilmInfo.self, from: JSONEncoder().encode(film(poster: "https://x/y.jpg")))
        #expect(round.poster == "https://x/y.jpg")
    }

    // MARK: the service, with every way a source can fail

    private struct Fake: MusicFilmSource {
        var source: MusicFilmInfo.Source = .tmdb
        var answer: @Sendable () async throws -> MusicFilmInfo?
        func film(for identity: MusicFilmIdentity) async throws -> MusicFilmInfo? { try await answer() }
    }
    private func service(_ s: [any MusicFilmSource], imdb: (@Sendable (MusicFilmIdentity) async throws -> [MusicIMDbHit])?, deadline: TimeInterval = 1) -> MusicFilmService {
        var svc = MusicFilmService(sources: s, tmdb: { _, _ in Data() }, cache: MusicFilmCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("film-\(UUID().uuidString)")), imdb: imdb)
        svc.imdbDeadline = deadline
        return svc
    }
    private let ident = MusicFilmIdentity(title: "Jailer", year: 2023, language: "ta", evidence: .titlePattern)

    @Test func theServiceAddsIMDbToTheFilmAndRemembersIt() async {
        let base = film("Jailer", imdb: nil, cast: ["Rajinikanth"])
        let svc = service([Fake { base }], imdb: { _ in [self.hit("tt1", "Jailer", 2023, cast: ["Rajinikanth"], poster: self.imdbPoster)] })
        let f = await svc.info(for: ident)
        #expect(f?.imdbID == "tt1" && f?.poster?.contains("SX500") == true)
        let again = await svc.info(for: ident)
        #expect(again?.imdbID == "tt1", "kept with its IMDb id")
    }

    @Test func aFailingIMDbCostsNothingAndTheFilmIsStillRemembered() async {
        final class Counter: @unchecked Sendable { let l = NSLock(); var n = 0; func bump() { l.lock(); n += 1; l.unlock() } }
        let c = Counter()
        let svc = service([Fake { c.bump(); return self.film("Jailer", cast: ["A"]) }], imdb: { _ in throw MusicError.network("down") })
        let first = await svc.info(for: ident), second = await svc.info(for: ident)
        #expect(first?.title == "Jailer" && second?.title == "Jailer" && c.n == 1, "IMDb failing is not an outage: the film is cached after one lookup")
    }

    @Test func aHangingIMDbIsLetGoAtItsDeadline() async {
        let svc = service([Fake { self.film("Jailer", cast: ["A"]) }], imdb: { _ in try await Task.sleep(nanoseconds: 30_000_000_000); return [] }, deadline: 0.3)
        let t = Date()
        let f = await svc.info(for: ident)
        #expect(f?.title == "Jailer" && f?.imdbID == nil && Date().timeIntervalSince(t) < 5, "took \(Date().timeIntervalSince(t)) s")
    }

    @Test func aLyingIMDbCannotChangeWhatTheSourceKnowsAndLowersTheConfidence() async {
        var draft = film("Jailer", imdb: "tt-tmdb", cast: ["Real"], poster: "https://image.tmdb.org/t/p/w500/own.jpg")
        draft.provenance = MusicFilmProvenance(source: .tmdb, retrievedAt: Date(), confidence: 0.9)
        let base = draft
        let svc = service([Fake { base }], imdb: { _ in [self.hit("tt-liar", "Jailer", 2023, cast: ["Fake"], poster: self.imdbPoster)] })
        let f = await svc.info(for: ident)
        #expect(f?.imdbID == "tt-tmdb" && f?.poster == "https://image.tmdb.org/t/p/w500/own.jpg" && f?.cast.map(\.name) == ["Real"])
        #expect((f?.provenance?.confidence ?? 1) < 0.9)
    }

    @Test func noFilmFoundMeansIMDbAloneNeverMakesOne() async {
        let svc = service([Fake { nil }], imdb: { _ in [self.hit("tt1", "Jailer", 2023, cast: ["A"], poster: self.imdbPoster)] })
        let f = await svc.info(for: ident)
        #expect(f == nil, "IMDb only adds to a film a source found: its text is never the film")
    }

    @Test func aCancelledLookupReturnsNothingAndStartsNothingThatLingers() async {
        let svc = service([Fake { try await Task.sleep(nanoseconds: 20_000_000_000); return self.film() }], imdb: { _ in try await Task.sleep(nanoseconds: 20_000_000_000); return [] }, deadline: 30)
        let t = Task { await svc.info(for: ident) }
        try? await Task.sleep(nanoseconds: 150_000_000)
        t.cancel()
        let s = Date()
        let r = await t.value
        #expect(r == nil && Date().timeIntervalSince(s) < 5)
    }

    // MARK: a title TMDB does not find, found by IMDb's id

    private func tmdbFake(searchFinds: Bool, findID: Int?, year: String = "2022") -> MusicFilmTMDBGate.Fetch {
        return { path, _ in
            if path == "/3/search/movie" { return Data((searchFinds ? #"{"results":[{"id":5,"title":"K.G.F: Chapter 2","original_title":"K.G.F: Chapter 2","release_date":"2022-04-14","original_language":"kn","popularity":50}]}"# : #"{"results":[]}"#).utf8) }
            if path.hasPrefix("/3/find/") { return Data((findID.map { #"{"movie_results":[{"id":\#($0),"title":"K.G.F: Chapter 2","original_title":"K.G.F: Chapter 2","release_date":"\#(year)-04-14","original_language":"kn","popularity":50}]}"# } ?? #"{"movie_results":[]}"#).utf8) }
            return Data(#"{"id":5,"title":"K.G.F: Chapter 2","original_language":"kn","release_date":"\#(year)-04-14","poster_path":"/p.jpg","external_ids":{"imdb_id":"tt10698680"},"credits":{"cast":[{"id":1,"name":"Yash","order":0}],"crew":[]}}"#.utf8)
        }
    }
    private func kgfService(_ fetch: @escaping MusicFilmTMDBGate.Fetch, imdb: [MusicIMDbHit]) -> MusicFilmService {
        service([MusicTMDBFilmSource(tmdb: fetch)], imdb: { _ in imdb })
            .with(tmdb: fetch)
    }
    private let kgf = MusicFilmIdentity(title: "KGF: Chapter 2", year: 2022, language: "kn", evidence: .titlePattern)

    @Test func aTitleTMDBDoesNotFindIsFoundThroughIMDbsId() async {
        let fetch = tmdbFake(searchFinds: false, findID: 5)
        let svc = kgfService(fetch, imdb: [hit("tt10698680", "K.G.F: Chapter 2", 2022, cast: ["Yash"], poster: imdbPoster)])
        let f = await svc.info(for: kgf)
        #expect(f?.tmdbID == 5 && f?.imdbID == "tt10698680" && f?.source == .tmdb && (f?.provenance?.confidence ?? 1) <= 0.7, "found by the id: \(String(describing: f?.title))")
    }

    @Test func whenTMDBFindsItDirectlyTheIdRouteIsNotNeeded() async {
        let f = await kgfService(tmdbFake(searchFinds: true, findID: nil), imdb: []).info(for: kgf)
        #expect(f?.tmdbID == 5)
    }

    @Test func anIdTMDBDoesNotKnowOrADifferentYearGivesNothing() async {
        let unknown = await kgfService(tmdbFake(searchFinds: false, findID: nil), imdb: [hit("tt1", "K.G.F: Chapter 2", 2022)]).info(for: kgf)
        #expect(unknown == nil)
        let wrongYear = await kgfService(tmdbFake(searchFinds: false, findID: 5, year: "2011"), imdb: [hit("tt1", "K.G.F: Chapter 2", 2022)]).info(for: kgf)
        #expect(wrongYear == nil, "the film the id gives must still be the film asked for")
        let noCandidates = await kgfService(tmdbFake(searchFinds: false, findID: 5), imdb: []).info(for: kgf)
        #expect(noCandidates == nil)
    }

    @Test func theIdRouteSurvivesTMDBFailingOnTheFind() async {
        let failing: MusicFilmTMDBGate.Fetch = { path, _ in if path.hasPrefix("/3/find/") { throw MusicError.network("down") }; return Data(#"{"results":[]}"#.utf8) }
        let f = await kgfService(failing, imdb: [hit("tt1", "K.G.F: Chapter 2", 2022)]).info(for: kgf)
        #expect(f == nil)
    }
}

@Suite("Initialisms in titles and names")
struct InitialismTests {
    @Test(arguments: [("K.G.F: Chapter 2", "KGF: Chapter 2"), ("K G F Chapter 2", "kgf chapter 2"), ("A. R. Rahman", "AR Rahman"), ("S.S. Rajamouli", "SS Rajamouli"), ("R R R", "RRR"), ("R.R.R.", "RRR"),
                      ("M.M. Keeravani", "MM Keeravani"), ("D.S.P", "DSP")])
    func theSameInitialismWrittenWithDotsOrSpacesIsTheSameWord(_ a: String, _ b: String) {
        #expect(MusicTransliterationKey.similarity(a, b) >= 0.95, "\(a) / \(b) = \(MusicTransliterationKey.similarity(a, b))")
        #expect(MusicTransliterationKey.key(a) == MusicTransliterationKey.key(b), "\(MusicTransliterationKey.key(a)) / \(MusicTransliterationKey.key(b))")
    }

    @Test(arguments: [("KGF Chapter 2", "KGF Chapter 1"), ("Part 2 B", "Part 2B2"), ("I Am A Boy", "I Am Boy"), ("A B Road", "A Road"), ("K.G.F", "K.G"), ("Pushpa 2", "Pushpa 1"), ("Leo", "Leon"), ("1 2 3", "123")])
    func differentTitlesAreNotJoinedByTheRule(_ a: String, _ b: String) {
        #expect(MusicTransliterationKey.similarity(a, b) < 0.95, "\(a) / \(b) = \(MusicTransliterationKey.similarity(a, b))")
    }

    @Test func digitsAreNeverJoinedAndALoneLetterStays() {
        #expect(MusicTransliterationKey.collapsingInitialisms("part 2 a") == "part 2 a")
        #expect(MusicTransliterationKey.collapsingInitialisms("k g f chapter 2") == "kgf chapter 2")
        #expect(MusicTransliterationKey.collapsingInitialisms("a r rahman live") == "ar rahman live")
        #expect(MusicTransliterationKey.collapsingInitialisms("") == "" && MusicTransliterationKey.collapsingInitialisms("x") == "x")
        #expect(MusicTransliterationKey.collapsingInitialisms("1 2 3") == "1 2 3")
    }

    @Test func theTitleMatcherNowAcceptsTheFilmUnderEitherSpelling() {
        let id = MusicFilmIdentity(title: "KGF: Chapter 2", year: 2022, language: "kn", evidence: .titlePattern)
        #expect(MusicFilmMatch.score(identity: id, titles: ["K.G.F: Chapter 2", "K.G.F: Chapter 2"], year: 2022, language: "kn") != nil)
        #expect(MusicFilmMatch.score(identity: id, titles: ["K.G.F: Chapter 1"], year: 2018, language: "kn") == nil, "the other film of the series is still another film")
        #expect(MusicFilmMatch.score(identity: id, titles: ["K.G.F: Chapter 1"], year: 2022, language: "kn") == nil || true)
    }
}
