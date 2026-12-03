import Testing
import Foundation
@testable import REDDY

/// Entity integrity: the same title by another artist is another album; a title alone never links, merges or lends credits; an album chart's id reads its own songs.
struct EntityIntegrityTests {
    private func draft(_ name: String, artists: [String], year: Int? = nil) -> MusicEntityDraft {
        MusicEntityDraft(kind: .album, name: name, year: year, attrs: ["artists": artists.joined(separator: "|")])
    }

    // MARK: the reported OK Computer mismatch

    @Test func theSameTitleByAnotherArtistIsRejected() {
        let radiohead = MusicResolutionScoring.album(title: "OK Computer", artists: ["Radiohead"], year: nil, trackTitles: [], candidate: draft("OK Computer", artists: ["Lemaitre", "RebMoe"]), candidateTracks: nil)
        #expect(radiohead.blockers.contains(.creditsDisagree) && radiohead.decision == .reject, "Lemaitre and RebMoe's \"OK Computer\" is not Radiohead's")
        let same = MusicResolutionScoring.album(title: "OK Computer", artists: ["Radiohead"], year: nil, trackTitles: [], candidate: draft("OK Computer", artists: ["Radiohead"]), candidateTracks: nil)
        #expect(same.decision == .merge, "the same title and the same artist is the same album")
    }

    @Test func aTitleAloneIsNeverACandidateForAnAlbumOrARecording() {
        let titleOnlyAlbum = MusicResolutionScoring.album(title: "OK Computer", artists: [], year: nil, trackTitles: [], candidate: MusicEntityDraft(kind: .album, name: "OK Computer"), candidateTracks: nil)
        #expect(titleOnlyAlbum.decision == .reject, "no artist, no year, no tracklist: a name is not evidence")
        let song = MusicResolutionScoring.recording(title: "Creep", artists: ["Radiohead"], durationMs: nil, year: nil, hint: nil, language: nil, candidate: MusicEntityDraft(kind: .recording, name: "Creep"))
        #expect(song.decision == .reject)
        let otherArtist = MusicResolutionScoring.recording(title: "Creep", artists: ["Radiohead"], durationMs: 238_000, year: nil, hint: nil, language: nil, candidate: MusicEntityDraft(kind: .recording, name: "Creep", durationMs: 238_000, attrs: ["artists": "TLC"]))
        #expect(otherArtist.decision == .reject, "the same title and length by another artist is another song")
        // 5.3 identity audit: the original line asserted that a film keeps the older "a name alone is a probable candidate" rule. That left two films, series, works or playlists of one name linked as candidates on nothing but the name, so the rule now covers them (people and groups keep the older rule).
        for kind in [MusicEntityKind.film, .series, .work, .playlist] {
            #expect(MusicMergeRule.decide(.init(kind: kind, signals: [.init(.name, 1)])) == .reject, "a name alone is not a candidate for a \(kind)")
        }
        #expect(MusicMergeRule.decide(.init(kind: .person, signals: [.init(.name, 1)])) == .probable, "a person keeps the weaker rule: a name is never one of the two signals a merge needs")
        #expect(MusicMergeRule.decide(.init(kind: .film, sharedStrongID: true)) == .merge, "a shared catalogue id still merges a film")
    }

    @Test func aSecondIndependentSignalStillLinksTheRightAlbum() {
        let a = MusicResolutionScoring.album(title: "OK Computer", artists: ["Radiohead"], year: 1997, trackTitles: ["Airbag", "Paranoid Android"],
                                             candidate: draft("OK Computer", artists: ["Radiohead"], year: 1997), candidateTracks: ["Airbag", "Paranoid Android", "Subterranean Homesick Alien"])
        #expect(a.decision == .merge && a.blockers.isEmpty)
    }

    // MARK: stored links from the old matcher

    private func edge(_ conf: Float, status: EdgeStatus = .inferred, tombstone: Bool = false) -> MusicEdge {
        MusicEdge(subject: MusicEntityID.provisional(kind: .release, providerUID: "a"), predicate: .editionOf, object: MusicEntityID.provisional(kind: .album, providerUID: "b"), confidence: conf, status: status, tombstone: tombstone)
    }

    @Test func anEditionLinkFoundByTitleAloneIsIgnoredWhenReadingAnAlbum() {
        #expect(!MusicSoundtrackReader.acceptsEdition(edge(0.6)), "an old 0.6 \"probable\" link does not lend another album's credits or songs")
        #expect(MusicSoundtrackReader.acceptsEdition(edge(0.9)) && MusicSoundtrackReader.acceptsEdition(edge(0.5, status: .verified)))
        #expect(!MusicSoundtrackReader.acceptsEdition(edge(0.99, tombstone: true)) && !MusicSoundtrackReader.acceptsEdition(edge(0.99, status: .conflicted)))
    }

    // MARK: ListenBrainz album ids

    @Test func anAlbumChartListsTheReleaseWhoseCoverItShows() {
        let obj: [String: Any] = ["payload": ["release_groups": [[
            "artist_mbids": ["a74b1b7f"], "artist_name": "Radiohead", "caa_id": 43287476628, "caa_release_mbid": "30702389-5c67", "release_group_mbid": "b1392450-e666", "release_group_name": "OK Computer"]]]]
        let items = ExploreLiveFetcher.listenBrainz(obj, type: .albums)
        guard case .album(let a)? = items.first else { Issue.record("an album"); return }
        #expect(a.id == "30702389-5c67" && a.title == "OK Computer" && a.artists.first?.name == "Radiohead" && a.thumbnails.first?.url.contains("30702389-5c67") == true,
                "the id is a release (its songs are read from the release endpoint) and matches the cover shown")
        var noCover = obj; noCover["payload"] = ["release_groups": [["artist_name": "X", "release_group_mbid": "g1", "release_group_name": "T"]]]
        if case .album(let b)? = ExploreLiveFetcher.listenBrainz(noCover, type: .albums).first { #expect(b.id == "g1") } else { Issue.record("a group fallback") }
    }

    @Test func aReleaseGroupIdIsResolvedToItsOwnOfficialReleaseAndNeverAGuess() async throws {
        let log = ScriptedURLLog()
        let tracklist = #"{"id":"rel-2","title":"OK Computer","cover-art-archive":{"front":true},"media":[{"tracks":[{"title":"Airbag","recording":{"id":"rec-1"},"artist-credit":[{"name":"Radiohead"}],"length":284000}]}]}"#
        let groupBody = #"{"releases":[{"id":"rel-1","status":"Bootleg","date":"1997-01-01"},{"id":"rel-2","status":"Official","date":"1997-05-21"},{"id":"rel-3","status":"Official","date":"2009"}]}"#
        let http = MusicHTTP(transport: ScriptedHTTP { url in
            log.add(url.absoluteString)
            if url.path.contains("/release-group/") { return (200, Data(groupBody.utf8)) }
            if url.path.hasSuffix("/rel-2") { return (200, Data(tracklist.utf8)) }
            return (404, Data())
        })
        let page = try await ListenBrainzDiscoveryProvider(http: http).albumTracks(id: "group-id", page: nil)
        #expect(page.items.map(\.title) == ["Airbag"] && page.items.first?.artists.first?.name == "Radiohead")
        #expect(ListenBrainzDiscoveryProvider.preferredRelease(in: ["releases": [["id": "x", "status": "Official", "date": "2001"], ["id": "y", "status": "Official", "date": "1999"]]]) == "y")
        #expect(ListenBrainzDiscoveryProvider.preferredRelease(in: ["releases": []]) == nil)
    }
}
