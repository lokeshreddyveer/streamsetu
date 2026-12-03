import Testing
import Foundation
@testable import REDDY

@Suite struct ExploreCatalogueTests {
    @Test func decadeQueryUsesFirstReleaseDateRangeAndNoSecondaryTypes() {
        let q = ExploreCatalogueQuery(fromYear: 1990, toYear: 1999, genre: "rock", type: "album")
        let s = ExploreCatalogue.lucene(q, kind: .albums)
        #expect(s.contains("firstreleasedate:[1990 TO 1999]"))
        #expect(s.contains("tag:\"rock\""))
        #expect(s.contains("primarytype:album"))
    }

    @Test func yearQueryIsASingleYear() {
        let s = ExploreCatalogue.lucene(ExploreCatalogueQuery(fromYear: 1984, toYear: 1984), kind: .songs)
        #expect(s == "firstreleasedate:[1984 TO 1984]")
    }

    @Test func languageQueryIsAReleaseSearch() {
        let s = ExploreCatalogue.lucene(ExploreCatalogueQuery(fromYear: 2000, toYear: 2009, language: "hin"), kind: .albums)
        #expect(s.contains("lang:hin") && s.contains("date:[2000 TO 2009]") && s.contains("status:official"))
    }

    @Test func quotesInAGenreCannotBreakTheQuery() {
        let s = ExploreCatalogue.lucene(ExploreCatalogueQuery(genre: "a\"b\\c"), kind: .albums)
        #expect(s.contains("tag:\"a b c\""))
    }

    @Test func parsesReleaseGroupsAndTags() {
        let json = #"{"count":2,"release-groups":[{"id":"g1","title":"One","first-release-date":"1991-05-01","primary-type":"Album","artist-credit":[{"name":"A","artist":{"id":"a1","name":"A"}}],"releases":[{"id":"r1"}],"tags":[{"name":"rock"},{"name":"Grunge"}]},{"id":"g2","title":"","artist-credit":[]}]}"#
        let r = ExploreCatalogue.parseGroups(Data(json.utf8))
        #expect(r.total == 2 && r.groups.count == 1)
        #expect(r.groups[0].album.id == "r1" && r.groups[0].album.thumbnails.first?.url.contains("release-group/g1") == true)
        let p = ExploreCatalogue.page(groups: r.groups, total: r.total)
        #expect(p.artists.count == 1 && p.tags.map(\.name).contains("grunge"))
    }

    @Test func parsesRecordings() {
        let json = #"{"count":1,"recordings":[{"id":"x","title":"Song","length":200000,"artist-credit":[{"name":"A","artist":{"id":"a1","name":"A"}}],"releases":[{"id":"r","title":"Alb","release-group":{"id":"g"}}]}]}"#
        let r = ExploreCatalogue.parseRecordings(Data(json.utf8))
        #expect(r.songs.count == 1 && r.songs[0].album?.title == "Alb")
    }

    @Test func releaseSearchKeepsOneReleasePerGroup() {
        let json = #"{"count":2,"releases":[{"id":"r1","title":"T","date":"2001","release-group":{"id":"g"}},{"id":"r2","title":"T","date":"2001","release-group":{"id":"g"}}]}"#
        #expect(ExploreCatalogue.parseReleases(Data(json.utf8)).groups.count == 1)
    }
}

@Suite struct ExploreGenreRegistryTests {
    @Test func parsesGenresAndVerifiedPairs() {
        let g = #"{"genre-count":2,"genres":[{"id":"a","name":"rock","disambiguation":""},{"id":"b","name":"grunge"}]}"#
        let p = ExploreGenreRegistry.parseGenres(Data(g.utf8))
        #expect(p.genres.count == 2 && p.count == 2)
        let w = #"{"results":{"bindings":[{"c":{"value":"b"},"p":{"value":"a"}},{"c":{"value":"b"},"p":{"value":"a"}},{"c":{"value":"a"},"p":{"value":"a"}}]}}"#
        let pairs = ExploreGenreRegistry.parsePairs(Data(w.utf8))
        #expect(pairs == [["b", "a"]])
        let r = ExploreGenreRegistry(genres: p.genres, pairs: pairs, savedAt: Date())
        #expect(r.children(of: p.genres[0]).map(\.name) == ["grunge"] && r.parents(of: p.genres[1]).map(\.name) == ["rock"] && r.parents(of: p.genres[0]).isEmpty)
    }

