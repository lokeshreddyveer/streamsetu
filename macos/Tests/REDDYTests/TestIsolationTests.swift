import Testing
import Foundation
@testable import REDDY

/// The guarantee behind every other test: a test process (however it was started, with or without STREAMSETU_TESTING) never resolves, reads or writes the person's real storage.
struct TestIsolationTests {
    private var realLibrary: String { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library").standardizedFileURL.path }

    @Test func aTestProcessIsRecognisedWithoutAnySetting() {
        #expect(TestIsolation.isIsolated)
        #expect(ProcessInfo.processInfo.environment["STREAMSETU_TESTING"] != nil || TestIsolation.isIsolated, "isolation must not depend on the variable")
    }

    @MainActor @Test func everyResolvedLocationIsAThrowawayOne() {
        let places: [(String, URL)] = [("applicationSupport", StorageService.applicationSupport), ("caches", StorageService.caches), ("userCaches", StorageService.userCaches), ("logs", StorageService.logs),
                                       ("database", StorageService.databaseDirectory), ("music", MusicStorage.root), ("musicHub", MusicHub.supportDirectory), ("podcast", PodcastCatalogService.defaultDirectory)]
        for (name, url) in places {
            #expect(TestIsolation.isContained(url), "\(name) resolved to \(url.path)")
            #expect(!url.standardizedFileURL.path.hasPrefix(realLibrary), "\(name) is inside the real Library: \(url.path)")
        }
    }

    @Test func containmentRefusesTheRealFoldersAndAcceptsTemporaryOnes() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(!TestIsolation.isContained(home.appendingPathComponent("Library/Application Support/REDDY/Music/queue.json")))
        #expect(!TestIsolation.isContained(home.appendingPathComponent("Library/Caches/REDDY")))
        #expect(!TestIsolation.isContained(URL(fileURLWithPath: "/Users/someone/Documents")))
        #expect(!TestIsolation.isContained(URL(fileURLWithPath: "/tmp/../Users/x")), "a path that climbs out of the temporary folder is not inside it")
        #expect(TestIsolation.isContained(FileManager.default.temporaryDirectory.appendingPathComponent("reddy-x")))
    }

    @Test func thePreferencesAreAThrowawaySuiteNotTheRealOnes() {
        #expect(UserDefaults.app !== UserDefaults.standard)
        let key = "isolation.probe.\(UUID().uuidString)"
        UserDefaults.app.set(true, forKey: key)
        #expect(UserDefaults.standard.object(forKey: key) == nil, "a value written through the app's preferences never reaches the shared domain")
        UserDefaults.app.removeObject(forKey: key)
    }

    @Test func theKeychainServicesAreNotTheRealOnes() {
        #expect(Mirror(reflecting: KeychainManager()).children.contains { $0.label == "service" && ($0.value as? String)?.hasSuffix(".isolated-test") == true })
        #expect(Mirror(reflecting: KeychainSecretStore()).children.contains { $0.label == "service" && ($0.value as? String)?.hasSuffix(".isolated-test") == true })
    }

    @Test func aHubGivenAFolderKeepsItsPlayerStateThere() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("isolation-hub-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "isolation.hub.\(UUID().uuidString)"
        defer { UserDefaults.test(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let hub = await MainActor.run { MusicHub(directory: dir, defaults: UserDefaults.test(suiteName: suite)!) }
        let stateDir = await MainActor.run { Mirror(reflecting: hub.player).children.first { $0.label == "stateDirectory" }?.value as? URL }
        #expect(stateDir?.standardizedFileURL.path == dir.standardizedFileURL.path)
    }

    /// No source file may reach for a real location or the shared preferences directly; everything goes through `StorageService`, `TestIsolation` and `UserDefaults.app`.
    @Test func noSourceFileBypassesTheCentralLocations() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/REDDY")
        let allowed: Set<String> = ["Services/TestIsolation.swift", "Services/StorageService.swift", "Services/CrashReports.swift", "Services/Music/Core/MusicStorage.swift"]
        let forbidden = ["UserDefaults.standard", ".applicationSupportDirectory", ".cachesDirectory", "homeDirectoryForCurrentUser", "NSHomeDirectory()", "NSSearchPathForDirectoriesInDomains"]
        var hits: [String] = []
        let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
        for case let url as URL in en where url.pathExtension == "swift" {
            let rel = String(url.path.dropFirst(root.path.count + 1))
            guard !allowed.contains(rel) else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            for token in forbidden where text.contains(token) { hits.append("\(rel): \(token)") }
        }
        #expect(hits.isEmpty, "bypasses: \(hits)")
    }

    @Test func theLegacyFolderMigrationNeverRunsWhileIsolated() {
        #expect(MusicStorage.legacyRoot == nil)
    }
}
