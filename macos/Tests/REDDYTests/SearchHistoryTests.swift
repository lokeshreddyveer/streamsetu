import Testing
import Foundation
@testable import REDDY

@Suite struct SearchHistoryTests {
    @Test func keepsNewestFirstForgetsOneAndClears() throws {
        let repo = SQLiteSearchRepository(db: try TestSupport.makeDB())
        try repo.recordSearch("matrix")
        try repo.recordSearch("a")                       // too short to keep
        Thread.sleep(forTimeInterval: 0.01)
        try repo.recordSearch("news")
        #expect(try repo.recentSearches(limit: 8) == ["news", "matrix"])
        try repo.forgetSearch("news")
        #expect(try repo.recentSearches(limit: 8) == ["matrix"])
        try repo.clearSearchHistory()
        #expect(try repo.recentSearches(limit: 8).isEmpty)
    }

    @Test func holdsAtMostThirty() throws {
        let repo = SQLiteSearchRepository(db: try TestSupport.makeDB())
        for i in 0..<40 { try repo.recordSearch("term \(i)"); Thread.sleep(forTimeInterval: 0.002) }
        #expect(try repo.recentSearches(limit: 100).count == 30)
        #expect(try repo.recentSearches(limit: 1) == ["term 39"])
    }
}
