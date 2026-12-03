import SwiftUI

// Discover's shared contracts (Section 1.1). Discover is a registry of sections: each has a stable id, a content type, one Show All destination and a rule for when it is available. The page, the customize list
// and the saved order are all built from this one registry, so a later section is added by registering it, not by changing the page.

/// What a shelf holds. Each kind is drawn with the app's own component for it (song rows, album and artist cards, chart and category cards).
enum DiscoveryContentType: String, CaseIterable, Sendable {
    case songs, albums, artists, playlists, charts, countries, languages, genres, moods, activities, eras, cultures, collections
}

/// The context a section's content belongs to. Discover is worldwide: it has no country and no language. A section whose destination needs a place or a language carries it in that destination, never in Discover.
enum DiscoveryContext: String, Sendable { case worldwide }

/// Where a section is in its life. Each section has its own: one section failing does not touch another.
enum DiscoverSectionState: String, Sendable, Equatable {
    case idle          // not asked yet
    case loading       // asked, nothing to show yet
    case content       // the answer is here
    case partial       // some of the answer is shown while the rest is still coming or being re-checked
    case empty         // the sources answered and have nothing for this
    case unavailable   // no source that is on can fill it
    case failed        // the sources could not be reached
}

/// Where Show All, and a tap on a card of a section, goes. There is one implementation of each destination: Browse, Charts, Worldwide and Discover all open the same one through `ExploreModel.navigate`.
enum ExploreDestination: Hashable, Sendable {
    /// A page above the current screen (a directory, a language, a genre, New releases, Trending, Community, Independent).
    case route(ExploreRoute)
    /// Charts, the global kind, for one content type.
    case globalCharts(ExploreChartType)
    /// Charts, the country kind, for one country.
    case countryCharts(String)
    /// A language's page (the same page Browse → Languages opens; no country).
    case language(String)
    /// Another Explore screen (until that screen's own directory exists).
    case tab(ExploreTab)
    /// The directory of country charts. Its page is completed in section 2.4; until then it opens Charts in its country kind.
    case countryChartsDirectory
    /// Soundtracks and scores (the existing collection page; completed in section 1.16).
    case soundtracks
    /// The directory of one shelf's collections, on one facet (`ExploreCollectionFacet.key`).
    case collectionDirectory(ExploreCollectionShelf, String)
    /// One collection's page, by its stable id (`ExploreCollectionID.raw`). The one destination every screen opens a collection with.
    case collection(String)
}

/// One Discover section.
struct DiscoverSectionDescriptor: Identifiable, Sendable {
    /// Stable for ever: it is what the saved order and the hidden set are stored under.
    let id: String
    let title: String
    let contentType: DiscoveryContentType
    /// What Show All opens. Nil for a section that has none yet.
    let destination: ExploreDestination?
    /// The place in the default order.
    let defaultOrder: Int
    /// Whether a person can hide and move it (all are, today).
    let isCustomizable: Bool
    /// Whether the section is built. A section that is not stays unregistered: it is not drawn, not offered, and not an empty placeholder.
    let isBuilt: Bool
    /// Every Discover section is worldwide.
    var context: DiscoveryContext = .worldwide
    /// The id this section was saved under before Section 1.1 (the old shelf kinds), so a saved order survives.
    var legacyID: String? = nil
}

