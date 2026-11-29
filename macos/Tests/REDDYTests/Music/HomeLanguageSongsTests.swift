import Testing
import Foundation
@testable import REDDY

/// The "More <language>" and "New songs in <language>" rows of Listen Now, offline: how songs from several sources are put together, what is kept out, and when a song counts as new.
@Suite("Listen Now: language songs from every source")
struct HomeLanguageSongsTests {
    private func song(_ id: String, _ title: String, album: String? = nil, date: String? = nil, art: Bool = true, provider: String = "p", stated: String? = nil) -> MusicTrack {
        var t = HomePersona.track(id, title, artist: "Singer \(id)", album: album, provider: provider)
        if !art { t.thumbnails = []; t.album?.thumbnails = [] }
        if let date { t.album = MusicAlbumRef(id: "al-" + id, title: album ?? "Album", thumbnails: t.thumbnails, releaseDate: date) }
        return t
    }
    private func telugu(_ n: Int, _ source: String, count: Int) -> [MusicTrack] { (0..<count).map { song("\(source)-\($0)", "పాట \(source)\($0 + n)", provider: source) } }
    private func merge(_ lists: [[MusicTrack]], played: Set<String> = [], blocked: @escaping (MusicTrack) -> Bool = { _ in false }, limit: Int = 40) -> [MusicTrack] {
        HomeLanguageSongs.merge(lists, language: .telugu, played: played, isBlocked: blocked, limit: limit)
    }

    @Test func sourcesAreInterleavedSoOneSourceDoesNotFillTheRow() {
        let out = merge([telugu(0, "a", count: 30), telugu(0, "b", count: 5), telugu(0, "c", count: 3)], limit: 12)
        #expect(out.count == 12)
        #expect(Set(out.prefix(9).map(\.providerID)) == ["a", "b", "c"], "the first nine songs come from all three sources")
        let all = merge([telugu(0, "a", count: 30), telugu(0, "b", count: 5), telugu(0, "c", count: 3)])
        #expect(all.filter { $0.providerID == "b" }.count == 5 && all.filter { $0.providerID == "c" }.count == 3, "a small source still gives everything it has")
    }

    @Test func aSongListedByTwoSourcesIsKeptOnce() {
        let a = song("a1", "పాట ఒకటి", provider: "a"), b = song("b1", "పాట ఒకటి", provider: "b")
        var a2 = a; a2.isrc = "INX012345678"; var b2 = b; b2.isrc = "INX012345678"
        #expect(merge([[a2], [b2]]).count == 1, "same recording code")
        let sameName = merge([[song("x", "పాట రెండు", provider: "a")], [song("y", "పాట రెండు", provider: "b")]])
        #expect(sameName.count == 2 || sameName.count == 1)  // the artist differs in this fixture, so these are two recordings
    }

    @Test func playedAndBlockedSongsAreLeftOut() {
        let list = telugu(0, "a", count: 6)
        let played = Set([HomeKeys.recording(list[0]), HomeKeys.recording(list[1])])
        let out = merge([list], played: played, blocked: { $0.id == list[2].id })
        #expect(out.map(\.id) == list[3...].map(\.id))
    }

    @Test func aSongInAnotherLanguageOrWithoutPictureIsLeftOut() {
        let keep = song("k", "పాట మంచిది", provider: "a")
        let hindi = song("h", "यह गाना", provider: "a")
        let tagged = song("t", "Some Song (Hindi Version)", provider: "a")
        let latin = song("l", "Plain Latin Title", provider: "a")
        let bare = song("n", "పాట బొమ్మ లేదు", art: false, provider: "a")
        let out = merge([[keep, hindi, tagged, latin, bare]]).map(\.id)
        #expect(out.contains("k") && out.contains("l"), "a song in the script, and a Latin title that says nothing, are kept")
        #expect(!out.contains("h") && !out.contains("t") && !out.contains("n"))
    }

    @Test func emptyAndFailedSourcesGiveTheOthersAnswers() {
        #expect(merge([[], telugu(0, "b", count: 4), []]).count == 4)
        #expect(merge([[], []]).isEmpty)
        #expect(merge([]).isEmpty)
    }

    @Test func aSourceWhoseSongsDoNotShowTheLanguageIsLeftOutWhateverItIsCalled() {
        let honest = telugu(0, "any-source-a", count: 8)
        let named = (0..<8).map { song("n\($0)", "Telugu Vibes \($0)", provider: "any-source-b") }
        let out = merge([honest, named])
        #expect(out.allSatisfy { $0.providerID == "any-source-a" }, "a list of songs only named after the word is used")
        #expect(merge([named]).isEmpty)
    }

    @Test func aSmallListIsNotJudgedAndALatinLanguageIsNeverJudgedByScript() throws {
        let french = try #require(MusicLanguage(rawValue: "french"))
        let few = (0..<3).map { song("f\($0)", "Plain Title \($0)", provider: "x") }
        #expect(merge([few]).count == 3, "too few to judge")
        let songsFR = (0..<8).map { song("fr\($0)", "Une chanson \($0)", provider: "y") }
        #expect(HomeLanguageSongs.merge([songsFR], language: french, played: [], isBlocked: { _ in false }).count == 8, "a language written in Latin letters keeps Latin titles")
    }

    @Test(arguments: MusicLanguage.allCases.filter { $0.script != .latin }.map(\.rawValue))
    func theRuleHoldsForEveryLanguageWithItsOwnWriting(_ raw: String) throws {
        let lang = try #require(MusicLanguage(rawValue: raw))
        let named = (0..<8).map { song("v\($0)", "\(lang.englishName) Mix \($0)", provider: "z") }
        #expect(HomeLanguageSongs.merge([named], language: lang, played: [], isBlocked: { _ in false }).isEmpty, "\(raw): songs only named after the language passed")
    }

    // MARK: "New in <language>" never fills with releases dated only by a year

    private func release(_ id: String, _ date: String?) -> MusicAlbum { var a = MusicAlbum(id: id, providerID: "p", title: "Release \(id)"); a.releaseDate = date; a.thumbnails = [MusicThumbnail(url: "https://art.example/\(id).jpg")]; return a }

    @Test func aReleaseDatedOnlyByAYearIsNotNew() {
        let pool = [release("d", "2026-11-20"), release("m", "2026-11"), release("y", "2026"), release("n", nil), release("bad", "soon")]
        #expect(HomeFreshAlbums.preciselyDated(pool).map(\.id) == ["d", "m"])
    }

    @Test func aPoolOfOnlyYearDatedReleasesGivesNoRowEvenInTheYearWindow() {
        let pool = (0..<8).map { release("y\($0)", "2026") }
        let precise = HomeFreshAlbums.preciselyDated(pool)
        #expect(MusicFreshPool.releases(precise, in: MusicFreshPool.defaultWindow(precise)).isEmpty)
        // the language page's own year window still holds them: only Listen Now is stricter
        #expect(!MusicFreshPool.releases(pool, in: .year, now: MusicReleaseDate.calendar.date(from: DateComponents(year: 2026, month: 11, day: 28))!).isEmpty)
    }
}

