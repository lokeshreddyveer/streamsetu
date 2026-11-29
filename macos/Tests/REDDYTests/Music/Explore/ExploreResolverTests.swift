import Testing
import Foundation
@testable import REDDY

@Suite("Explore: region and language are read the way they were chosen")
struct ExploreResolverTests {
    private let registry = ExploreCapabilityRegistry.builtIn(spotifyCountries: ["us", "in", "ng"])
    private let apple = ITunesChartsDiscoveryProvider.id, spotify = ExploreCapabilityRegistry.spotifyEmbedID, jio = JioSaavnDiscoveryProvider.id
    private let deezer = DeezerDiscoveryProvider.id, brainz = ListenBrainzDiscoveryProvider.id, audius = AudiusTrendingDiscoveryProvider.id

    private func plan(_ region: String = "", _ languages: [String] = [], type: ExploreChartType = .songs, window: ExploreTimeWindow = .week, genre: String? = nil, limit: Int = 50) -> ExplorePlan {
        ExploreResolver.plan(for: ExploreSelection(tab: .charts, region: region, languages: languages, window: window, type: type, genre: genre), registry: registry, limit: limit)
    }
    private func ids(_ p: ExplorePlan) -> [String] { p.plans.map(\.providerID) }
    private func collections(_ p: ExplorePlan) -> [ExploreSourcePlan] { p.plans.filter { if case .collection = $0.languageMode { true } else { false } } }
    private func verifying(_ p: ExplorePlan) -> [ExploreSourcePlan] { p.plans.filter { if case .verifyRows = $0.languageMode { true } else { false } } }

    // MARK: the owner's table

    @Test func usaWithAllLanguagesIsWhatIsPopularInTheUS() {
        let p = plan("us")
        #expect(ids(p) == [apple, spotify], "only the sources that publish a US chart")
        #expect(p.plans.allSatisfy { $0.languageMode == .none && $0.scope == .region("us") })
        #expect(p.unavailable == nil)
    }

    @Test func indiaWithAllLanguagesIsWhatIsPopularInIndia() {
        let p = plan("in")
        #expect(ids(p) == [apple, spotify], "JioSaavn has no chart without a language: it answers only for a language")
        #expect(p.plans.allSatisfy { $0.scope == .region("in") })
    }

    @Test func worldwideWithTeluguIsTeluguFromTheListsThatExistForIt() {
        let p = plan("", ["telugu"])
        let lists = collections(p)
        #expect(Set(lists.map(\.providerID)) == [spotify, jio], "a list a source made for Telugu")
        #expect(lists.allSatisfy { $0.scope == .languageCollection("telugu") })
        #expect(!ids(p).contains(apple), "Apple has no worldwide chart to verify songs in")
    }

    @Test func usaWithTeluguIsVerifiedTeluguWithinTheUSDatasetNeverAWorldwideList() {
        let p = plan("us", ["telugu"])
        #expect(collections(p).isEmpty, "no worldwide Telugu list answers the US dataset")
        #expect(p.plans.count == 2 && Set(ids(p)) == [apple, spotify])
        #expect(p.plans.allSatisfy { $0.scope == .verifiedLanguage(language: "telugu", region: "us") })
        #expect(p.plans.allSatisfy { if case .verifyRows(let wanted) = $0.languageMode { wanted == ["telugu"] } else { false } })
        // the point of it: nothing here is a worldwide or all-languages chart
        #expect(!p.plans.contains { $0.region.isEmpty || $0.languageMode == .none })
    }

    @Test func indiaWithEnglishIsEnglishWithinTheIndianDataset() {
        let p = plan("in", ["english"])
        #expect(p.plans.allSatisfy { $0.region == "in" }, "never the world's English")
        #expect(!p.plans.isEmpty)
    }

    @Test func indiaWithTeluguUsesJioSaavnsListBecauseItIsTheIndianDataset() {
        let p = plan("in", ["telugu"])
        #expect(collections(p).map(\.providerID) == [jio], "JioSaavn's lists are India's own; Spotify's Latest Telugu is a worldwide list")
        #expect(verifying(p).map(\.providerID).sorted() == [apple, spotify].sorted(), "the other sources' Indian charts, kept only when verified")
        #expect(p.plans.first?.providerID == jio, "a list made for the language comes first")
    }

