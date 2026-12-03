import Testing
import Foundation
@testable import REDDY

@Suite("Explore: reading what the sources send")
struct ExploreFetchersTests {
    private func json(_ text: String) -> Any { try! JSONSerialization.jsonObject(with: Data(text.utf8)) }

    @Test func appleMarketingRowsKeepTheirOrderRanksAndTheExplicitFlag() throws {
        let obj = json(#"""
        {"feed":{"results":[
          {"id":"1","name":"First","artistName":"A","artistId":"10","artworkUrl100":"https://x/100x100bb.jpg","contentAdvisoryRating":"Explicit"},
          {"id":"2","name":"Second","artistName":"B","artworkUrl100":"https://x/100x100bb.jpg"},
          {"id":"3","name":"","artistName":"C"},
          {"name":"No id","artistName":"D"}]}}
        """#)
        let rows = ExploreLiveFetcher.appleMarketing(obj, type: .songs)
        #expect(rows.count == 2, "a row with no title or no id is not a row")
        guard case .track(let first) = rows[0], case .track(let second) = rows[1] else { Issue.record("not songs"); return }
        #expect(first.title == "First" && second.title == "Second" && first.explicit && !second.explicit)
        #expect(first.thumbnails.last?.url.contains("600x600bb") == true, "a bigger picture is asked for")
        #expect(first.artists.first?.id == "10" && second.artists.first?.id == "")
    }

    @Test func appleAlbumsAreAlbumsWithTheirDay() {
        let rows = ExploreLiveFetcher.appleMarketing(json(#"{"feed":{"results":[{"id":"9","name":"Album","artistName":"A","releaseDate":"2026-11-20T08:00:00Z"}]}}"#), type: .albums)
        guard case .album(let a)? = rows.first else { Issue.record("not an album"); return }
        #expect(a.title == "Album" && a.releaseDate == "2026-11-20")
    }

    @Test func aFeedWithNothingInItGivesNothing() {
        for body in [#"{}"#, #"{"feed":{}}"#, #"{"feed":{"results":[]}}"#, #"[]"#] { #expect(ExploreLiveFetcher.appleMarketing(json(body), type: .songs).isEmpty, "\(body)") }
    }

    @Test func listenBrainzStatsBecomeSongsAlbumsAndArtistsWithCoverArt() {
        let songs = ExploreLiveFetcher.listenBrainz(json(#"{"payload":{"recordings":[{"recording_mbid":"r1","track_name":"T","artist_name":"A","artist_mbids":["m1"],"release_name":"R","release_mbid":"rel","caa_id":5,"caa_release_mbid":"c1"},{"track_name":"no id"}]}}"#), type: .songs)
        guard case .track(let t)? = songs.first, songs.count == 1 else { Issue.record("songs"); return }
        #expect(t.title == "T" && t.artists.first?.id == "m1" && t.thumbnails.first?.url == "https://coverartarchive.org/release/c1/5-500.jpg")
        let albums = ExploreLiveFetcher.listenBrainz(json(#"{"payload":{"release_groups":[{"release_group_mbid":"g1","release_group_name":"G","artist_name":"A"}]}}"#), type: .albums)
        guard case .album(let a)? = albums.first else { Issue.record("albums"); return }
        #expect(a.title == "G" && a.thumbnails.isEmpty, "no cover art ids: no picture is made up")
        let artists = ExploreLiveFetcher.listenBrainz(json(#"{"payload":{"artists":[{"artist_mbid":"a1","artist_name":"Name"}]}}"#), type: .artists)
        guard case .artist(let ar)? = artists.first else { Issue.record("artists"); return }
        #expect(ar.name == "Name")
    }

    @Test func aListNeverHoldsOneThingTwiceAndKeepsTheFirstPlace() {
        func song(_ id: String) -> MusicBrowseItem { .track(HomePersona.track(id, "S", artist: "A")) }
        let rows = ExploreLiveFetcher.withoutRepeats([song("a"), song("b"), song("a"), song("c"), song("b")])
        #expect(rows.compactMap { if case .track(let t) = $0 { t.id } else { nil } } == ["a", "b", "c"])
    }

    // MARK: Spotify's chart lists (data)

    @Test func everyChartEntryIsAWellFormedListId() {
        for (region, id) in ExploreSpotifyCharts.seeds {
            #expect(MusicSpotifyEditorial.isListID(id), "\(region.isEmpty ? "world" : region): '\(id)' is not a Spotify list id")
            #expect(region.isEmpty || (region.count == 2 && region == region.lowercased()), "\(region)")
        }
        #expect(Set(ExploreSpotifyCharts.seeds.values).count == ExploreSpotifyCharts.seeds.count, "one list for two countries")
    }

    @Test func aCountryHasAListOnlyWhenTheTableOrTheFileSaysSo() {
        #expect(ExploreSpotifyCharts.playlistID(region: "us", overrides: [:]) != nil && ExploreSpotifyCharts.playlistID(region: "", overrides: [:]) != nil)
        #expect(ExploreSpotifyCharts.playlistID(region: "ZZ", overrides: [:]) == nil, "nothing is guessed from another country")
        let id = "37i9dQZEVXbabcdefghi01"
        // a country the table has no list for (found from the table, not named here)
        let free = MusicDiscoveryRegion.supported.map(\.code).first { ExploreSpotifyCharts.seeds[$0] == nil } ?? "zz"
        #expect(ExploreSpotifyCharts.playlistID(region: free, overrides: [free: id]) == id, "the file adds a country")
        #expect(ExploreSpotifyCharts.playlistID(region: "us", overrides: ["us": id]) == id, "the file replaces an entry")
        #expect(ExploreSpotifyCharts.playlistID(region: free, overrides: [free: "bad id"]) == nil, "a malformed id is ignored")
        #expect(ExploreSpotifyCharts.countries(overrides: [free: id]).contains(free) && !ExploreSpotifyCharts.countries(overrides: [:]).contains(""))
    }

    @Test func theCapabilityTableReadsTheCountriesFromTheData() {
        let spotify = ExploreCapabilityRegistry.builtIn(spotifyCountries: ExploreSpotifyCharts.countries(overrides: [:])).capability(ExploreCapabilityRegistry.spotifyEmbedID)
        #expect(spotify?.regions == .only(ExploreSpotifyCharts.countries(overrides: [:])))
    }
}
