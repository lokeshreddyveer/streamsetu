import Foundation
import Testing
@testable import REDDY

@Suite("Person reader pool") struct PersonReaderPoolTests {
    private typealias T = GraphTestSupport

    @Test func sectionsOfOnePageShareOneReaderUntilTheGraphIsWritten() async throws {
        let (s, dir) = T.makeStore(); defer { T.cleanup(dir) }
        let p = try await s.upsert(T.person("Someone", ids: [ExternalID(.wikidata, "Q10")])).id
        let pool = MusicPersonReaderPool()
        let a = await pool.reader(store: s, person: p)
        let b = await pool.reader(store: s, person: p)
        #expect(a === b)
        // A write changes the revision, so the next section reads fresh data.
        _ = try await s.upsert(T.person("Another", ids: [ExternalID(.wikidata, "Q11")]))
        let c = await pool.reader(store: s, person: p)
        #expect(c !== a)
    }

    @Test func aReaderIsNotKeptPastItsAgeOrAcrossStores() async throws {
        let (s, dir) = T.makeStore(); defer { T.cleanup(dir) }
        let (s2, dir2) = T.makeStore(); defer { T.cleanup(dir2) }
        let p = try await s.upsert(T.person("Someone", ids: [ExternalID(.wikidata, "Q10")])).id
        let pool = MusicPersonReaderPool()
        let t0 = Date()
        let a = await pool.reader(store: s, person: p, now: t0)
        let old = await pool.reader(store: s, person: p, now: t0.addingTimeInterval(MusicPersonReaderPool.maxAge + 1))
        #expect(old !== a)
        let other = await pool.reader(store: s2, person: p, now: t0.addingTimeInterval(MusicPersonReaderPool.maxAge + 2))
        #expect(other !== old)
    }

    @Test func aStoreWithoutARevisionAlwaysGetsANewReader() async throws {
        let w = try await PersonWorld.make()
        let pool = MusicPersonReaderPool()
        let a = await pool.reader(store: w.store, person: w.mukesh)
        let b = await pool.reader(store: w.store, person: w.mukesh)
        #expect(a !== b)
    }
}