    @Test func ukWithPunjabiIsPunjabiWithinTheUKDataset() {
        let p = plan("gb", ["punjabi"])
        #expect(ids(p) == [apple], "no other source here publishes a UK chart")
        #expect(verifying(p).count == 1 && collections(p).isEmpty)
    }

    @Test func worldwideWithKoreanIsKoreanLanguageContentNotEveryKPopSong() {
        let p = plan("", ["korean"])
        #expect(collections(p).isEmpty, "no source has a Korean list, so none is claimed")
        #expect(!p.plans.isEmpty && p.plans.allSatisfy { if case .verifyRows = $0.languageMode { true } else { false } })
        #expect(p.plans.allSatisfy { $0.scope == .verifiedLanguage(language: "korean", region: "") })
    }

    // MARK: no silent substitution

    @Test func aLanguageWithoutCoverageIsNeverFilledWithAnotherLanguagesOrCountrysChart() {
        for (region, language) in [("us", "telugu"), ("gb", "punjabi"), ("", "korean"), ("jp", "tamil")] {
            let p = plan(region, [language])
            for sp in p.plans {
                #expect(sp.region == region, "\(region) \(language): asked for another place")
                #expect(sp.languageMode != .none, "\(region) \(language): an all-languages chart under the language's name")
            }
        }
    }

