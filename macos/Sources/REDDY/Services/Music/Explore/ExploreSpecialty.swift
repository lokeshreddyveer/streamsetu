import Foundation

// Specialty music (Section 1.6): soundtracks and scores, classical, traditional and folk, instrumental, instruments and music cultures, as hubs that read the shared catalogue (MusicBrainz tags and release types), the
// shared genre registry (its verified parent/child links give traditions, periods and forms with no limit), the curated collections the sources already publish, and MusicBrainz's own works and instruments.
// A hub is a description (which tags, which release type, which registry genres to expand); it holds no content. A data file: the hardcode guard exempts it by name, like the other tables.

struct ExploreSpecialtyHub: Sendable, Identifiable {
    struct Role: Sendable { let title: String; let tag: String; var groups = false }
    enum Kind: Sendable { case catalogue, instruments, directory }
    let id: String
    let title: String
    var kind: Kind = .catalogue
    /// MusicBrainz tags of the hub, any of which counts.
    var tags: [String] = []
    /// A MusicBrainz secondary release type ("soundtrack").
    var type: String? = nil
    /// Registry genres whose verified descendants are the hub's traditions, periods, forms and cultures.
    var anchors: [String] = []
    var anchorsTitle: String? = nil
    var roles: [Role] = []
    var subs: [String] = []
    var offersLanguages = false
}

enum ExploreSpecialty {
    static let all: [ExploreSpecialtyHub] = [
        .init(id: "soundtracks", title: Localized.string("Soundtracks and scores"), type: "soundtrack", subs: ["film", "television", "game", "scores"], offersLanguages: true),
        .init(id: "film", title: Localized.string("Film music"), tags: ["film", "film score", "film soundtrack"], type: "soundtrack", offersLanguages: true),
        .init(id: "television", title: Localized.string("Television music"), tags: ["television", "tv", "tv soundtrack"], type: "soundtrack", offersLanguages: true),
        .init(id: "game", title: Localized.string("Game music"), tags: ["video game music", "video game", "game soundtrack"]),
        .init(id: "scores", title: Localized.string("Background scores"), tags: ["score", "film score", "background score", "incidental music"], offersLanguages: true),
        .init(id: "classicalAndTraditional", title: Localized.string("Classical and traditional music"), kind: .directory, subs: ["classical", "traditional"]),
        .init(id: "classical", title: Localized.string("Classical music"), tags: ["classical", "classical music"], anchors: ["classical"], anchorsTitle: Localized.string("Traditions and periods"),
              roles: [.init(title: Localized.string("Composers"), tag: "composer"), .init(title: Localized.string("Conductors"), tag: "conductor"), .init(title: Localized.string("Orchestras"), tag: "orchestra", groups: true),
                      .init(title: Localized.string("Ensembles"), tag: "ensemble", groups: true), .init(title: Localized.string("Soloists"), tag: "soloist")], subs: ["instruments"], offersLanguages: true),
        .init(id: "traditional", title: Localized.string("Traditional and folk music"), tags: ["traditional", "folk", "traditional music", "folk music"], anchors: ["folk"], anchorsTitle: Localized.string("Traditions"), subs: ["instruments"], offersLanguages: true),
        .init(id: "instrumental", title: Localized.string("Instrumental music"), tags: ["instrumental"], subs: ["instruments"]),
        .init(id: "instruments", title: Localized.string("Musical instruments"), kind: .instruments),
        .init(id: "cultures", title: Localized.string("Music cultures"), kind: .directory, anchors: ["folk", "classical"], anchorsTitle: Localized.string("Cultures")),
    ]

    static func hub(_ id: String) -> ExploreSpecialtyHub? { all.first { $0.id == id } }

    /// The registry genres below the anchors, any depth up to `depth`, each once, in name order: the hub's traditions, periods, forms or cultures. Nothing here is a list of names; it is what the registry verified.
    static func descendants(of anchors: [String], in registry: ExploreGenreRegistry?, depth: Int = 3) -> [ExploreGenreRegistry.Genre] {
        guard let r = registry else { return [] }
        var seen = Set<String>(), out: [ExploreGenreRegistry.Genre] = []
        var frontier = anchors.compactMap { a in r.genres.first { $0.name.lowercased() == a.lowercased() } }
        for _ in 0..<depth {
            var next: [ExploreGenreRegistry.Genre] = []
            for g in frontier { for c in r.children(of: g) where seen.insert(c.id).inserted { out.append(c); next.append(c) } }
            frontier = next
        }
        // the registry also holds genres named for the anchor itself ("carnatic classical", "appalachian folk") that Wikidata does not link as children: they are the same family by name
        for a in anchors.map({ $0.lowercased() }) {
            for g in r.genres where g.name.lowercased() != a && g.name.lowercased().split(separator: " ").contains(Substring(a)) && seen.insert(g.id).inserted { out.append(g) }
        }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
