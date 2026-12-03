import Foundation

// From what the person chose to what is asked of which source, and what is said when a source has nothing. Pure: no network, no clock. The rules it keeps:
//  - the main result is only what was chosen. A source that lacks a country or a language is not replaced by another country's or language's list;
//  - what else exists is offered as a separate alternative (a labelled section or an explicit button), never applied for the person;
//  - a country chart is never presented as a language: a language comes from a list a source made for it, or from songs of the country's chart that are verified to be in it.

enum ExploreLanguageMode: Equatable, Sendable {
    case none
    /// The source's own list for this language (`MusicLanguage.rawValue`).
    case collection(String)
    /// Songs of the country's (or the world's) chart, kept only when verified to be in one of these languages.
    case verifyRows(Set<String>)
}

struct ExploreSourcePlan: Equatable, Sendable {
    var providerID: String
    var region: String
    var languageMode: ExploreLanguageMode
    var type: ExploreChartType
    /// Set only when the source has such a window; nil means it gives its one list.
    var window: ExploreTimeWindow?
    /// Set only when the source can cut to a genre.
    var genre: String?
    /// True when a genre was chosen and this source cannot apply it: the page says so.
    var genreNotApplied: Bool
    var limit: Int
    var scope: ExploreListScope
}

enum ExploreNoDataReason: Equatable, Sendable {
    case noSourceForType
    case noSourceForRegion
    /// A genre was chosen and no source that serves the place can cut its chart to that genre.
    case noSourceForGenre
    /// A chart was found but none of its songs is verified to be in the chosen language.
    case noVerifiedLanguage
    case sourcesFailed
    case offline
}

/// What else exists, offered and never applied. `selection` is what choosing it would set.
struct ExploreAlternative: Hashable, Sendable {
    enum Kind: Equatable, Sendable { case sameLanguagesWorldwide, sameRegionAllLanguages, worldwideAllLanguages }
    var kind: Kind
    var selection: ExploreSelection
}

struct ExplorePlan: Equatable, Sendable {
    var selection: ExploreSelection
    var plans: [ExploreSourcePlan]
    var unavailable: ExploreNoDataReason?
    var alternatives: [ExploreAlternative]
}

/// What a language check found besides the wanted language. Counts only; never a song.
struct ExploreLanguageNotes: Equatable, Sendable {
    var instrumental = 0
    var multilingual = 0
    var other = 0
}

enum ExploreResolver {
    static let defaultLimit = 50

    static func plan(for selection: ExploreSelection, registry: ExploreCapabilityRegistry, limit: Int = defaultLimit) -> ExplorePlan {
        let s = selection.normalized()
        let main = sourcePlans(for: s, registry: registry, limit: limit)
        var unavailable: ExploreNoDataReason?
        if main.isEmpty {
            if s.genre != nil && !registry.capabilities.contains(where: { $0.appliesGenre(s.genre, type: s.type, region: s.region) && $0.gives(s.type, region: s.region, genre: s.genre, provider: s.provider) && $0.serves(region: s.region) }) { unavailable = .noSourceForGenre }
            else { unavailable = registry.capabilities.contains(where: { $0.types.contains(s.type) || ($0.regionalTypes?.contains(s.type) ?? false) }) ? .noSourceForRegion : .noSourceForType }
        }
        return ExplorePlan(selection: s, plans: main, unavailable: unavailable, alternatives: alternatives(for: s, main: main, registry: registry, limit: limit))
    }

    private static func sourcePlans(for s: ExploreSelection, registry: ExploreCapabilityRegistry, limit: Int) -> [ExploreSourcePlan] {
        var collections: [ExploreSourcePlan] = [], charts: [ExploreSourcePlan] = []
        for cap in registry.capabilities where cap.gives(s.type, region: s.region, genre: s.genre, provider: s.provider) {
            // A genre is applied by a source that has that genre. A source that cannot cut to it is not asked at all: its uncut chart would be shown under the genre's name.
            if s.genre != nil && !cap.appliesGenre(s.genre, type: s.type, region: s.region) { continue }
            // A source the person chose replaces the others: only it is asked.
            if let chosen = s.provider, cap.providerID != chosen { continue }
            // A chart of the place (a source that has none without a language is not asked for one).
            let servesChart = cap.serves(region: s.region) && cap.chartsWithoutLanguage
            let servesPlace = cap.serves(region: s.region)
            let window = cap.windows.contains(s.window) ? s.window : nil
            let genre = cap.appliesGenre(s.genre, type: s.type, region: s.region) ? cap.providerGenre(s.genre) : nil
            let genreNotApplied = false
            let rows = min(limit, cap.maxRows)
            // A language checked from a chart reads as deep a list as the source gives, not only its first 50: a language is not missing because it is not in the top of the chart.
            let verifyRows = cap.maxRows
            func plan(_ mode: ExploreLanguageMode, _ scope: ExploreListScope, rows n: Int? = nil) -> ExploreSourcePlan {
                ExploreSourcePlan(providerID: cap.providerID, region: s.region, languageMode: mode, type: s.type, window: window, genre: genre, genreNotApplied: genreNotApplied, limit: n ?? rows, scope: scope)
            }
            if s.languages.isEmpty { if servesChart { charts.append(plan(.none, .region(s.region))) }; continue }
            var toVerify = Set<String>()
            for language in s.languages {
                // A source's own list for a language answers the language worldwide, or a country only when that list is the country's own dataset.
                let collectionAnswers = cap.hasCollection(for: language) && (s.isWorldwide || (cap.collectionsAreRegional && servesPlace))
                if collectionAnswers { collections.append(plan(.collection(language), .languageCollection(language))) }
                // only songs can be checked for a language: an artist or a playlist of a chart says nothing of the language it is sung in
                else if servesChart && s.type == .songs { toVerify.insert(language) }
            }
            // Songs of this source's own chart for the place, kept only when verified to be in the language.
            if !toVerify.isEmpty { charts.append(plan(.verifyRows(toVerify), .verifiedLanguage(language: toVerify.sorted().joined(separator: ","), region: s.region), rows: verifyRows)) }
        }
        return collections + charts
    }

