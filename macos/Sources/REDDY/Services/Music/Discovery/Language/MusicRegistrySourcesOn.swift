import Foundation

extension MusicRegistry {
    /// The ids of every source the person has switched on (the dated feeds of the language engine are asked only for these).
    var enabledIDs: Set<String> { Set(all.map(\.id).filter { isEnabled($0) }) }

    /// What a Listen Now feed is made under on the source side: the sources that are on, and the one the page browses with (its languages, genres, playlists and new releases are asked of that one). A feed made
    /// under other sources is composed again.
    var feedSources: [String] { enabled.sorted() + ["active:" + (activeMetadata?.id ?? "")] }
}
