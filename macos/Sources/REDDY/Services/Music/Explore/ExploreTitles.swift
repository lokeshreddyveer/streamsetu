import Foundation

/// What a list says it is, in the words of the page. A list is named by what it really is: a country's chart by the country, a source's list for a language by the language and the source,
/// songs checked to be in a language by the language and the place. A country chart is never titled with a language, and a language list never with a country.
enum ExploreTitles {
    /// What else a checked chart held, in words; nil when nothing else.
    static func languageNotes(_ n: ExploreLanguageNotes) -> String? {
        var parts: [String] = []
        if n.instrumental > 0 { parts.append(Localized.string("%lld instrumental", n.instrumental)) }
        if n.multilingual > 0 { parts.append(Localized.string("%lld in several languages", n.multilingual)) }
        if n.other > 0 { parts.append(Localized.string("%lld in other languages", n.other)) }
        guard !parts.isEmpty else { return nil }
        return Localized.string("Also in this chart: %@", parts.joined(separator: " · "))
    }

    static func tabName(_ t: ExploreTab) -> String {
        switch t {
        case .discover: Localized.string("Discover")
        case .charts: Localized.string("Charts")
        case .browse: Localized.string("Browse")
        case .worldwide: Localized.string("Worldwide")
        }
    }

    static func typeName(_ t: ExploreChartType) -> String {
        switch t {
        case .songs: Localized.string("Songs")
        case .albums: Localized.string("Albums")
        case .artists: Localized.string("Artists")
        case .videos: Localized.string("Videos")
        case .playlists: Localized.string("Playlists")
        }
    }

    static func movementName(_ f: ExploreChartMovementFilter) -> String {
        switch f {
        case .all: Localized.string("All entries")
        case .new: Localized.string("New entries")
        case .rising: Localized.string("Rising entries")
        case .falling: Localized.string("Falling entries")
        case .unchanged: Localized.string("Unchanged entries")
        }
    }

    static func orderName(_ o: ExploreChartOrder) -> String {
        switch o {
        case .chart: Localized.string("Chart order")
        case .biggestClimbers: Localized.string("Biggest climbers")
        case .biggestFallers: Localized.string("Biggest fallers")
        }
    }

    static func releaseTypeName(_ t: ExploreAlbumKind) -> String {
        switch t {
        case .album: Localized.string("Albums")
        case .single: Localized.string("Singles")
        case .ep: Localized.string("EPs")
        case .compilation: Localized.string("Compilations")
        case .live: Localized.string("Live albums")
        case .soundtrack: Localized.string("Soundtracks")
        }
    }

    static func windowName(_ w: ExploreTimeWindow) -> String {
        switch w {
        case .today: Localized.string("Today")
        case .week: Localized.string("This week")
        case .month: Localized.string("This month")
        case .quarter: Localized.string("Last three months")
        case .halfYear: Localized.string("Last six months")
        case .year: Localized.string("This year")
        case .allTime: Localized.string("All time")
        }
    }

    /// The language pill: "Language" when none is chosen, the name when one is, the first and a count for more.
    static func languagePill(_ names: [String]) -> String {
        switch names.count {
        case 0: Localized.string("All languages")
        case 1: names[0]
        default: Localized.string("%1$@ +%2$lld", names[0], names.count - 1)
        }
    }

    static func title(for plan: ExploreSourcePlan, sourceName: String, genreName: String? = nil) -> String {
        let base = baseTitle(for: plan, sourceName: sourceName)
        guard let genreName else { return base }
        return base + " · " + genreName
    }

    private static func baseTitle(for plan: ExploreSourcePlan, sourceName: String) -> String {
        switch plan.scope {
        case .region(let r):
            return titleOfChart(type: plan.type, region: r)
        case .languageCollection(let raw):
            let name = MusicLanguage(rawValue: raw)?.displayName ?? raw
            return Localized.string("%1$@ music · %2$@", name, sourceName)
        case .verifiedLanguage(let raw, let region):
            let names = raw.split(separator: ",").compactMap { MusicLanguage(rawValue: String($0))?.displayName }.joined(separator: ", ")
            return region.isEmpty ? Localized.string("%@ songs, checked", names) : Localized.string("%1$@ songs in the %2$@ chart, checked", names, MusicDiscoveryRegion.name(region))
        }
    }

