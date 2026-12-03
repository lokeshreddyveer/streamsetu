import Foundation

// Spotify's own editorial playlists, read through the public embed pages the app already reads (no key, no account). Each id below was opened on its embed page in November 2026 and its owner line said Spotify;
// the name, cover and songs shown come from the page, never from this table. The table only says what kind of list each is (the kind is Spotify's own naming: "Workout", "All Out 80s"), so a list that is later
// removed or renamed simply drops out when the page no longer answers or no longer says Spotify. Data file, exempt from the literal guard by name like the chart and language tables.

enum ExploreSpotifyEditorial {
    enum Kind: String, CaseIterable, Sendable { case newAndHot, genre, mood, activity, era, classical, independent }

    /// `topic` is the genre, mood, activity or decade the list is about, in Spotify's own naming of it; `decade` is the first year of a decade list.
    struct Entry: Sendable { let id: String; let kind: Kind; var topic: String? = nil; var decade: Int? = nil }

    static let entries: [Entry] = [
        .init(id: "37i9dQZF1DX4JAvHpjipBk", kind: .newAndHot), .init(id: "37i9dQZF1DXcBWIGoYBM5M", kind: .newAndHot), .init(id: "37i9dQZF1DWUa8ZRTfalHk", kind: .newAndHot),
        .init(id: "37i9dQZF1DXbYM3nMM0oPk", kind: .newAndHot), .init(id: "37i9dQZF1DX2L0iB23Enbq", kind: .newAndHot), .init(id: "37i9dQZF1DX1gRalH1mWrP", kind: .newAndHot),
        .init(id: "37i9dQZF1DWXRqgorJj26U", kind: .genre, topic: "Rock"), .init(id: "37i9dQZF1DWTcqUzwhNmKv", kind: .genre, topic: "Metal"), .init(id: "37i9dQZF1DXcF6B6QPhFDv", kind: .genre, topic: "Metal"),
        .init(id: "37i9dQZF1DX10zKzsJ2jva", kind: .genre, topic: "Latin"), .init(id: "37i9dQZF1DX1lVhptIYRda", kind: .genre, topic: "Country"), .init(id: "37i9dQZF1DX9tPFwDMOaN1", kind: .genre, topic: "K-pop"),
        .init(id: "37i9dQZF1DX4SBhb3fqCJd", kind: .genre, topic: "R&B"), .init(id: "37i9dQZF1DX6GwdWRQMQpq", kind: .genre, topic: "Hip-hop"),
        .init(id: "37i9dQZF1DX889U0CL85jj", kind: .mood, topic: "Chill"), .init(id: "37i9dQZF1DWWQRwui0ExPn", kind: .mood, topic: "Chill"), .init(id: "37i9dQZF1DX3rxVfibe1L0", kind: .mood, topic: "Feel good"),
        .init(id: "37i9dQZF1DX4sWSpwq3LiO", kind: .mood, topic: "Calm"), .init(id: "37i9dQZF1DWZeKCadgRdKQ", kind: .mood, topic: "Focus"), .init(id: "37i9dQZF1DWZd79rJ6a7lp", kind: .mood, topic: "Sleep"),
        .init(id: "37i9dQZF1DX70RN3TfWWJh", kind: .activity, topic: "Workout"), .init(id: "37i9dQZF1DX76Wlfdnj7AP", kind: .activity, topic: "Workout"),
        .init(id: "37i9dQZF1DWTJ7xPn4vNaz", kind: .era, decade: 1970), .init(id: "37i9dQZF1DX4UtSsGT1Sbe", kind: .era, decade: 1980), .init(id: "37i9dQZF1DXbTxeAdrVG2l", kind: .era, decade: 1990),
        .init(id: "37i9dQZF1DX4o1oenSJRJd", kind: .era, decade: 2000),
        .init(id: "37i9dQZF1DWWEJlAGA9gs0", kind: .classical, topic: "Classical"), .init(id: "37i9dQZF1DXbITWG1ZJKYt", kind: .classical, topic: "Jazz"),
        .init(id: "37i9dQZF1DWWjGdmeTyeJ6", kind: .independent),
        // Added 2026-11-29, each opened on its embed page first (owner Spotify, songs present); the name in the comment is what the page said.
        .init(id: "37i9dQZF1DX0XUsuxWHRQd", kind: .genre, topic: "Hip-hop"), .init(id: "37i9dQZF1DWY4xHQp97fN6", kind: .genre, topic: "Hip-hop"), .init(id: "37i9dQZF1DX186v583rmzp", kind: .genre, topic: "Hip-hop"),   // RapCaviar, Get Turnt, I Love My '90s Hip-Hop
        .init(id: "37i9dQZF1DX4dyzvuaRJ0n", kind: .genre, topic: "Dance"), .init(id: "37i9dQZF1DX8tZsk68tuDw", kind: .genre, topic: "Dance"), .init(id: "37i9dQZF1DX7ZUug1ANKRP", kind: .genre, topic: "EDM"),   // mint, Dance Rising, Main Stage
        .init(id: "37i9dQZF1DX2Nc3B70tvx0", kind: .genre, topic: "Indie"), .init(id: "37i9dQZF1DX2sUQwD7tbmL", kind: .genre, topic: "Indie"),   // Indie's Top 50, Feel-Good Indie Rock
        .init(id: "37i9dQZF1DX0SM0LYsmbMT", kind: .classical, topic: "Jazz"), .init(id: "37i9dQZF1DWVqfgj8NZEp1", kind: .classical, topic: "Jazz"),   // Jazz Vibes, Coffee Table Jazz
        .init(id: "37i9dQZF1DXbSbnqxMTGx9", kind: .genre, topic: "Reggae"), .init(id: "37i9dQZF1DWTwnEm1IYyoj", kind: .genre, topic: "Pop"), .init(id: "37i9dQZF1DX2TRYkJECvfC", kind: .genre, topic: "House"),   // Reggae Classics, Soft Pop Hits, Deep House Relax
        .init(id: "37i9dQZF1DX2UgsUIg75Vg", kind: .genre, topic: "R&B"), .init(id: "37i9dQZF1DX9wa6XirBPv8", kind: .genre, topic: "Emo"), .init(id: "37i9dQZF1DWWOaP4H0w5b0", kind: .genre, topic: "Metal"),   // Chilled R&B, Emo Forever, Metal Essentials
        .init(id: "37i9dQZF1DX8FwnYE6PRvL", kind: .genre, topic: "Rock"), .init(id: "37i9dQZF1DX3Ogo9pFvBkY", kind: .genre, topic: "Ambient"), .init(id: "37i9dQZF1DXdLEN7aqioXM", kind: .genre, topic: "Synthwave"),   // Rock Party, Ambient Relaxation, Retrowave // Outrun
        .init(id: "37i9dQZF1DX7qK8ma5wgG1", kind: .mood, topic: "Sad"), .init(id: "37i9dQZF1DXdPec7aLTmlC", kind: .mood, topic: "Happy"), .init(id: "37i9dQZF1DXbvABJXBIyiY", kind: .mood, topic: "Rainy day"),   // Sad Songs, Happy Hits!, Rainy Day
        .init(id: "37i9dQZF1DX0UrRvztWcAU", kind: .mood, topic: "Happy"), .init(id: "37i9dQZF1DWYBO1MoTDhZI", kind: .mood, topic: "Happy"), .init(id: "37i9dQZF1DXbcPC6Vvqudd", kind: .mood, topic: "Rainy day"),   // Wake Up Happy, Good Vibes, Night Rain
        .init(id: "37i9dQZF1DX50QitC6Oqtn", kind: .mood, topic: "Love"), .init(id: "37i9dQZF1DX4fpCWaHOned", kind: .mood, topic: "Confident"), .init(id: "37i9dQZF1DXaImRpG7HXqp", kind: .mood, topic: "Calm"),   // Love Pop, Confidence Boost, Calming Acoustic
        .init(id: "37i9dQZF1DX1s9knjP51Oa", kind: .mood, topic: "Calm"), .init(id: "37i9dQZF1DX6VdMW310YC7", kind: .mood, topic: "Chill"), .init(id: "37i9dQZF1DX2yvmlOdMYzV", kind: .mood, topic: "Chill"),   // calm vibes, Chill Tracks, Lowkey
        .init(id: "37i9dQZF1DXdxcBWuJkbcy", kind: .activity, topic: "Workout"), .init(id: "37i9dQZF1DX8NTLI2TtZa6", kind: .activity, topic: "Study"), .init(id: "37i9dQZF1DXaXB8fQg7xif", kind: .activity, topic: "Party"),   // Gym Hits, Intense Studying, Dance Party
        .init(id: "37i9dQZF1DX4xuWVBs4FgJ", kind: .activity, topic: "Dinner"), .init(id: "37i9dQZF1DWTyiBJ6yEqeu", kind: .activity, topic: "Gaming"), .init(id: "37i9dQZF1DX5trt9i14X7j", kind: .activity, topic: "Coding"),   // Dinner with Friends, Top Gaming Tracks, Coding Mode
        .init(id: "37i9dQZF1DWWMOmoXKqHTD", kind: .activity, topic: "Road trip"),   // Songs to Sing in the Car
        .init(id: "37i9dQZF1DWSV3Tk4GO2fq", kind: .era, decade: 1950), .init(id: "37i9dQZF1DXaKIA8E7WcJj", kind: .era, decade: 1960), .init(id: "37i9dQZF1DX5Ejj0EkURtP", kind: .era, decade: 2010),   // All Out 50s, 60s, 2010s
        .init(id: "37i9dQZF1DWXJfnUiYjUKT", kind: .newAndHot),   // New Music Friday
    ]
}