    @Test func registryGenresAndDecadesAreCategoriesWithoutCollections() {
        let r = ExploreGenreRegistry(genres: [.init(id: "x", name: "Shoegaze")], pairs: [], savedAt: Date())
        #expect(ExploreCategoryCatalog.category(.genre, key: "shoegaze", in: [], registry: r) != nil)
        #expect(ExploreCategoryCatalog.category(.genre, key: "shoegaze", in: []) == nil)
        let decades = ExploreCategoryCatalog.categories(.decade, in: [], earliestDecade: 1880)
        #expect(decades.last?.key == "1880" && decades.first?.key == String(ExploreCategoryCatalog.currentYear / 10 * 10))
        #expect(ExploreCategoryCatalog.categories(.decade, in: []).isEmpty)
        #expect(ExploreCategoryCatalog.category(.year, key: "1890", in: []) != nil)
    }
}

@Suite struct ExploreCatalogueNewReleasesAndCacheTests {
    private func page(_ title: String) -> ExploreCataloguePage {
        ExploreCataloguePage(albums: [MusicAlbum(id: title, providerID: "p", title: title, artists: [], thumbnails: [])], songs: [], artists: [], tags: [(name: "rock", count: 2)], total: 1)
    }

    @Test func newReleasesQueryIsAReleaseSearchOverTheLastDays() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15 UTC
        let s = ExploreCatalogue.lucene(ExploreCatalogueQuery(genre: "rock", language: "hin", recentDays: 30), kind: .newReleases, now: now)
        #expect(s.contains("date:[2026-12-16 TO 2027-01-15]") && s.contains("status:official") && s.contains("lang:hin") && s.contains("tag:\"rock\""))
        #expect(!s.contains("firstreleasedate"))
    }

    @Test func aRepeatedAskIsAnsweredFromMemoryWithoutTheSource() async throws {
        let cache = ExploreCatalogueCache(file: nil)
        let calls = Counter()
        let loader = cache.loader(over: { @Sendable _, _ in await calls.bump(); return self.page("A") })
        _ = try await loader(ExploreCatalogueQuery(genre: "rock"), .albums)
        _ = try await loader(ExploreCatalogueQuery(genre: "rock"), .albums)
        #expect(await calls.value == 1)
        _ = try await loader(ExploreCatalogueQuery(genre: "jazz"), .albums)
        #expect(await calls.value == 2)
    }

    @Test func twoAsksAtOnceShareOneRequest() async throws {
        let cache = ExploreCatalogueCache(file: nil)
        let calls = Counter()
        let loader = cache.loader(over: { @Sendable _, _ in await calls.bump(); try await Task.sleep(nanoseconds: 150_000_000); return self.page("A") })
        async let a = loader(ExploreCatalogueQuery(genre: "rock"), .albums)
        async let b = loader(ExploreCatalogueQuery(genre: "rock"), .albums)
        _ = try await (a, b)
        #expect(await calls.value == 1)
    }

    @Test func aStaleAnswerIsShownAtOnceAndRefreshedInTheBackground() async throws {
        let clock = Clock()
        let cache = ExploreCatalogueCache(file: nil, now: { clock.now })
        let calls = Counter()
        let loader = cache.loader(over: { @Sendable _, _ in let n = await calls.bump(); return self.page("v\(n)") })
        let first = try await loader(ExploreCatalogueQuery(genre: "rock"), .albums)
        #expect(first.albums.first?.title == "v1")
        clock.advance(by: 5 * 86_400)   // older than any catalogue window
        let second = try await loader(ExploreCatalogueQuery(genre: "rock"), .albums)
        #expect(second.albums.first?.title == "v1")   // the old answer, at once
        for _ in 0..<250 where await calls.value < 2 { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(await calls.value == 2)
        let third = try await loader(ExploreCatalogueQuery(genre: "rock"), .albums)
        #expect(third.albums.first?.title == "v2")
    }

    @Test func aFailureIsNeverStoredAndAnAnswerSurvivesARestart() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("catalogue-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let cache = ExploreCatalogueCache(file: file)
        let failing = cache.loader(over: { @Sendable _, _ in throw MusicError.notFound })
        await #expect(throws: (any Error).self) { _ = try await failing(ExploreCatalogueQuery(genre: "x"), .albums) }
        #expect(await cache.count == 0)
        let ok = cache.loader(over: { @Sendable _, _ in self.page("kept") })
        _ = try await ok(ExploreCatalogueQuery(genre: "x"), .albums)
        let reopened = ExploreCatalogueCache(file: file)
        let calls = Counter()
        let again = reopened.loader(over: { @Sendable _, _ in await calls.bump(); return self.page("new") })
        let p = try await again(ExploreCatalogueQuery(genre: "x"), .albums)
        #expect(p.albums.first?.title == "kept" && p.tags.first?.name == "rock")
        #expect(await calls.value == 0)
    }

    @Test func spotifyEditorialTableStaysUniqueAfterExpansion() {
        let ids = ExploreSpotifyEditorial.entries.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(ExploreSpotifyEditorial.entries.filter { $0.kind == .activity }.count >= 8)
    }
}

