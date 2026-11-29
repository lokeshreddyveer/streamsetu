import Foundation

/// Atlas entries for the Explore hero and country choice and the category page.
enum AtlasMusicExplore {
    private static func c(_ id: String, _ title: String, _ summary: String, _ path: [String]) -> AtlasEntry {
        .make(id, .control, title, summary, path: path, platforms: .mac)
    }

    static let all: [AtlasEntry] = [
        c("control.music.exploreHeroPlay", "Play the featured item", "Plays the featured new release or chart entry at the top of Explore.", ["Music", "Explore"]),
        c("control.music.exploreHeroOpen", "Open the featured item", "Opens the featured new release or chart entry at the top of Explore.", ["Music", "Explore"]),
        c("control.music.categoryPlay", "Play a category", "Plays the songs, or the first playlist, of the mood or genre page.", ["Music", "Explore"]),
        c("control.music.categoryShuffle", "Shuffle a category", "Plays the songs, or the first playlist, of the mood or genre page in random order.", ["Music", "Explore"]),
        c("control.music.categoryShowSongs", "Show every song of a category", "Lists all the songs of a section on a mood or genre page, not only the first few.", ["Music", "Explore"]),
        c("control.music.chartPlay", "Play a chart", "Plays a chart's songs in order, using only the versions that are confirmed playable; the rest join as they are checked.", ["Music", "Explore"]),
        c("control.music.chartShuffle", "Shuffle a chart", "Plays a chart's playable songs in random order.", ["Music", "Explore"]),
        c("control.music.chartShowUnavailable", "Show or hide unavailable chart songs", "Shows the chart songs that have no playable version right now, dimmed, or hides them again.", ["Music", "Explore"]),
        c("control.music.exploreTab", "Choose an Explore tab", "Switches Explore between Discover, Charts, Browse and Worldwide.", ["Music", "Explore"]),
        c("control.music.exploreLanguagePill", "Choose Explore languages", "Opens the list of languages that narrows Explore charts.", ["Music", "Explore"]),
        c("control.music.exploreLanguageSearch", "Search Explore languages", "Finds a language in the Explore language list.", ["Music", "Explore"]),
        c("control.music.exploreLanguageToggle", "Pick an Explore language", "Adds or removes a language from the Explore choice (up to five).", ["Music", "Explore"]),
        c("control.music.exploreLanguageClear", "Clear Explore languages", "Goes back to every language.", ["Music", "Explore"]),
        c("control.music.explorePinLanguage", "Pin an Explore language", "Keeps a language at the top of the Explore language list.", ["Music", "Explore"]),
        c("control.music.exploreFiltersPill", "Explore filters", "Opens the explicit-song and playable-only filters.", ["Music", "Explore"]),
        c("control.music.exploreHideExplicit", "Hide explicit songs in Explore", "Leaves songs marked explicit out of Explore charts.", ["Music", "Explore"]),
        c("control.music.explorePlayableOnly", "Only playable songs in Explore", "Leaves out chart songs that have no playable version.", ["Music", "Explore"]),
        c("control.music.exploreReset", "Reset Explore", "Goes back to worldwide, every language.", ["Music", "Explore"]),
        c("control.music.exploreChartType", "Choose a chart type", "Switches the chart between songs, albums and artists.", ["Music", "Explore"]),
        c("control.music.exploreWindow", "Choose a chart period", "Switches the chart between today, this week and this month where the source has them.", ["Music", "Explore"]),
        c("control.music.exploreShowAll", "Show the whole chart", "Shows every place of the chart, or only the first ten.", ["Music", "Explore"]),
        c("control.music.exploreAlternative", "Show another list", "Shows the other list the screen offers when the chosen one has none.", ["Music", "Explore"]),
        c("control.music.exploreRetry", "Try Explore again", "Asks the sources again.", ["Music", "Explore"]),
        c("control.music.exploreCommunity", "Community picks", "Shows the chart made from ListenBrainz listeners.", ["Music", "Explore"]),
        c("control.music.exploreSoundtracks", "Soundtracks", "Opens film soundtrack results.", ["Music", "Explore"]),
        c("control.music.exploreCountrySearch", "Search countries", "Finds a country in the Worldwide tab.", ["Music", "Explore"]),
        c("control.music.exploreWorldwideCountry", "Open a country's chart", "Opens the chart of the country.", ["Music", "Explore"]),
        c("control.music.explorePinRegion", "Pin a country", "Keeps a country at the top of the Worldwide list.", ["Music", "Explore"]),
    ]
}