    private static func alternatives(for s: ExploreSelection, main: [ExploreSourcePlan], registry: ExploreCapabilityRegistry, limit: Int) -> [ExploreAlternative] {
        var out: [ExploreAlternative] = []
        func offer(_ kind: ExploreAlternative.Kind, _ selection: ExploreSelection, needs: (ExploreSourcePlan) -> Bool = { _ in true }) {
            let n = selection.normalized()
            guard n != s, !out.contains(where: { $0.selection == n }) else { return }
            if sourcePlans(for: n, registry: registry, limit: limit).contains(where: needs) { out.append(ExploreAlternative(kind: kind, selection: n)) }
        }
        var worldwide = s; worldwide.region = MusicDiscoveryRegion.worldwide
        var anyLanguage = s; anyLanguage.languages = []
        var neither = worldwide; neither.languages = []
        if s.hasLanguage && !s.isWorldwide {
            // the same languages, from the lists that exist for them anywhere: only a source's own list for the language counts here, never a chart of the world under the language's name
            offer(.sameLanguagesWorldwide, worldwide) { if case .collection = $0.languageMode { true } else { false } }
        }
        if !s.isWorldwide && s.hasLanguage { offer(.sameRegionAllLanguages, anyLanguage) }
        // Always a way on from a place: a source that claims a country may still have no list for it, which is only known when it is asked.
        if !s.isWorldwide { offer(.worldwideAllLanguages, neither) }
        // A language with no list of its own anywhere: the world's songs in every language, offered, never shown in its place.
        if s.isWorldwide && s.hasLanguage { offer(.worldwideAllLanguages, anyLanguage) }
        return out
    }

    // MARK: putting the answers together

    struct Result<Item: Hashable & Sendable>: Sendable {
        /// The first source, in the plan's order, that answered with rows. Its ranks are the ranks shown.
        var primary: ExploreRankedList<Item>?
        /// The other sources that answered, each its own labelled list; ranks are never averaged or merged across sources.
        var additional: [ExploreRankedList<Item>]
        var noData: ExploreNoDataReason?
        var alternatives: [ExploreAlternative]
        /// Songs of the verified-language pass that had no verified language (said on the page, never counted as the language).
        var unknownLanguage: Int
        /// How many songs of the checked charts are still waiting for their language to be checked (the page shows what is known so far and says so).
        var pendingCheck: Int = 0
        /// What else the checked charts held: instrumental songs, songs in several languages, songs verified to be in another language.
        var languageNotes = ExploreLanguageNotes()
    }

    /// `answers` holds, for each plan that was asked, its list or nil when it failed or was empty. Nothing is invented for a plan that had no answer.
    static func assemble<Item: Hashable & Sendable>(_ plan: ExplorePlan, answers: [(ExploreSourcePlan, ExploreRankedList<Item>?)], unknownLanguage: Int = 0, offline: Bool = false) -> Result<Item> {
        let lists = answers.compactMap { $0.1 }.filter { !$0.isEmpty }
        if let first = lists.first {
            return Result(primary: first, additional: Array(lists.dropFirst()), noData: nil, alternatives: plan.alternatives, unknownLanguage: unknownLanguage)
        }
        let reason: ExploreNoDataReason
        if offline { reason = .offline }
        else if let u = plan.unavailable { reason = u }
        else if unknownLanguage > 0 && plan.plans.contains(where: { if case .verifyRows = $0.languageMode { true } else { false } }) { reason = .noVerifiedLanguage }
        else { reason = .sourcesFailed }
        return Result(primary: nil, additional: [], noData: reason, alternatives: plan.alternatives, unknownLanguage: unknownLanguage)
    }
}
