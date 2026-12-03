import Testing
import Foundation
@testable import REDDY

@Suite("Explore: new releases (level 1 and 2)")
struct ExploreReleasesTests {
    private func searchBody(_ ids: [String]) -> Data {
        let rows = ids.enumerated().map { #"{"id":"\#($1)","title":"Album \#($1)","date":"2026-11-\#(String(format: "%02d", 28 - $0))","release-group":{"id":"g\#($1)","primary-type":"Album"},"artist-credit":[{"name":"Artist","artist":{"id":"x"}}]}"# }
        return Data(("{\"releases\":[" + rows.joined(separator: ",") + "]}").utf8)
    }

    /// MusicBrainz answers the search; the Cover Art Archive has art for the releases in `withArt` and answers 404 for the rest.
    private func transport(ids: [String], withArt: Set<String>) -> ScriptedTransport {
        ScriptedTransport { url, _ in
            if url.host == "musicbrainz.org" { return self.searchBody(ids) }
            let id = url.lastPathComponent
            if withArt.contains(id) { return Data(#"{"images":[{"front":true}]}"#.utf8) }
            throw MusicError.notFound
        }
    }

    @Test func aReleaseWithoutCoverArtIsLeftOutNeverShownAsABlankSquare() async throws {
        let t = transport(ids: ["a", "b", "c", "d", "e"], withArt: ["a", "c", "e"])
        let albums = try await ExploreReleases.search(languages: [MusicLanguage(rawValue: "telugu")!], region: "in", transport: t)
        #expect(albums.map(\.id) == ["a", "c", "e"], "in the order of the search (newest first), only those with art")
        #expect(albums.allSatisfy { $0.thumbnails.first?.url.contains("coverartarchive.org/release/") == true })
    }

    @Test func nothingFoundIsSaidAsNothingNotAnEmptyShelf() async {
        let t = transport(ids: ["a", "b"], withArt: [])
        await #expect(throws: MusicError.self) { _ = try await ExploreReleases.search(languages: [], region: "fr", transport: t) }
        let empty = ScriptedTransport { _, _ in Data(#"{"releases":[]}"#.utf8) }
        await #expect(throws: MusicError.self) { _ = try await ExploreReleases.search(languages: [MusicLanguage(rawValue: "korean")!], region: "", transport: empty) }
    }

    @Test func aSearchWithNeitherACountryNorALanguageIsNotMadeForTheWholeWorld() async {
        let t = transport(ids: ["a"], withArt: ["a"])
        await #expect(throws: MusicError.self) { _ = try await ExploreReleases.search(languages: [], region: "", transport: t) }
        #expect(t.count == 0, "worldwide releases come from ListenBrainz, not a MusicBrainz sweep")
    }

    @Test func theSearchAsksForTheLanguageAsTheReleasesLanguage() async throws {
        let t = transport(ids: ["a"], withArt: ["a"])
        _ = try await ExploreReleases.search(languages: [MusicLanguage(rawValue: "spanish")!], region: "mx", transport: t)
        #expect(t.count(containing: "musicbrainz.org") == 1)
    }
}