extension ExploreLiveCollectionLoader {
    /// One collection per kind of Spotify list that answered: its playlists, read from their embed pages eight at a time. Only a list whose owner line says Spotify counts.
    func spotifyEditorialCollections() async -> [ExploreCollection] {
        guard registry.capability(ExploreCapabilityRegistry.spotifyEmbedID) != nil else { return [] }
        let client = SpotifyEmbedClient(http: http), when = now()
        var found: [(ExploreSpotifyEditorial.Entry, MusicPlaylist)] = []
        let entries = ExploreSpotifyEditorial.entries
        for batch in stride(from: 0, to: entries.count, by: 8) {
            let part = Array(entries[batch..<min(batch + 8, entries.count)])
            let got: [(ExploreSpotifyEditorial.Entry, MusicPlaylist)] = await withTaskGroup(of: (ExploreSpotifyEditorial.Entry, MusicPlaylist)?.self) { group in
                for e in part {
                    group.addTask {
                        guard let ent = try? await client.entity(SpotifyLink(kind: .playlist, id: e.id)), MusicSpotifyEditorial.isEditorial(owner: ent.subtitle), !ent.rows.isEmpty else { return nil }
                        var p = ent.playlistModel; p.providerID = ExploreCapabilityRegistry.spotifyRegistryID
                        return (e, p)
                    }
                }
                var out: [(ExploreSpotifyEditorial.Entry, MusicPlaylist)] = []
                for await r in group { if let r { out.append(r) } }
                return out
            }
            // keep the table's order inside a batch
            found += part.compactMap { e in got.first { $0.1.id == e.id }.map { (e, $0.1) } }
        }
        func group(_ kind: ExploreSpotifyEditorial.Kind, _ title: String, _ summary: String, _ category: ExploreCollectionCategory, shelf: ExploreCollectionShelf, also: [ExploreCollectionShelf] = []) -> ExploreCollection? {
            let lists = found.filter { $0.0.kind == kind }.map { MusicBrowseItem.playlist($0.1) }
            guard let art = Self.firstArt(lists) else { return nil }
            var c = Self.playlistCollection(key: "spotify-" + kind.rawValue, title: title, summary: summary, category: category, evidence: .providerEditorial, provider: ExploreCapabilityRegistry.spotifyEmbedID, providerName: "Spotify", art: art, inline: lists, retrieved: when)
            c.shelf = shelf; c.alsoIn = also
            return c
        }
        // one collection per genre, mood, activity or decade: the lists Spotify made for it, on that category's own page (no shelf lists them, so no playlist is shown under another heading)
        var topics: [String: (tag: ExploreCategoryTag, lists: [MusicPlaylist])] = [:], order: [String] = []
        for (entry, p) in found where entry.kind != .newAndHot && entry.kind != .independent {
            let tag: ExploreCategoryTag
            switch entry.kind {
            case .era: guard let d = entry.decade else { continue }; tag = ExploreCategoryTag(decade: d)
            case .genre, .classical: guard let t = entry.topic else { continue }; tag = ExploreCategoryTag(kind: .genre, name: t)
            case .mood: guard let t = entry.topic else { continue }; tag = ExploreCategoryTag(kind: .mood, name: t)
            case .activity: guard let t = entry.topic else { continue }; tag = ExploreCategoryTag(kind: .activity, name: t)
            default: continue
            }
            let k = tag.kind.rawValue + "|" + tag.key
            if topics[k] == nil { topics[k] = (tag, []); order.append(k) }
            topics[k]?.lists.append(p)
        }
        let perTopic: [ExploreCollection] = order.compactMap { k in
            guard let t = topics[k], let art = Self.firstArt(t.lists.map { MusicBrowseItem.playlist($0) }) else { return nil }
            var c = Self.playlistCollection(key: "spotify-topic-" + k, title: t.tag.name, summary: Localized.string("Playlists the editors made for this."), category: .editorial, evidence: .providerEditorial,
                                            provider: ExploreCapabilityRegistry.spotifyEmbedID, providerName: "Spotify", art: art, inline: t.lists.map { .playlist($0) }, retrieved: when)
            c.shelf = .category; c.tags = [t.tag]
            return c
        }
        return [group(.newAndHot, Localized.string("New and hot"), Localized.string("Playlists the editors keep current."), .editorial, shelf: .playlists, also: [.newReleases]),
                group(.independent, Localized.string("Fresh and independent finds"), Localized.string("Playlists for music from newer and smaller artists."), .independent, shelf: .independent, also: [.playlists])].compactMap { $0 } + perTopic
    }
}
