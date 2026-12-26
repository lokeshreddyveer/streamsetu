import Foundation
import Testing
@testable import REDDY

@Suite("Identity backfill in batches") struct IdentityBackfillCursorTests {
    @Test func aRunInSmallBatchesCoversEveryRowOnceAndEnds() throws {
        let db = try TestSupport.makeDB()
        let s = try TestSupport.makeSource(db, name: "A")
        let cat = CatalogCategory(id: "c", sourceID: s.id, kind: .movie, providerID: "c", name: "ENGLISH", sortOrder: 0)
        let movies = (0..<11).map { TestSupport.movie(s, "m\($0)", "Film Number \($0) (200\($0 % 10))", year: 2000 + $0 % 10) }
        _ = try CatalogIndexer(db: db).commitMovies(source: s, categories: [cat], movies: movies)
        try db.write { try $0.execute("DELETE FROM content_identity") }
        let store = IdentityStore(db: db)
        var cursors: [String: String] = [:]
        var batches: [Int] = []
        while true {
            let n = try store.backfill(batch: 4, cursors: &cursors)
            if n == 0 { break }
            batches.append(n)
            #expect(batches.count < 10)
        }
        #expect(batches == [4, 4, 3])
        #expect(try db.read { try $0.scalarInt("SELECT COUNT(*) FROM content_identity") } == 11)
        // The plain call still finishes a library in one go.
        try db.write { try $0.execute("DELETE FROM content_identity") }
        #expect(try store.backfill(batch: 100) == 11)
    }
}