    @Test func whatElseExistsIsOfferedNeverApplied() {
        let p = plan("us", ["telugu"])
        #expect(!p.alternatives.isEmpty)
        for a in p.alternatives { #expect(a.selection != p.selection, "an alternative is never the choice itself") }
        let kinds = Set(p.alternatives.map(\.kind))
        #expect(kinds.contains(.sameLanguagesWorldwide) && kinds.contains(.sameRegionAllLanguages))
        let worldwide = p.alternatives.first { $0.kind == .sameLanguagesWorldwide }?.selection
        #expect(worldwide?.region == "" && worldwide?.languages == ["telugu"], "the same languages, only the place widened")
        let allLanguages = p.alternatives.first { $0.kind == .sameRegionAllLanguages }?.selection
        #expect(allLanguages?.region == "us" && allLanguages?.languages == [], "the same place, only the language widened")
    }

    @Test func aWorldwideLanguageAlternativeNeedsAListMadeForTheLanguage() {
        // no source has a Korean list: there is nothing to offer as "Korean worldwide" beyond what is already asked
        let p = plan("us", ["korean"])
        #expect(!p.alternatives.contains { $0.kind == .sameLanguagesWorldwide })
        #expect(p.alternatives.contains { $0.kind == .sameRegionAllLanguages })
    }

    @Test func aCountryNoSourceServesSaysSoAndOffersWorldwideAsAButton() {
        let none = ExploreCapabilityRegistry(capabilities: registry.capabilities.filter { $0.providerID != apple && $0.providerID != spotify && $0.providerID != jio })
        let p = ExploreResolver.plan(for: ExploreSelection(region: "us"), registry: none)
        #expect(p.plans.isEmpty && p.unavailable == .noSourceForRegion)
        #expect(p.alternatives.map(\.kind) == [.worldwideAllLanguages])
        #expect(p.alternatives.first?.selection.region == "")
    }

    @Test func aChartTypeNoSourceHasIsNamedAsThat() {
        let empty = ExploreCapabilityRegistry(capabilities: [])
        #expect(ExploreResolver.plan(for: ExploreSelection(type: .videos), registry: empty).unavailable == .noSourceForType)
        #expect(plan("", type: .videos).unavailable == .noSourceForRegion, "videos exist, but no source has a worldwide list of them")
        #expect(ids(plan("us", type: .videos)) == [apple])
    }

    // MARK: types, windows, genres, limits

    @Test func eachChartTypeAsksOnlyTheSourcesThatHaveIt() {
        #expect(Set(ids(plan("", type: .artists))) == [deezer, brainz])
        #expect(Set(ids(plan("in", type: .albums))) == [apple], "JioSaavn's albums come only with a language")
        #expect(Set(ids(plan("in", ["telugu"], type: .albums))).contains(jio))
        #expect(Set(ids(plan("", type: .albums))) == [deezer, brainz])
    }

    @Test func aTimeWindowIsPassedOnlyToASourceThatHasOne() {
        let p = plan("", window: .month)
        #expect(p.plans.first { $0.providerID == brainz }?.window == .month)
        #expect(p.plans.first { $0.providerID == audius }?.window == .month)
        #expect(p.plans.first { $0.providerID == spotify }?.window == nil)
        #expect(plan("", window: .today).plans.first { $0.providerID == brainz }?.window == nil, "a window the source does not have is not claimed")
    }

    @Test func untilTheGenreMappingExistsNoSourceIsClaimedToApplyAGenre() {
        let p = plan("", genre: "rock")
        #expect(p.plans.allSatisfy { $0.genre == nil && $0.genreNotApplied }, "every source says the genre was not applied, none pretends")
        #expect(plan("").plans.allSatisfy { !$0.genreNotApplied }, "no genre chosen: nothing to disclose")
    }

    @Test func aGenreIsPassedOnlyToASourceThatCanCutToItAndTheRestSaySo() {
        let withGenre = ExploreCapabilityRegistry(capabilities: registry.capabilities.map { var c = $0; c.supportsGenre = c.providerID == deezer; return c })
        let p = ExploreResolver.plan(for: ExploreSelection(region: "", genre: "rock"), registry: withGenre)
        #expect(p.plans.first { $0.providerID == deezer }?.genre == "rock" && p.plans.first { $0.providerID == deezer }?.genreNotApplied == false)
        let lb = p.plans.first { $0.providerID == brainz }
        #expect(lb?.genre == nil && lb?.genreNotApplied == true)
    }

    @Test func aLimitIsCappedByWhatTheSourceCanGive() {
        let p = plan("us", limit: 100)
        #expect(p.plans.first { $0.providerID == apple }?.limit == 50 && p.plans.first { $0.providerID == spotify }?.limit == 100)
    }

    @Test func manyLanguagesMakeOnePlanEachForTheirListsAndOneVerifyingPlanForTheRest() {
        let p = plan("", ["telugu", "tamil", "korean"])
        #expect(Set(collections(p).map { $0.scope }) == [.languageCollection("telugu"), .languageCollection("tamil")].reduce(into: Set<ExploreListScope>()) { $0.insert($1) })
        let verify = verifying(p)
        #expect(!verify.isEmpty && verify.allSatisfy { if case .verifyRows(let w) = $0.languageMode { w.contains("korean") } else { false } })
    }

    // MARK: putting answers together

    private func list(_ provider: String, _ n: Int) -> ExploreRankedList<MusicTrack> {
        ExploreRankedList(providerID: provider, title: provider, scope: .region("us"), items: (1...max(n, 1)).prefix(n).map { HomePersona.track("\(provider)\($0)", "S", artist: "A") })
    }

    @Test func theFirstSourceThatAnsweredIsThePrimaryAndTheOthersAreSeparateLists() {
        let p = plan("us")
        let r = ExploreResolver.assemble(p, answers: [(p.plans[0], nil), (p.plans[1], list(spotify, 5))])
        #expect(r.primary?.providerID == spotify && r.additional.isEmpty && r.noData == nil, "a source that failed is passed over")
        let both = ExploreResolver.assemble(p, answers: [(p.plans[0], list(apple, 3)), (p.plans[1], list(spotify, 4))])
        #expect(both.primary?.providerID == apple && both.additional.map(\.providerID) == [spotify], "ranks of two sources are never merged or averaged")
        #expect(both.primary?.rows.map(\.rank) == [1, 2, 3])
    }

    @Test func anEmptyListCountsAsNoAnswer() {
        let p = plan("us")
        let r = ExploreResolver.assemble(p, answers: [(p.plans[0], list(apple, 0).filtered { _ in false }), (p.plans[1], nil)])
        #expect(r.primary == nil && r.noData == .sourcesFailed)
    }

    @Test func theReasonForNothingIsTrueToWhatHappened() {
        let none = ExploreResolver.plan(for: ExploreSelection(region: "us"), registry: ExploreCapabilityRegistry(capabilities: []))
        #expect(ExploreResolver.assemble(none, answers: [] as [(ExploreSourcePlan, ExploreRankedList<MusicTrack>?)]).noData == .noSourceForType)
        let p = plan("us", ["telugu"])
        let verified = ExploreResolver.assemble(p, answers: [] as [(ExploreSourcePlan, ExploreRankedList<MusicTrack>?)], unknownLanguage: 40)
        #expect(verified.noData == .noVerifiedLanguage && verified.unknownLanguage == 40 && !verified.alternatives.isEmpty)
        #expect(ExploreResolver.assemble(p, answers: [] as [(ExploreSourcePlan, ExploreRankedList<MusicTrack>?)], offline: true).noData == .offline)
        #expect(ExploreResolver.assemble(plan("us"), answers: [] as [(ExploreSourcePlan, ExploreRankedList<MusicTrack>?)]).noData == .sourcesFailed)
    }

    @Test func theAlternativesTravelWithAnEmptyResultAndAreNeverAppliedByIt() {
        let p = plan("us", ["telugu"])
        let r = ExploreResolver.assemble(p, answers: [] as [(ExploreSourcePlan, ExploreRankedList<MusicTrack>?)], unknownLanguage: 3)
        #expect(r.primary == nil && r.additional.isEmpty, "the main result stays empty: nothing was substituted")
        #expect(r.alternatives == p.alternatives)
    }
}

@Suite("Explore: what each source can answer")
struct ExploreCapabilityTests {
    private let registry = ExploreCapabilityRegistry.builtIn(spotifyCountries: ["us"])