private actor Counter { private(set) var value = 0; @discardableResult func bump() -> Int { value += 1; return value } }
private final class Clock: @unchecked Sendable {
    private let lock = NSLock(); private var t = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.lock(); defer { lock.unlock() }; return t }
    func advance(by s: TimeInterval) { lock.lock(); t = t.addingTimeInterval(s); lock.unlock() }
}

@Suite struct ExploreCatalogueFilterCombinationTests {
    @Test func genreEraAndTypeCombineAndEachResetsAlone() {
        var q = ExploreCatalogueQuery(fromYear: 1990, toYear: 1999, genre: "jazz", type: "ep")
        let all = ExploreCatalogue.lucene(q, kind: .albums)
        #expect(all.contains("firstreleasedate:[1990 TO 1999]") && all.contains("tag:\"jazz\"") && all.contains("primarytype:ep"))
        q.type = nil
        #expect(!ExploreCatalogue.lucene(q, kind: .albums).contains("primarytype"))
        q.fromYear = nil; q.toYear = nil
        #expect(ExploreCatalogue.lucene(q, kind: .albums) == "tag:\"jazz\" AND NOT secondarytype:*")
        q.genre = nil
        #expect(ExploreCatalogue.lucene(q, kind: .albums) == "NOT secondarytype:*")
    }

    @Test func languageEraTypeCombineAsAReleaseSearchAndAMoodIsATag() {
        let q = ExploreCatalogueQuery(fromYear: 2010, toYear: 2019, genre: "upbeat", type: "album", language: "tam")
        let s = ExploreCatalogue.lucene(q, kind: .albums)
        #expect(s.contains("lang:tam") && s.contains("date:[2010 TO 2019]") && s.contains("tag:\"upbeat\"") && s.contains("primarytype:album"))
        #expect(ExploreCatalogue.lucene(ExploreCatalogueQuery(genre: "upbeat"), kind: .songs) == "tag:\"upbeat\"")
    }

    @Test func differentFiltersNeverShareACacheKey() {
        let a = ExploreCatalogueCache.key(ExploreCatalogueQuery(genre: "rock"), .albums)
        #expect(a != ExploreCatalogueCache.key(ExploreCatalogueQuery(genre: "rock", type: "ep"), .albums))
        #expect(a != ExploreCatalogueCache.key(ExploreCatalogueQuery(genre: "rock"), .songs))
        #expect(a != ExploreCatalogueCache.key(ExploreCatalogueQuery(genre: "rock", language: "hin"), .albums))
        #expect(ExploreCatalogueCache.key(ExploreCatalogueQuery(genre: "rock", recentDays: 90), .newReleases) != ExploreCatalogueCache.key(ExploreCatalogueQuery(genre: "rock", recentDays: 30), .newReleases))
    }
}

@Suite struct ExploreCataloguePeriodsAndTypesTests {
    @Test func upcomingLooksForward() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15 UTC
        let s = ExploreCatalogue.lucene(ExploreCatalogueQuery(recentDays: -90), kind: .newReleases, now: now)
        #expect(s.contains("date:[2027-01-15 TO 2027-04-15]"))
        let today = ExploreCatalogue.lucene(ExploreCatalogueQuery(recentDays: 1), kind: .newReleases, now: now)
        #expect(today.contains("date:[2027-01-14 TO 2027-01-15]"))
    }

    @Test func liveCompilationAndSoundtrackAreSecondaryTypes() {
        for t in ["live", "compilation", "soundtrack"] {
            let s = ExploreCatalogue.lucene(ExploreCatalogueQuery(genre: "jazz", type: t), kind: .albums)
            #expect(s.contains("secondarytype:" + t) && !s.contains("NOT secondarytype") && !s.contains("primarytype"))
        }
        #expect(ExploreCatalogue.lucene(ExploreCatalogueQuery(type: "single"), kind: .albums).contains("primarytype:single AND NOT secondarytype:*"))
    }

    @Test func vocalAndInstrumentalAreTags() {
        #expect(ExploreCatalogue.lucene(ExploreCatalogueQuery(genre: "jazz", instrumental: true), kind: .songs).hasSuffix("tag:\"instrumental\""))
        #expect(ExploreCatalogue.lucene(ExploreCatalogueQuery(genre: "jazz", instrumental: false), kind: .songs).hasSuffix("NOT tag:\"instrumental\""))
        #expect(ExploreCatalogueCache.key(ExploreCatalogueQuery(genre: "jazz", instrumental: true), .songs) != ExploreCatalogueCache.key(ExploreCatalogueQuery(genre: "jazz", instrumental: false), .songs))
    }
}