    /// Where a list comes from and when, in one quiet line ("Apple charts · retrieved 5 minutes ago"). When it was retrieved, not when the source published it: the sources do not say.
    static func attribution(_ source: String, asOf: Date) -> String {
        Localized.string("%1$@ · retrieved %2$@", source, asOf.formatted(.relative(presentation: .named)))
    }

    /// A chart's name as a heading: the kind, then the place ("Top songs · India").
    static func chartName(type: ExploreChartType, region: String) -> String {
        chartName(type: type, place: region.isEmpty ? Localized.string("Worldwide") : MusicDiscoveryRegion.name(region))
    }

    /// "Top songs · <place>", where the place is any context's name (a country, a language, a genre).
    static func chartName(type: ExploreChartType, place: String) -> String {
        switch type {
        case .songs: return Localized.string("Top songs · %@", place)
        case .albums: return Localized.string("Top albums · %@", place)
        case .artists: return Localized.string("Artists on the charts · %@", place)
        case .videos: return Localized.string("Top music videos · %@", place)
        case .playlists: return Localized.string("Top playlists · %@", place)
        }
    }

    static func titleOfChart(type: ExploreChartType, region: String) -> String {
        let place = region.isEmpty ? Localized.string("worldwide") : MusicDiscoveryRegion.name(region)
        switch type {
        case .songs: return region.isEmpty ? Localized.string("Top songs worldwide") : Localized.string("Top songs in %@", place)
        case .albums: return region.isEmpty ? Localized.string("Top albums worldwide") : Localized.string("Top albums in %@", place)
        case .artists: return region.isEmpty ? Localized.string("Artists on the charts worldwide") : Localized.string("Artists on the charts in %@", place)
        case .videos: return region.isEmpty ? Localized.string("Top music videos worldwide") : Localized.string("Top music videos in %@", place)
        case .playlists: return region.isEmpty ? Localized.string("Top playlists worldwide") : Localized.string("Top playlists in %@", place)
        }
    }

    /// Why a place has no list, said plainly. Never a fill-in.
    static func message(for reason: ExploreNoDataReason, selection: ExploreSelection) -> String {
        let place = selection.isWorldwide ? Localized.string("worldwide") : MusicDiscoveryRegion.name(selection.region)
        let languages = selection.languageSet.map(\.displayName).joined(separator: ", ")
        switch reason {
        case .noSourceForType: return Localized.string("None of the sources that are on has this kind of list.")
        case .noSourceForRegion: return Localized.string("None of the sources that are on has a list for %@.", place)
        case .noSourceForGenre: return Localized.string("None of the sources that are on has a chart of this genre for %@.", place)
        case .noVerifiedLanguage: return Localized.string("No song in the %1$@ chart is known to be in %2$@.", place, languages)
        case .sourcesFailed: return Localized.string("No list for %@ could be loaded. The sources that are on may not publish one for it.", place)
        case .offline: return Localized.string("You are offline, and there is no saved list for %@.", place)
        }
    }

    /// What an alternative button says it will do.
    static func title(for alternative: ExploreAlternative) -> String {
        let s = alternative.selection
        let languages = s.languageSet.map(\.displayName).joined(separator: ", ")
        switch alternative.kind {
        case .sameLanguagesWorldwide: return Localized.string("Show %@ music worldwide", languages)
        case .sameRegionAllLanguages: return Localized.string("Show the top songs in %@", MusicDiscoveryRegion.name(s.region))
        case .worldwideAllLanguages: return Localized.string("Show the top songs worldwide")
        }
    }
}
