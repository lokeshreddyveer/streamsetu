import Foundation
import Testing
@testable import REDDY

private func ref(_ id: String, _ name: String) -> MusicArtistRef { MusicArtistRef(id: id, name: name) }
private func song(_ id: String, _ title: String, artists: [MusicArtistRef] = [], album: (String, String)? = nil, provider: String = "p", duration: Int64 = 200_000) -> MusicTrack {
    MusicTrack(id: id, providerID: provider, title: title, durationMs: duration, artists: artists, album: album.map { MusicAlbumRef(id: $0.0, title: $0.1) })
}
private func play(_ t: MusicTrack, at: Double) -> PlayRecord { PlayRecord(track: t, at: Date(timeIntervalSince1970: at), playedMs: 100_000) }

struct LibraryStatsTests {
    @Test func artistsAreCountedFromIdsAndNeverFromNames() {
        let a1 = song("1", "A", artists: [ref("x", "Same Name")]), a2 = song("2", "B", artists: [ref("y", "Same Name")]), none = song("3", "C", artists: [ref("", "Same Name")])
        let m = MusicLibraryStats.Membership(favorites: ["p:1"], downloaded: [], imported: [])
        let st = MusicLibraryStats.artists(songs: [a1, a2, none], member: m, plays: [play(a1, at: 10), play(a1, at: 30)], savedAlbums: [])
        #expect(st["p:x"]?.songs == 1 && st["p:y"]?.songs == 1 && st.count == 2, "two artists with one name stay apart; a credit without an id counts for no one")
        #expect(st["p:x"]?.favorites == 1 && st["p:y"]?.favorites == 0)
        #expect(st["p:x"]?.plays == 2 && st["p:x"]?.lastPlayed == 30)
    }

    @Test func savedAlbumsCountForTheirArtistAndAreIndependentOfSongs() {
        let album = MusicAlbum(id: "al", providerID: "p", title: "T", artists: [ref("x", "X")])
        let st = MusicLibraryStats.artists(songs: [], member: .init(), plays: [], savedAlbums: [album])
        #expect(st["p:x"]?.albums == 1 && st["p:x"]?.songs == 0)
    }

    @Test func albumsCountSavedTracksPerEditionAndFlagPartialMembership() {
        let t1 = song("1", "A", album: ("e1", "Hits")), t2 = song("2", "B", album: ("e1", "Hits")), t3 = song("3", "C", album: ("e2", "Hits (Deluxe)"))
        let st = MusicLibraryStats.albums(songs: [t1, t2, t3], member: .init(favorites: ["p:1"], downloaded: ["p:3"], imported: []), plays: [])
        #expect(st["p:e1"]?.songs == 2 && st["p:e2"]?.songs == 1, "editions with a similar title are never merged")
        #expect(MusicLibraryStats.isPartial(saved: 2, total: 12) && !MusicLibraryStats.isPartial(saved: 12, total: 12) && !MusicLibraryStats.isPartial(saved: 2, total: nil) && !MusicLibraryStats.isPartial(saved: 0, total: 5))
        #expect(MusicAlbumScope.favorites.includes(stat: st["p:e1"], total: nil) && !MusicAlbumScope.favorites.includes(stat: st["p:e2"], total: nil))
        #expect(MusicAlbumScope.downloaded.includes(stat: st["p:e2"], total: nil))
        #expect(MusicAlbumScope.partial.includes(stat: st["p:e1"], total: 10))
    }

    @Test func librarySongsAreEachOnceAndExcludePodcasts() {
        var pod = song("9", "Ep"); pod.isPodcast = true
        let a = song("1", "A"), b = song("2", "B")
        let all = MusicLibraryStats.librarySongs(liked: [a, pod], downloaded: [a, b], local: [b])
        #expect(all.map(\.uid) == ["p:1", "p:2"])
    }