@Suite struct ExploreSpecialtyTests {
    @Test func artistRolesAndGroupsBuildTheArtistSearch() {
        var q = ExploreCatalogueQuery(); q.tags = ["classical", "classical music"]; q.role = "conductor"
        let s = ExploreCatalogue.lucene(q, kind: .artists)
        #expect(s == "(tag:\"classical\" OR tag:\"classical music\") AND tag:\"conductor\" AND type:person")
        q.role = "orchestra"; q.groupsOnly = true
        #expect(ExploreCatalogue.lucene(q, kind: .artists).hasSuffix("type:group"))
    }

    @Test func aSpecialtyScopesAlbumsByTagAndSecondaryType() {
        var q = ExploreCatalogueQuery(type: "soundtrack"); q.tags = ["film", "film score"]
        let s = ExploreCatalogue.lucene(q, kind: .albums)
        #expect(s.contains("secondarytype:soundtrack") && s.contains("(tag:\"film\" OR tag:\"film score\")") && !s.contains("NOT secondarytype"))
    }

    @Test func worksMovementsAndInstrumentsAreEntitiesOfTheirOwn() {
        let works = #"{"work-count":2,"works":[{"id":"w1","title":"Symphony No. 5","type":"Symphony"},{"id":"w2","title":"Symphony No. 5","type":null},{"id":"w3","title":"Sonata","disambiguation":"for piano"}]}"#
        let r = ExploreCatalogue.parseWorks(Data(works.utf8))
        #expect(r.works.map(\.id) == ["w1", "w3"] && r.works[0].detail == "Symphony" && r.works[1].detail == "for piano")
        let parts = #"{"relations":[{"type":"parts","direction":"forward","work":{"id":"m1","title":"I. Allegro"}},{"type":"parts","direction":"backward","work":{"id":"x","title":"Whole"}},{"type":"arrangement","direction":"forward","work":{"id":"y","title":"Arr"}}]}"#
        #expect(ExploreCatalogue.parseMovements(Data(parts.utf8)).map(\.id) == ["m1"])
        let ins = #"{"count":1,"instruments":[{"id":"i1","name":"guitar","type":"String instrument"}]}"#
        let i = ExploreCatalogue.parseInstruments(Data(ins.utf8))
        #expect(i.instruments.first?.detail == "String instrument" && i.total == 1)
    }

    @Test func everyHubIsUniqueAndItsSubHubsExist() {
        let ids = ExploreSpecialty.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        for h in ExploreSpecialty.all { for s in h.subs { #expect(ExploreSpecialty.hub(s) != nil, Comment(rawValue: s)) } }
    }

    @Test func descendantsComeOnlyFromTheRegistry() {
        let r = ExploreGenreRegistry(genres: [.init(id: "a", name: "Classical"), .init(id: "b", name: "Baroque"), .init(id: "c", name: "Late Baroque"), .init(id: "d", name: "Rock")], pairs: [["b", "a"], ["c", "b"]], savedAt: Date())
        #expect(ExploreSpecialty.descendants(of: ["classical"], in: r).map(\.name) == ["Baroque", "Late Baroque"])
        #expect(ExploreSpecialty.descendants(of: ["classical"], in: r, depth: 1).map(\.name) == ["Baroque"])
        #expect(ExploreSpecialty.descendants(of: ["classical"], in: nil).isEmpty)
        let named = ExploreGenreRegistry(genres: [.init(id: "a", name: "classical"), .init(id: "b", name: "carnatic classical"), .init(id: "c", name: "neoclassical metal"), .init(id: "d", name: "folk rock")], pairs: [], savedAt: Date())
        #expect(ExploreSpecialty.descendants(of: ["classical"], in: named).map(\.name) == ["carnatic classical"], "a genre named for the anchor counts; one that only contains its letters does not")
    }
}