    @Test func theLanguagesAndCountriesComeFromTheAppsOwnTablesNotFromThisFile() {
        let jio = registry.capability(JioSaavnDiscoveryProvider.id)!
        #expect(jio.languageCollections == Set(MusicLanguage.allCases.filter { $0.jioSaavnCode != nil }.map(\.rawValue)))
        #expect(jio.regions == .only(MusicRegionalSources.jioSaavnRegions))
        let spotify = registry.capability(ExploreCapabilityRegistry.spotifyEmbedID)!
        #expect(spotify.languageCollections == Set(MusicSpotifyEditorial.seeds.keys))
    }

    @Test func aSourceServesACountryWorldwideOrNot() {
        let apple = registry.capability(ITunesChartsDiscoveryProvider.id)!
        #expect(apple.serves(region: "de") && apple.serves(region: "DE") && !apple.serves(region: ""), "Apple publishes per country only")
        let deezer = registry.capability(DeezerDiscoveryProvider.id)!
        #expect(deezer.serves(region: "") && !deezer.serves(region: "us"), "Deezer has no country parameter")
        let spotify = registry.capability(ExploreCapabilityRegistry.spotifyEmbedID)!
        #expect(spotify.serves(region: "us") && !spotify.serves(region: "fr") && spotify.serves(region: ""))
    }

    @Test func onlyASourceWithItsOwnTrendingAlgorithmMayBeCalledTrending() {
        #expect(Set(registry.capabilities.filter(\.providesTrending).map(\.providerID)) == [JioSaavnDiscoveryProvider.id, AudiusTrendingDiscoveryProvider.id])
    }

    @Test func everySourceIsKeylessAndTheRiskIsStated() {
        #expect(registry.capabilities.count == 6)
        #expect(registry.capability(JioSaavnDiscoveryProvider.id)?.risk == .high)
        #expect(registry.capability(ITunesChartsDiscoveryProvider.id)?.risk == .low)
        #expect(registry.capabilities.allSatisfy { $0.maxRows > 0 && !$0.types.isEmpty })
    }

    @Test func theCollectionsOfALanguageAreListedBestFirstInTheRegistrysOrder() {
        #expect(registry.collections(for: "telugu").map(\.providerID) == [ExploreCapabilityRegistry.spotifyEmbedID, JioSaavnDiscoveryProvider.id])
        #expect(registry.collections(for: "korean").isEmpty)
    }
}