    @Test func artistScopesKeepFollowingFavoritesAndLibraryApart() {
        let followedOnly = MusicLibraryStat(), withSongs = MusicLibraryStat(songs: 3, favorites: 0), fav = MusicLibraryStat(songs: 1, favorites: 1)
        #expect(MusicArtistScope.following.includes(followed: true, stat: nil) && !MusicArtistScope.following.includes(followed: false, stat: fav))
        #expect(MusicArtistScope.fromLibrary.includes(followed: false, stat: withSongs) && !MusicArtistScope.fromLibrary.includes(followed: true, stat: followedOnly))
        #expect(MusicArtistScope.favorites.includes(followed: false, stat: fav) && !MusicArtistScope.favorites.includes(followed: true, stat: withSongs))
    }

    @Test func songScopesFollowMembership() {
        let t = song("1", "A"); let m = MusicLibraryStats.Membership(favorites: ["p:1"], downloaded: [], imported: ["p:1"])
        #expect(MusicSongScope.all.includes(t, member: m) && MusicSongScope.favorites.includes(t, member: m) && MusicSongScope.imported.includes(t, member: m) && !MusicSongScope.downloaded.includes(t, member: m))
    }

    @Test func alphabetGroupsByFoldedFirstLetterAndPutsTheRestUnderHash() {
        #expect(MusicAlphabet.letter("Élan") == "E" && MusicAlphabet.letter("  zed") == "Z" && MusicAlphabet.letter("7 Rings") == "#" && MusicAlphabet.letter("") == "#")
        #expect(MusicAlphabet.starts(["Abba", "Adele", "Bee", "Beck", "9"]).map { "\($0.letter)\($0.index)" } == ["A0", "B2", "#4"])
    }
}

struct LibraryPinsTests {
    @MainActor private func library() -> (MusicLibrary, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pins-\(UUID().uuidString)")
        return (MusicLibrary(directory: dir, debounce: .milliseconds(1)), dir)
    }

    @Test @MainActor func pinsAreTheirOwnListAndNeverFollowSaveOrLike() {
        let (lib, dir) = library(); defer { try? FileManager.default.removeItem(at: dir) }
        let artist = MusicArtist(id: "x", providerID: "p", name: "X")
        lib.togglePin(.artist, artist.uid)
        #expect(lib.isPinned(.artist, artist.uid) && !lib.isFollowing(artist) && lib.liked.isEmpty && lib.savedAlbums.isEmpty)
        lib.toggleFollow(artist); lib.toggleFollow(artist)                       // follow then unfollow
        #expect(lib.isPinned(.artist, artist.uid), "unfollowing does not unpin")
        lib.togglePin(.artist, artist.uid)
        #expect(!lib.isPinned(.artist, artist.uid))
    }

    @Test @MainActor func pinsKeepTheirOrderAfterMovingAndSurviveARestart() {
        let (lib, dir) = library(); defer { try? FileManager.default.removeItem(at: dir) }
        lib.togglePin(.album, "a"); lib.togglePin(.artist, "b"); lib.togglePin(.playlist, "c")
        lib.movePins(from: IndexSet(integer: 2), to: 0)
        #expect(lib.pins == ["playlist|c", "album|a", "artist|b"])
        lib.flush()
        let again = MusicLibrary(directory: dir, debounce: .milliseconds(1))
        #expect(again.pins == lib.pins)
    }

    @Test func pinnedItemsListInPinOrderAndSkipMissingOnes() {
        let items = ["a", "b", "c"]
        let out = MusicLibraryPins.pinned(items, kind: .album, pins: ["album|c", "artist|b", "album|zzz", "album|a"], key: { $0 })
        #expect(out == ["c", "a"])
        #expect(MusicLibraryPins.split("album|x|y")?.key == "x|y" && MusicLibraryPins.split("bogus|x") == nil)
    }
}

