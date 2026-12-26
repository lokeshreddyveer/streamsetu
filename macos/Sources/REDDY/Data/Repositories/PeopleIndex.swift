import Foundation

/// The people in the library (cast and directors), kept so a name can be searched for. It only ever adds rows of its own and reads the catalog.
struct PeopleIndex: Sendable {
    let db: DatabaseManager
    /// Same rules as the search: hidden folders never, locked folders while the catalog is locked (or always, for recommendation callers).
    var restriction: SQLiteCatalogRepository.Restriction? = nil
    var alwaysRestricted = false

    static func norm(_ name: String) -> String { MetadataNormalizer.normalize(name) }

    /// The names a title keeps: at most 40, at least three letters once normalised, each once.
    private static func kept(_ names: [String]) -> [(name: String, norm: String)] {
        var seen = Set<String>(), out: [(String, String)] = []
        for name in names.prefix(40) {
            let n = norm(name)
            guard n.count >= 3, seen.insert(n).inserted else { continue }
            out.append((name, n))
        }
        return out
    }

    /// Replaces what is known about the people in one title, and remembers that the title was looked at.
    func save(itemID: String, kind: ContentKind, sourceID: UUID, names: [String]) throws {
        let source = sourceID.uuidString.lowercased()
        try db.write { c in
            try c.execute("DELETE FROM people WHERE item_id=?", [itemID])
            for (name, n) in Self.kept(names) {
                try c.execute("INSERT OR IGNORE INTO people(item_id, kind, source_id, name, norm) VALUES(?,?,?,?,?)", [itemID, kind.rawValue, source, name, n])
            }
            try c.execute("INSERT OR REPLACE INTO people_done(item_id, source_id, done_at) VALUES(?,?,?)", [itemID, source, Date()])
        }
    }

    /// Series names that came with a playlist's series list. Each series is saved with the people it came with, but only when they differ from what is stored
    /// (a refresh of an unchanged playlist writes nothing), and many titles share one transaction instead of one commit each (a large playlist wrote over a gigabyte).
    func saveSeries(_ people: [String: [String]], sourceID: UUID) {
        let source = sourceID.uuidString.lowercased()
        let items = people.filter { !$0.value.isEmpty }.map { (id: $0.key, kept: Self.kept($0.value)) }
        let batch = 400
        var start = 0
        while start < items.count {
            let slice = Array(items[start..<min(start + batch, items.count)])
            start += batch
            let marks = slice.map { _ in "?" }.joined(separator: ",")
            let ids: [(any SQLConvertible)?] = slice.map { $0.id }
            let stored: (names: [String: Set<String>], done: Set<String>) = (try? db.read { c in
                var names: [String: Set<String>] = [:]
                for (id, n) in try c.query("SELECT item_id, norm FROM people WHERE item_id IN (\(marks))", ids, { r in (r.string(0), r.string(1)) }) { names[id, default: []].insert(n) }
                let done = try c.query("SELECT item_id FROM people_done WHERE item_id IN (\(marks))", ids, { r in r.string(0) })
                return (names, Set(done))
            }) ?? ([:], [])
            let changed = slice.filter { !stored.done.contains($0.id) || stored.names[$0.id, default: []] != Set($0.kept.map(\.norm)) }
            guard !changed.isEmpty else { continue }
            try? db.write { c in
                for item in changed {
                    try c.execute("DELETE FROM people WHERE item_id=?", [item.id])
                    for (name, n) in item.kept {
                        try c.execute("INSERT OR IGNORE INTO people(item_id, kind, source_id, name, norm) VALUES(?,?,?,?,?)", [item.id, ContentKind.series.rawValue, source, name, n])
                    }
                    try c.execute("INSERT OR REPLACE INTO people_done(item_id, source_id, done_at) VALUES(?,?,?)", [item.id, source, Date()])
                }
            }
        }
    }

    func markDone(itemID: String, sourceID: UUID) {
        try? db.write { c in try c.execute("INSERT OR REPLACE INTO people_done(item_id, source_id, done_at) VALUES(?,?,?)", [itemID, sourceID.uuidString.lowercased(), Date()]) }
    }

    /// Movies not asked about yet, the best-rated and newest first, from playlists that are switched on.
    func pendingMovies(limit: Int) -> [(id: String, sourceID: UUID)] {
        let sql = """
            SELECT m.id, m.source_id FROM movies m JOIN sources s ON s.id = m.source_id AND s.enabled = 1
            WHERE NOT EXISTS (SELECT 1 FROM people_done d WHERE d.item_id = m.id)
            ORDER BY \(RatingRule.sqlValue("m.rating")) DESC, m.added_at DESC LIMIT ?
            """
        return (try? db.read { c in try c.query(sql, [limit]) { r in (r.string(0), r.uuid(1)) } })?.compactMap { id, s in s.map { (id, $0) } } ?? []
    }

    func progress() -> (done: Int, total: Int) {
        (try? db.read { c in
            let total = try c.scalarInt("SELECT COUNT(*) FROM movies m JOIN sources s ON s.id = m.source_id AND s.enabled = 1")
            let done = try c.scalarInt("SELECT COUNT(*) FROM movies m JOIN sources s ON s.id = m.source_id AND s.enabled = 1 JOIN people_done d ON d.item_id = m.id")
            return (done, total)
        }) ?? (0, 0)
    }

