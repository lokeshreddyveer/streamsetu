import Foundation

// The release collections (Section 1.4): collections of new and upcoming releases made from a source's own list of releases, each by one criterion (a date window, a kind, a genre, a source's popularity), so no two
// are the same list. Pure: the list and the time are passed in.

enum ExploreReleaseCollections {
    static let provider = ListenBrainzDiscoveryProvider.id

    /// Newest first, then the most listened.
    static func newestFirst(_ list: [ExploreRelease]) -> [ExploreRelease] {
        list.enumerated().sorted { a, b in a.element.date != b.element.date ? a.element.date > b.element.date : (a.element.listens != b.element.listens ? a.element.listens > b.element.listens : a.offset < b.offset) }.map(\.element)
    }
    /// Soonest first for announced releases.
    static func soonestFirst(_ list: [ExploreRelease]) -> [ExploreRelease] {
        list.enumerated().sorted { a, b in a.element.date != b.element.date ? a.element.date < b.element.date : (a.element.listens != b.element.listens ? a.element.listens > b.element.listens : a.offset < b.offset) }.map(\.element)
    }

    private static func make(_ kind: String, _ key: String, _ title: String, _ summary: String, _ category: ExploreCollectionCategory, _ list: [ExploreRelease], evidence: ExploreCollectionEvidence = .releaseFeed,
                             type: String? = nil, window: String? = nil, genre: String? = nil, upcoming: Bool = false, retrieved: Date) -> ExploreCollection? {
        let ordered = upcoming ? soonestFirst(list) : newestFirst(list)
        // the cover of the most listened release with one: a release just listed may not have had its pictures made yet, one that listeners already play has
        guard let first = ordered.filter({ $0.coverURL != nil }).max(by: { $0.listens < $1.listens }) else { return nil }
        let items = ordered.filter { $0.coverURL != nil }.map { MusicBrowseItem.album($0.album) }
        return ExploreCollection(id: ExploreCollectionID(provider: provider, kind: kind, key: key), title: title, summary: summary, category: category, providerID: provider, providerName: "ListenBrainz", artworkURL: first.coverURL,
                                 contentTypes: [.albums], itemCount: items.count, updatedAt: nil, retrievedAt: retrieved, languageRaw: nil, externalURL: nil, shelf: .newReleases, evidence: evidence, isRanked: false,
                                 inlineItems: items, releaseType: type, dateWindow: window, genreName: genre)
    }

    /// Every collection the lists support. A collection with nothing (or nothing with a cover) is not made. `popular` are the names of artists a popularity list names.
    static func build(past: [ExploreRelease], future: [ExploreRelease], popular: Set<String>, now: Date, retrieved: Date) -> [ExploreCollection] {
        let p = ExploreReleaseFeed.deduplicated(past), f = ExploreReleaseFeed.deduplicated(future)
        var out: [ExploreCollection?] = []
        let today = p.filter { ExploreReleaseFeed.inWindow($0, .today, now: now) }, week = p.filter { ExploreReleaseFeed.inWindow($0, .week, now: now) }
        out.append(make("new", "today", Localized.string("Released today"), Localized.string("Releases dated today."), .releasedByDate, today, window: "today", retrieved: retrieved))
        out.append(make("new", "week", Localized.string("Released this week"), Localized.string("Releases dated in the last seven days."), .releasedByDate, week, window: "week", retrieved: retrieved))
        // by kind
        out.append(make("new", "albums", Localized.string("New studio albums"), Localized.string("Albums of one artist's own songs, with no other type."), .newAlbums, ExploreReleaseFeed.studioAlbums(p), type: "album", retrieved: retrieved))
        out.append(make("new", "singles", Localized.string("New singles"), Localized.string("Releases the source types as singles."), .newSingles, p.filter { $0.type == .single }, type: "single", retrieved: retrieved))
        out.append(make("new", "eps", Localized.string("New EPs"), Localized.string("Releases the source types as EPs."), .newEPs, p.filter { $0.type == .ep }, type: "ep", retrieved: retrieved))
        out.append(make("new", "compilations", Localized.string("New compilation albums"), Localized.string("Albums the source types as compilations."), .newAlbums, ExploreReleaseFeed.bySecondary(p, "compilation"), type: "album", retrieved: retrieved))
        out.append(make("new", "live", Localized.string("New live albums"), Localized.string("Albums the source types as live recordings."), .newAlbums, ExploreReleaseFeed.bySecondary(p, "live"), type: "album", retrieved: retrieved))
        out.append(make("new", "soundtracks", Localized.string("New soundtrack albums"), Localized.string("Releases the source types as soundtracks."), .newSoundtracks, ExploreReleaseFeed.bySecondary(p, "soundtrack"), type: "album", retrieved: retrieved))
        out.append(make("new", "editions", Localized.string("Remastered, deluxe and reissued editions"), Localized.string("New listings whose own title names an edition. The source does not say which releases are reissues."), .reissues, p.filter { $0.edition != nil },
                        evidence: .titleNamedEdition, retrieved: retrieved))
        // announced
        let windows: [(String, String, ExploreReleaseFeed.FutureWindow, String)] = [("coming-week", Localized.string("Coming this week"), .thisWeek, "coming-week"), ("coming-next-week", Localized.string("Coming next week"), .nextWeek, "coming-next-week"),
                                                                                      ("coming-month", Localized.string("Coming this month"), .thisMonth, "coming-month"), ("coming-next-month", Localized.string("Coming next month"), .nextMonth, "coming-next-month"),
                                                                                      ("coming-later", Localized.string("Announced for later"), .later, "coming-later")]
        for (key, title, w, window) in windows {
            out.append(make("upcoming", key, title, Localized.string("Releases the source lists with a future date."), .upcoming, f.filter { ExploreReleaseFeed.inFuture($0, w, now: now) }, window: window, upcoming: true, retrieved: retrieved))
        }
        for (key, title, type, list) in [("albums", Localized.string("Upcoming albums"), "album", f.filter { $0.type == .album && $0.secondaryType == nil }), ("singles", Localized.string("Upcoming singles"), "single", f.filter { $0.type == .single }),
                                         ("eps", Localized.string("Upcoming EPs"), "ep", f.filter { $0.type == .ep })] {
            out.append(make("upcoming", "type-" + key, title, Localized.string("Releases the source lists with a future date."), .upcoming, list, type: type, upcoming: true, retrieved: retrieved))
        }
        out.append(make("upcoming", "type-soundtracks", Localized.string("Upcoming soundtracks"), Localized.string("Releases the source lists with a future date."), .upcoming, ExploreReleaseFeed.bySecondary(f, "soundtrack"), upcoming: true, retrieved: retrieved))
        // by genre: the tags of the list itself
        for tag in ExploreReleaseFeed.genres(p, minimum: 6, limit: 12) {
            out.append(make("new-genre", tag, Localized.string("New in %@", tag.capitalized), Localized.string("Recent releases the source tags %@.", tag), .genres, p.filter { $0.tags.contains(tag) }, genre: tag.capitalized, retrieved: retrieved))
        }
        // from artists a popularity list names (derived: an artist on that list, not a statement about the release)
        if !popular.isEmpty {
            out.append(make("new", "popular-artists", Localized.string("New releases from popular artists"), Localized.string("Recent releases by artists on a popularity chart."), .fromArtists,
                            p.filter { popular.contains($0.artist.lowercased()) }, evidence: .derivedFromChart, retrieved: retrieved))
        }
        return out.compactMap { $0 }
    }
}
