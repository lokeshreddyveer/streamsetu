import Foundation

/// Plex pictures used to be saved with the access token in their address. This removes it from what an earlier version stored; addresses without it are not touched.
enum PlexTokenCleanup {
    private static let columns = [("movies", "poster_url"), ("movies", "backdrop_url"), ("series", "poster_url"), ("series", "backdrop_url"), ("episodes", "image_url")]

    /// Runs the cleanup once per install: five scans of the biggest tables every launch found nothing to change after the first. Newer versions never store the token in an address.
    static func runOnce(_ db: DatabaseManager, defaults: UserDefaults = .app) throws {
        let key = "plexTokenCleanup.done"
        if defaults.bool(forKey: key) { return }
        try run(db)
        defaults.set(true, forKey: key)
    }

    static func run(_ db: DatabaseManager) throws {
        try db.write { c in
            for (table, column) in columns {
                try c.execute("UPDATE \(table) SET \(column) = substr(\(column), 1, instr(\(column), '?X-Plex-Token=') - 1) WHERE \(column) LIKE '%?X-Plex-Token=%'")
            }
        }
    }
}
