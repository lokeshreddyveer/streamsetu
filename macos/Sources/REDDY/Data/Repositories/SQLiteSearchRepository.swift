import Foundation

final class SQLiteSearchRepository: SearchRepository {
    let db: DatabaseManager
    /// The catalog's lock state: while locked, titles in locked folders are not found. Hidden folders are never searched, locked or not.
    let restriction: SQLiteCatalogRepository.Restriction?
    /// Recommendation callers (assistant suggestions, similar titles) ask for the always-restricted view: locked folders stay out even when unlocked with the PIN.
    let alwaysRestricted: Bool
    init(db: DatabaseManager, restriction: SQLiteCatalogRepository.Restriction? = nil, alwaysRestricted: Bool = false) {
        self.db = db; self.restriction = restriction; self.alwaysRestricted = alwaysRestricted
    }

    /// The search view for recommendation callers.
    var baseline: SQLiteSearchRepository { alwaysRestricted ? self : SQLiteSearchRepository(db: db, restriction: restriction, alwaysRestricted: true) }

    /// `AND` clause that removes documents of items in hidden folders and, while folders are locked, locked folders. Pushed into the query so a locked title is never returned, not only dropped later.
    static func folderGuard(documentAlias d: String, locked: Bool) -> String {
        func bad(_ x: String) -> String {
            "\(x).category_id IN (SELECT item_id FROM hidden_items WHERE kind='category')" + (locked ? " OR \(x).category_id IN (SELECT category_id FROM locked_categories)" : "")
        }
        return " AND NOT EXISTS (SELECT 1 FROM movies x1 WHERE x1.id=\(d).item_id AND (\(bad("x1"))))"
             + " AND NOT EXISTS (SELECT 1 FROM series x2 WHERE x2.id=\(d).item_id AND (\(bad("x2"))))"
             + " AND NOT EXISTS (SELECT 1 FROM channels x3 WHERE x3.id=\(d).item_id AND (\(bad("x3"))))"
    }

    func search(term: String, filters: SearchFilters, limit: Int = 200) throws -> [SearchHit] {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = SearchIndexer.ftsQuery(trimmed), !filters.kinds.isEmpty else { return [] }
        let norm = MetadataNormalizer.normalize(trimmed)

        var sql = """
            SELECT d.item_id, d.kind, d.source_id, d.title, d.category
            FROM catalog_fts f JOIN search_docs d ON d.id = f.rowid
            JOIN sources s ON s.id = d.source_id AND s.enabled = 1
            WHERE catalog_fts MATCH ?
            """
        var args: [(any SQLConvertible)?] = [match]
        let kinds = filters.kinds.map(\.rawValue).sorted()
        sql += " AND d.kind IN (\(kinds.map { _ in "?" }.joined(separator: ",")))"
        args += kinds.map { $0 as (any SQLConvertible)? }
        if let s = filters.sourceID { sql += " AND d.source_id=?"; args.append(s) }
        if let c = filters.category { sql += " AND d.category=?"; args.append(c) }
        if let l = filters.language { sql += " AND d.language=?"; args.append(l) }
        if let g = filters.genre { sql += " AND d.genre=?"; args.append(g) }
        sql += " AND d.item_id NOT IN (SELECT item_id FROM hidden_items)"
        let locked = alwaysRestricted || restriction?.isActive == true
        sql += Self.folderGuard(documentAlias: "d", locked: locked)
        // exact title, then title prefix, then BM25 relevance (title weighted highest)
        sql += " ORDER BY (d.normalized = ?) DESC, (d.normalized LIKE ? || '%') DESC, bm25(catalog_fts, 10.0, 6.0, 2.0, 1.0, 1.0, 0.5) LIMIT \(max(1, limit))"
        args.append(norm); args.append(norm)

        let found = try db.read { c in
            try c.query(sql, args) { r in
                SearchHit(itemID: r.string(0), kind: ContentKind(rawValue: r.string(1)) ?? .channel, sourceID: r.uuid(2) ?? UUID(),
                          title: r.string(3), category: r.optString(4))
            }
        }
        // Titles with a person of that name come after the titles named like it: a film called "Keanu" still comes before the films with Keanu Reeves.
        guard filters.category == nil, filters.language == nil, filters.genre == nil else { return found }
        let have = Set(found.map(\.itemID))
        let withPerson = PeopleIndex(db: db, restriction: restriction, alwaysRestricted: alwaysRestricted).hits(term: trimmed, kinds: filters.kinds, sourceID: filters.sourceID, limit: limit).filter { !have.contains($0.itemID) }
        return Array((found + withPerson).prefix(max(1, limit)))
    }

    func recordSearch(_ term: String) throws {
        let t = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2 else { return }
        try db.write { c in
            try c.execute("INSERT OR REPLACE INTO search_history(term, used_at) VALUES(?,?)", [t, Date()])
            try c.execute("DELETE FROM search_history WHERE term NOT IN (SELECT term FROM search_history ORDER BY used_at DESC LIMIT 30)")
        }
    }

    func recentSearches(limit: Int = 10) throws -> [String] {
        try db.read { try $0.query("SELECT term FROM search_history ORDER BY used_at DESC LIMIT ?", [limit]) { $0.string(0) } }
    }

    func forgetSearch(_ term: String) throws { try db.write { try $0.execute("DELETE FROM search_history WHERE term = ?", [term]) } }

    func clearSearchHistory() throws { try db.write { try $0.execute("DELETE FROM search_history") } }
}