struct LibraryOverviewTests {
    @Test func onlySectionsWithContentAppearInOrder() {
        #expect(MusicLibraryOverviewSection.visible(.init()).isEmpty)
        let c = MusicLibraryOverviewSection.Counts(pinned: 1, saved: 5, favoriteSongs: 3, savedAlbums: 0, playlists: 2, downloaded: 0, imported: 4)
        #expect(MusicLibraryOverviewSection.visible(c) == [.pinned, .recentlySaved, .favoriteSongs, .playlists, .imported])
    }
    @Test func showAllOpensTheMatchingTabAndScope() {
        #expect(MusicLibraryOverviewSection.downloaded.tab == .songs && MusicLibraryOverviewSection.downloaded.scope == "downloaded")
        #expect(MusicLibraryOverviewSection.favoriteArtists.tab == .artists && MusicLibraryOverviewSection.favoriteArtists.scope == "favorites")
        #expect(MusicLibraryOverviewSection.pinned.tab == nil)
        #expect(MusicLibraryTab.contentTypes == [.overview, .artists, .albums, .songs, .playlists])
    }
    @Test func scopeIsPartOfAFilterAndSurvivesEncoding() throws {
        var f = MusicLibraryFilterState(); #expect(!f.isActive)
        f.scope = "downloaded"; #expect(f.isActive)
        let back = try JSONDecoder().decode(MusicLibraryFilterState.self, from: JSONEncoder().encode(f))
        #expect(back == f)
        let old = try JSONDecoder().decode(MusicLibraryFilterState.self, from: Data(#"{"query":"x"}"#.utf8))
        #expect(old.scope == nil && old.query == "x", "filters saved before scopes still load")
    }
}

struct LibraryEngineSortTests {
    @Test func artistAndAlbumSortsUseSavedCountsPlaysAndTrackCounts() {
        let a = MusicLibraryEngine.artistEntry(MusicArtist(id: "1", providerID: "p", name: "A"), stat: MusicLibraryStat(songs: 1, albums: 3, plays: 9, lastPlayed: 5))
        let b = MusicLibraryEngine.artistEntry(MusicArtist(id: "2", providerID: "p", name: "B"), stat: MusicLibraryStat(songs: 4, albums: 1, plays: 2, lastPlayed: 50))
        let c = MusicLibraryEngine.artistEntry(MusicArtist(id: "3", providerID: "p", name: "C"), stat: nil)
        let e = [a, b, c]
        #expect(MusicLibraryEngine.order(e, sort: .savedSongs) == [1, 0, 2])
        #expect(MusicLibraryEngine.order(e, sort: .savedAlbums) == [0, 1, 2])
        #expect(MusicLibraryEngine.order(e, sort: .mostPlayed) == [0, 1, 2])
        #expect(MusicLibraryEngine.order(e, sort: .recentlyPlayed) == [1, 0, 2])
        let x = MusicLibraryEngine.albumEntry(MusicAlbum(id: "1", providerID: "p", title: "X", totalTracks: 5)), y = MusicLibraryEngine.albumEntry(MusicAlbum(id: "2", providerID: "p", title: "Y", totalTracks: 12))
        #expect(MusicLibraryEngine.order([x, y], sort: .trackCount) == [1, 0])
        #expect(MusicLibraryTab.artists.sorts.contains(.savedSongs) && MusicLibraryTab.albums.sorts.contains(.trackCount) && MusicLibraryTab.albums.sorts.contains(.mostPlayed))
    }
}

struct SongRowsTests {
    @Test func formatBitrateAndDiscTrackComeOnlyFromRealData() {
        #expect(MusicSongRows.format(fileName: "a.m4a") == "M4A" && MusicSongRows.format(fileName: nil) == "" && MusicSongRows.format(fileName: "noext") == "")
        #expect(MusicSongRows.bitrate(bytes: 4_000_000, durationMs: 200_000) == 160 && MusicSongRows.bitrate(bytes: 0, durationMs: 1) == nil && MusicSongRows.bitrate(bytes: 5, durationMs: 0) == nil)
        var t = song("1", "A"); #expect(MusicSongRows.discTrack(t) == "")
        t.trackNumber = 3; #expect(MusicSongRows.discTrack(t) == "3")
        t.discNumber = 2; #expect(MusicSongRows.discTrack(t) == "2-3")
    }

    @Test func rowsCarryDownloadAndPlayFacts() {
        let a = song("1", "A", duration: 100_000), b = song("2", "B")
        let rows = MusicSongRows.rows([a, b], added: { _ in nil }, last: ["p:1": 100], counts: ["p:1": 4], downloads: ["p:1": ("x.mp3", 1_000_000)], imported: ["p:2"])
        #expect(rows[0].plays == 4 && rows[0].downloaded && rows[0].format == "MP3" && rows[0].bitrate == 80 && rows[0].lastPlayed == Date(timeIntervalSince1970: 100))
        #expect(!rows[1].downloaded && rows[1].imported && rows[1].bitrate == nil && rows[1].plays == 0)
    }
}

struct AlbumSavedFilterTests {
    @Test func savedFilterKeepsOnlyTheSongsTheLibraryHolds() {
        let items = (1...4).map { MusicAlbumTrackItem(id: "t\($0)", title: "S\($0)", artistLine: "", disc: nil, number: $0, durationMs: 1, isPlayable: true) }
        let out = MusicAlbumTrackView.view(items, query: "", sort: .releaseOrder, filter: .saved, liked: [], played: [], saved: ["t2", "t4"])
        #expect(out.map(\.id) == ["t2", "t4"])
        #expect(MusicAlbumTrackView.view(items, query: "", sort: .releaseOrder, filter: .all, liked: [], played: []).count == 4)
    }
}

struct ArtistLibraryTests {
    @Test func theArtistSectionMatchesOnProviderIdAndHoldsOnlyWhatWasSaved() {
        let artist = MusicArtist(id: "x", providerID: "p", name: "Same")
        let mine = song("1", "A", artists: [ref("x", "Same")]), other = song("2", "B", artists: [ref("y", "Same")])
        let album = MusicAlbum(id: "al", providerID: "p", title: "T", artists: [ref("x", "Same")])
        let h = MusicArtistLibrary.make(artist: artist, songs: [mine, other], savedAlbums: [album], followed: false, favoriteUIDs: ["p:1"])
        #expect(h.songs.map(\.uid) == ["p:1"] && h.albums.count == 1 && h.favorites == 1 && !h.isEmpty)
        #expect(MusicArtistLibrary.make(artist: artist, songs: [other], savedAlbums: [], followed: false, favoriteUIDs: []).isEmpty)
    }
}

struct LibraryScaleTests {
    private func ms(_ block: () -> Void) -> Double {
        let c = ContinuousClock(); let d = c.measure(block)
        return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    @Test func statsSortsAndRowsStayFastAtTenThousandSongs() {
        let b = MusicLibraryFixture.backup(songs: 10_000, plays: 30_000)
        let member = MusicLibraryStats.Membership(favorites: Set(b.liked.map(\.uid)), downloaded: [], imported: [])
        var artists: [String: MusicLibraryStat] = [:], albums: [String: MusicLibraryStat] = [:]
        let tStats = ms { artists = MusicLibraryStats.artists(songs: b.liked, member: member, plays: b.history, savedAlbums: b.savedAlbums); albums = MusicLibraryStats.albums(songs: b.liked, member: member, plays: b.history) }
        var derived = MusicLibraryDerived.artists(followed: b.followedArtists, songs: b.liked)
        let tDerive = ms { derived = MusicLibraryDerived.artists(followed: b.followedArtists, songs: b.liked) }
        let entries = derived.artists.map { MusicLibraryEngine.artistEntry($0, stat: artists[$0.uid]) }
        let tSort = ms { for s in [MusicLibrarySort.title, .recentlyPlayed, .mostPlayed, .savedSongs, .savedAlbums] { _ = MusicLibraryEngine.order(entries, sort: s) } }
        var rows: [MusicSongRow] = []
        let tRows = ms { rows = MusicSongRows.rows(b.liked, added: { _ in nil }, last: MusicLibraryEngine.lastPlayed(b.history), counts: MusicLibraryEngine.playCounts(b.history), downloads: [:], imported: []) }
        var groups: [(heading: MusicRecentPlays.Heading, start: Int)] = []
        let tRecent = ms {
            let plays = MusicRecentPlays.filtered(b.history, period: .last90, query: "", now: Date())
            let timeline = MusicRecentPlays.timeline(plays, order: .newest)
            groups = MusicRecentPlays.groups(dates: timeline.map(\.at), now: Date())
            _ = MusicRecentPlays.unique(plays, kind: .songs, order: .mostPlayed); _ = MusicRecentPlays.unique(plays, kind: .artists, order: .newest)
        }
        print("LIBRARY-PERF 10k songs / 30k plays: stats \(Int(tStats)) ms, derive \(Int(tDerive)) ms, 5 sorts \(Int(tSort)) ms, song rows \(Int(tRows)) ms, recent-played (90 days: filter, timeline, groups, unique songs and artists) \(Int(tRecent)) ms")
        #expect(artists.count == 1000 && albums.count == 2000 && rows.count == 10_000 && !groups.isEmpty)
        #expect(artists["fixture:a1"]?.songs == 10 && artists["fixture:a2"]?.songs == 10 && artists["fixture:a1"] != artists["fixture:a2"], "two artists called Echo are two artists")
        #expect(tStats < 1500 && tDerive < 1500 && tSort < 1000 && tRows < 1500 && tRecent < 2000)
    }
}

/// Identity: the graph's verified equivalence joins one artist saved through two providers; a shared name never does; imported recordings count for the artist.
@Suite(.serialized) struct LibraryIdentityTests {
    private func clean() { MusicLibraryIdentity.shared.reset() }

    @Test func verifiedEquivalentArtistsCountOnce() {
        clean(); defer { clean() }
        MusicLibraryIdentity.shared.set(["idA:7": "person:ABC", "idB:99": "person:ABC"])
        let followed = [MusicArtist(id: "7", providerID: "idA", name: "Mira")]
        let songs = [song("1", "One", artists: [ref("99", "Mira")], provider: "idB")]
        let d = MusicLibraryDerived.artists(followed: followed, songs: songs)
        #expect(d.artists.count == 1)
        let stats = MusicLibraryStats.artists(songs: songs, member: .init(favorites: ["idB:1"]), plays: [], savedAlbums: [])
        #expect(stats[MusicLibraryIdentity.shared.canonical("idA:7")]?.songs == 1)
    }

    @Test func sameNameDifferentIdsStaySeparate() {
        clean(); defer { clean() }
        let songs = [song("1", "One", artists: [ref("1", "Echo")]), song("2", "Two", artists: [ref("2", "Echo")])]
        let d = MusicLibraryDerived.artists(followed: [], songs: songs)
        #expect(d.artists.count == 2)
    }

    @Test func distinctAlbumEditionsStayDistinct() {
        clean(); defer { clean() }
        let a = MusicAlbum(id: "1", providerID: "p", title: "Night", artists: [ref("1", "X")])
        let b = MusicAlbum(id: "2", providerID: "p", title: "Night (Deluxe)", artists: [ref("1", "X")])
        #expect(MusicLibraryDerived.albums(saved: [a, b], songs: []).albums.count == 2)
    }

    @Test func importedRecordingsBelongToTheArtist() {
        clean(); defer { clean() }
        let artist = MusicArtist(id: "5", providerID: "local", name: "Ravi")
        let imported = song("f1", "File Song", artists: [ref("5", "Ravi")], provider: "local")
        let lib = MusicArtistLibrary.make(artist: artist, songs: MusicLibraryStats.librarySongs(liked: [], downloaded: [], local: [imported]), savedAlbums: [], followed: false, favoriteUIDs: [])
        #expect(lib.songs.map(\.uid) == ["local:f1"])
        #expect(!lib.isEmpty)
    }

    @Test func canonicalArtistKeyJoinsProviderIDs() {
        clean(); defer { clean() }
        MusicLibraryIdentity.shared.set(["a:1": "person:Z", "b:2": "person:Z"])
        let artist = MusicArtist(id: "1", providerID: "a", name: "Q")
        let theirSong = song("s", "S", artists: [ref("2", "Q")], provider: "b")
        let lib = MusicArtistLibrary.make(artist: artist, songs: [theirSong], savedAlbums: [], followed: false, favoriteUIDs: [])
        #expect(lib.songs.count == 1)
    }
}
