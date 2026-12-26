import Foundation

// Section loaders for a person page, in the entity model's protocol (section 4.4): each runs once per entity however many views hold it, reports
// partial results, and is cancelled when the last lease goes. They read the graph only through the store handed to them.

/// The header's data and the role summary: what the page needs for its first paint after the entity row.
struct MusicPersonProfile: Hashable, Sendable {
    var header: MusicPersonHeaderData
    var roles: MusicPersonRoleSummary
}

struct MusicPersonProfileLoader: MusicEntitySectionLoader {
    static let sectionKey = "person.profile"
    var key: String { Self.sectionKey }

    func load(entity: MusicEntityID, store: any MusicGraphStoring, report: MusicSectionReporter) async throws -> MusicSectionResult {
        guard let snap = try await store.entity(entity) else { return MusicSectionResult() }
        let aliases = (try? await store.aliases(of: entity)) ?? []
        let ids = (try? await store.externalIDs(of: entity)) ?? []
        let header = MusicPersonHeaderData.build(snapshot: snap, aliases: aliases, externalIDs: ids)
        await report.partial(MusicSectionResult(items: [MusicPersonProfile(header: header, roles: .empty)]))
        try Task.checkCancellation()
        let reader = await MusicPersonReaderPool.shared.reader(store: store, person: entity)
        let roles = await reader.roleSummary()
        return MusicSectionResult(items: [MusicPersonProfile(header: header, roles: roles)])
    }
}

/// One role's sections.
struct MusicPersonViewLoader: MusicEntitySectionLoader {
    let view: MusicPersonView
    static func key(_ v: MusicPersonView) -> String { "person.view." + v.rawValue }
    var key: String { Self.key(view) }

    func load(entity: MusicEntityID, store: any MusicGraphStoring, report: MusicSectionReporter) async throws -> MusicSectionResult {
        let reader = await MusicPersonReaderPool.shared.reader(store: store, person: entity)
        let v = view
        let result = try await reader.build(v) { partial in
            guard !partial.isEmpty else { return }
            await report.partial(MusicSectionResult(items: [partial]))
        }
        return MusicSectionResult(items: result.isEmpty ? [] : [result])
    }
}

/// Members of a group (only when a source listed them) or the groups a person belongs to.
struct MusicPersonGroupLoader: MusicEntitySectionLoader {
    static let sectionKey = "person.groups"
    var key: String { Self.sectionKey }

    func load(entity: MusicEntityID, store: any MusicGraphStoring, report: MusicSectionReporter) async throws -> MusicSectionResult {
        let reader = await MusicPersonReaderPool.shared.reader(store: store, person: entity)
        let items: [MusicPersonSection]
        if entity.kind == .group { items = [MusicPersonSection(.members, await reader.membersOfGroup()), MusicPersonSection(.soloCareers, await reader.soloCareers())] }
        else { items = [MusicPersonSection(.memberOf, await reader.groupsOfPerson())] }
        let influence = [MusicPersonSection(.influencedBy, await reader.influences()), MusicPersonSection(.influenced, await reader.influenced())]
        return MusicSectionResult(items: (items + influence).filter { !$0.entries.isEmpty })
    }
}

/// One reader per person while the graph has not been written to. The profile, each role view and the groups section of one page all read the same credits and
/// the same snapshots; a reader caches them, so sharing it means they are read once per page instead of once per section. A write to the graph changes the
/// revision and the next section gets a new reader, so nothing stale is shown. A store that cannot report a revision always gets a new reader.
actor MusicPersonReaderPool {
    static let shared = MusicPersonReaderPool()
    static let maxAge: TimeInterval = 30
    static let capacity = 6

    private struct Entry { var reader: MusicPersonReader; var rev: Int; var made: Date; var store: ObjectIdentifier }
    private var entries: [MusicEntityID: Entry] = [:]

    func reader(store: any MusicGraphStoring, person: MusicEntityID, now: Date = Date()) async -> MusicPersonReader {
        guard let rev = await store.graphRevision() else { return MusicPersonReader(store: store, person: person) }
        let sid = ObjectIdentifier(store as AnyObject)
        if let e = entries[person], e.rev == rev, e.store == sid, now >= e.made, now.timeIntervalSince(e.made) < Self.maxAge { return e.reader }
        let r = MusicPersonReader(store: store, person: person)
        entries[person] = Entry(reader: r, rev: rev, made: now, store: sid)
        if entries.count > Self.capacity, let oldest = entries.min(by: { $0.value.made < $1.value.made })?.key { entries[oldest] = nil }
        return r
    }
}