enum DiscoverRegistry {
    /// The 19 planned sections in their default order. (Soundtracks has its route but is not built: the existing page it opens is made of the person's own plays and is empty for a new profile; section 1.16 gives it worldwide content.) `isBuilt` marks the ones that have content today; the rest are registered with their identity and destination so a later section only has to fill them in.
    static let all: [DiscoverSectionDescriptor] = [
        .init(id: "featuredCollections", title: Localized.string("Featured collections"), contentType: .collections, destination: .collectionDirectory(.featured, ExploreCollectionFacet.overview.key), defaultOrder: 0, isCustomizable: true, isBuilt: true),
        .init(id: "trendingNow", title: Localized.string("Trending now"), contentType: .songs, destination: .collection(ExploreCollectionID(provider: AudiusTrendingDiscoveryProvider.id, kind: "trending-songs", key: "week").raw), defaultOrder: 1, isCustomizable: true, isBuilt: true),
        .init(id: "topSongsWorldwide", title: Localized.string("Top songs worldwide"), contentType: .songs, destination: .globalCharts(.songs), defaultOrder: 2, isCustomizable: true, isBuilt: true, legacyID: "songs"),
        .init(id: "topAlbumsWorldwide", title: Localized.string("Top albums worldwide"), contentType: .albums, destination: .globalCharts(.albums), defaultOrder: 3, isCustomizable: true, isBuilt: true, legacyID: "albums"),
        .init(id: "popularArtists", title: Localized.string("Popular artists"), contentType: .artists, destination: .globalCharts(.artists), defaultOrder: 4, isCustomizable: true, isBuilt: true, legacyID: "artists"),
        .init(id: "newReleases", title: Localized.string("New releases"), contentType: .albums, destination: .collectionDirectory(.newReleases, ExploreCollectionFacet.overview.key), defaultOrder: 5, isCustomizable: true, isBuilt: true, legacyID: "releases"),
        .init(id: "featuredPlaylists", title: Localized.string("Featured playlists"), contentType: .playlists, destination: .collectionDirectory(.playlists, ExploreCollectionFacet.overview.key), defaultOrder: 6, isCustomizable: true, isBuilt: true),
        .init(id: "chartsAroundTheWorld", title: Localized.string("Charts around the world"), contentType: .charts, destination: .countryChartsDirectory, defaultOrder: 7, isCustomizable: true, isBuilt: true, legacyID: "featured"),
        .init(id: "exploreByLanguage", title: Localized.string("Explore by language"), contentType: .languages, destination: .route(.languages), defaultOrder: 8, isCustomizable: true, isBuilt: true, legacyID: "languages"),
        .init(id: "exploreByGenre", title: Localized.string("Explore by genre"), contentType: .genres, destination: .route(.genres), defaultOrder: 9, isCustomizable: true, isBuilt: true, legacyID: "genres"),
        .init(id: "moodsAndActivities", title: Localized.string("Moods and activities"), contentType: .moods, destination: .route(.moods), defaultOrder: 10, isCustomizable: true, isBuilt: true),
        .init(id: "emergingArtists", title: Localized.string("Emerging artists"), contentType: .artists, destination: .collectionDirectory(.emergingArtists, ExploreCollectionFacet.overview.key), defaultOrder: 11, isCustomizable: true, isBuilt: true),
        .init(id: "independentMusic", title: Localized.string("Independent music"), contentType: .songs, destination: .collectionDirectory(.independent, ExploreCollectionFacet.overview.key), defaultOrder: 12, isCustomizable: true, isBuilt: true, legacyID: "independent"),
        .init(id: "musicThroughTheYears", title: Localized.string("Music through the years"), contentType: .eras, destination: .route(.eras), defaultOrder: 13, isCustomizable: true, isBuilt: true),
        .init(id: "soundtracksAndScores", title: Localized.string("Soundtracks and scores"), contentType: .collections, destination: .route(.specialty("soundtracks", "")), defaultOrder: 14, isCustomizable: true, isBuilt: true, legacyID: "soundtracks"),
        .init(id: "classicalAndTraditional", title: Localized.string("Classical and traditional music"), contentType: .collections, destination: .route(.specialty("classicalAndTraditional", "")), defaultOrder: 15, isCustomizable: true, isBuilt: true),
        .init(id: "communityFavorites", title: Localized.string("Community favorites"), contentType: .songs, destination: .collectionDirectory(.community, ExploreCollectionFacet.overview.key), defaultOrder: 16, isCustomizable: true, isBuilt: true, legacyID: "community"),
        .init(id: "musicCultures", title: Localized.string("Music cultures"), contentType: .cultures, destination: .route(.specialty("cultures", "")), defaultOrder: 17, isCustomizable: true, isBuilt: true),
        .init(id: "moreCollections", title: Localized.string("More collections"), contentType: .collections, destination: .collectionDirectory(.more, ExploreCollectionFacet.overview.key), defaultOrder: 18, isCustomizable: true, isBuilt: true),
    ]

    static func descriptor(_ id: String) -> DiscoverSectionDescriptor? { all.first { $0.id == id } }

    /// The ids in default order.
    static var defaultOrder: [String] { all.sorted { $0.defaultOrder < $1.defaultOrder }.map(\.id) }

    /// A saved id from before Section 1.1 becomes the id it has now; anything else is kept as it is.
    static func migrated(_ id: String) -> String { all.first { $0.legacyID == id }?.id ?? id }
}

/// What Discover shows and how: the order, what is hidden, and where each shown section is. Read from the saved layout and the sections' own loaders; nothing here is stored a second time.
struct DiscoverPresentationState: Equatable, Sendable {
    var sectionOrder: [String]
    var hiddenSections: Set<String>
    var sectionStates: [String: DiscoverSectionState]
}
