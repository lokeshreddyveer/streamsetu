import Foundation

/// What a list says it is, in the words of the page. A list is named by what it really is: a country's chart by the country, a source's list for a language by the language and the source,
/// songs checked to be in a language by the language and the place. A country chart is never titled with a language, and a language list never with a country.
enum ExploreTitles {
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
        }
    }

    static func windowName(_ w: ExploreTimeWindow) -> String {
        switch w {
        case .today: Localized.string("Today")
        case .week: Localized.string("This week")
        case .month: Localized.string("This month")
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

    static func title(for plan: ExploreSourcePlan, sourceName: String) -> String {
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

    static func titleOfChart(type: ExploreChartType, region: String) -> String {
        let place = region.isEmpty ? Localized.string("worldwide") : MusicDiscoveryRegion.name(region)
        switch type {
        case .songs: return region.isEmpty ? Localized.string("Top songs worldwide") : Localized.string("Top songs in %@", place)
        case .albums: return region.isEmpty ? Localized.string("Top albums worldwide") : Localized.string("Top albums in %@", place)
        case .artists: return region.isEmpty ? Localized.string("Artists on the charts worldwide") : Localized.string("Artists on the charts in %@", place)
        case .videos: return region.isEmpty ? Localized.string("Top music videos worldwide") : Localized.string("Top music videos in %@", place)
        }
    }

    /// Why a place has no list, said plainly. Never a fill-in.
    static func message(for reason: ExploreNoDataReason, selection: ExploreSelection) -> String {
        let place = selection.isWorldwide ? Localized.string("worldwide") : MusicDiscoveryRegion.name(selection.region)
        let languages = selection.languageSet.map(\.displayName).joined(separator: ", ")
        switch reason {
        case .noSourceForType: return Localized.string("None of the sources that are on has this kind of list.")
        case .noSourceForRegion: return Localized.string("None of the sources that are on has a list for %@.", place)
        case .noVerifiedLanguage: return Localized.string("No song in the %1$@ chart is known to be in %2$@.", place, languages)
        case .sourcesFailed: return Localized.string("The lists for %@ could not be loaded.", place)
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