    /// Titles with a person whose name starts with each word typed ("keanu", "reeves", "keanu re"). Needs at least three letters.
    /// `exact` is for a person's own page: the whole name must be the one given ("Ram" never brings "Ramesh"); search keeps the word-start matching.
    func hits(term: String, kinds: Set<ContentKind>, sourceID: UUID?, limit: Int, exact: Bool = false) -> [SearchHit] {
        let words = Self.norm(term).split(separator: " ").map(String.init)
        guard words.joined().count >= 3, kinds.contains(.movie) || kinds.contains(.series) else { return [] }
        var sql = """
            SELECT p.item_id, p.kind, p.source_id, COALESCE(m.title, s.title), COALESCE(m.category_name, s.category_name)
            FROM (SELECT DISTINCT item_id, kind, source_id FROM people WHERE 1=1
            """
        var args: [(any SQLConvertible)?] = []
        if exact { sql += " AND norm = ?"; args.append(words.joined(separator: " ")) }
        else { for w in words { sql += " AND (norm LIKE ? OR norm LIKE ?)"; args.append(w + "%"); args.append("% " + w + "%") } }
        sql += """
            ) p JOIN sources src ON src.id = p.source_id AND src.enabled = 1
            LEFT JOIN movies m ON p.kind = 'movie' AND m.id = p.item_id
            LEFT JOIN series s ON p.kind = 'series' AND s.id = p.item_id
            WHERE (m.id IS NOT NULL OR s.id IS NOT NULL) AND p.item_id NOT IN (SELECT item_id FROM hidden_items)
            """
        let folder = "COALESCE(m.category_id, s.category_id)"
        sql += " AND (\(folder) IS NULL OR \(folder) NOT IN (SELECT item_id FROM hidden_items WHERE kind='category'))"
        if alwaysRestricted || restriction?.isActive == true { sql += " AND (\(folder) IS NULL OR \(folder) NOT IN (SELECT category_id FROM locked_categories))" }
        if let sourceID { sql += " AND p.source_id = ?"; args.append(sourceID.uuidString.lowercased()) }
        sql += " ORDER BY \(RatingRule.sqlValue("COALESCE(m.rating, s.rating)")) DESC LIMIT \(max(1, limit))"
        let found = (try? db.read { c in
            try c.query(sql, args) { r in SearchHit(itemID: r.string(0), kind: ContentKind(rawValue: r.string(1)) ?? .movie, sourceID: r.uuid(2) ?? UUID(), title: r.string(3), category: r.optString(4)) }
        }) ?? []
        return found.filter { kinds.contains($0.kind) }
    }

    /// For a search, which of these titles matched because of somebody in them and not because of their name: "Cast: Mahesh Babu". Titles whose own name has every word are left out.
    func matchNotes(term: String, items: [(id: String, title: String)]) -> [String: String] {
        let words = Self.norm(term).split(separator: " ").map(String.init)
        guard words.joined().count >= 3, !items.isEmpty else { return [:] }
        let needing = items.filter { item in let t = Self.norm(item.title); return !words.allSatisfy { t.contains($0) } }
        guard !needing.isEmpty else { return [:] }
        var out: [String: String] = [:]
        for chunk in stride(from: 0, to: needing.count, by: 80).map({ Array(needing[$0..<min($0 + 80, needing.count)]) }) {
            var sql = "SELECT item_id, name FROM people WHERE item_id IN (" + chunk.map { _ in "?" }.joined(separator: ",") + ")"
            var args: [(any SQLConvertible)?] = chunk.map { $0.id }
            for w in words { sql += " AND (norm LIKE ? OR norm LIKE ?)"; args.append(w + "%"); args.append("% " + w + "%") }
            let rows = (try? db.read { c in try c.query(sql, args) { ($0.string(0), $0.string(1)) } }) ?? []
            for (id, name) in rows where out[id] == nil { out[id] = "Cast: " + name }
        }
        return out
    }

    /// The way a name is written in the cast index, when words (already lower case) are a whole name there: "mahesh babu" -> "Mahesh Babu". Nil when nobody has that name.
    func canonicalName(for words: String) -> String? {
        let n = Self.norm(words)
        guard n.count >= 4 else { return nil }
        return (try? db.read { c in try c.queryOne("SELECT name FROM people WHERE norm = ? LIMIT 1", [n]) { $0.string(0) } }) ?? nil
    }

    /// The people known for each of these titles, as written (empty for a title not read yet).
    func names(forItems ids: [String]) -> [String: [String]] {
        var out: [String: [String]] = [:]
        for chunk in stride(from: 0, to: ids.count, by: 80).map({ Array(ids[$0..<min($0 + 80, ids.count)]) }) {
            let sql = "SELECT item_id, name FROM people WHERE item_id IN (" + chunk.map { _ in "?" }.joined(separator: ",") + ")"
            let rows = (try? db.read { c in try c.query(sql, chunk.map { $0 as (any SQLConvertible)? }) { ($0.string(0), $0.string(1)) } }) ?? []
            for (id, name) in rows { out[id, default: []].append(name) }
        }
        return out
    }
}
