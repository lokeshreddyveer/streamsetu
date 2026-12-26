import Testing
import Foundation
@testable import REDDY

@Suite struct MemoryDefaultsTests {
    private func name() -> String { "memdefaults-\(UUID().uuidString)" }
    private var prefsFolder: String { NSHomeDirectory() + "/Library/Preferences" }

    @Test func valuesRoundTripThroughEveryAccessor() throws {
        let d = try #require(UserDefaults.test(suiteName: name()))
        d.set("a", forKey: "s"); d.set(3, forKey: "i"); d.set(1.5, forKey: "d"); d.set(true, forKey: "b")
        d.set(URL(string: "https://example.com/x")!, forKey: "u"); d.set(Data([1, 2]), forKey: "data")
        d.set(["x", "y"], forKey: "arr"); d.set(["k": 1], forKey: "dict")
        #expect(d.string(forKey: "s") == "a"); #expect(d.integer(forKey: "i") == 3); #expect(d.double(forKey: "d") == 1.5)
        #expect(d.bool(forKey: "b")); #expect(d.url(forKey: "u")?.absoluteString == "https://example.com/x")
        #expect(d.data(forKey: "data") == Data([1, 2])); #expect(d.stringArray(forKey: "arr") == ["x", "y"])
        #expect(d.dictionary(forKey: "dict")?["k"] as? Int == 1); #expect(d.object(forKey: "s") as? String == "a")
        d.removeObject(forKey: "s"); #expect(d.string(forKey: "s") == nil)
        #expect(d.integer(forKey: "missing") == 0); #expect(d.bool(forKey: "missing") == false)
    }

    @Test func aSuiteOpenedTwiceSeesTheSameValuesAndAnotherSuiteDoesNot() throws {
        let n = name()
        let a = try #require(UserDefaults.test(suiteName: n)), b = try #require(UserDefaults.test(suiteName: n)), other = try #require(UserDefaults.test(suiteName: name()))
        a.set("kept", forKey: "k")
        #expect(b.string(forKey: "k") == "kept")
        #expect(other.string(forKey: "k") == nil)
        a.removePersistentDomain(forName: n)
        #expect(b.string(forKey: "k") == nil)
    }

    @Test func registeredDefaultsAreTheFallbackAndWrittenValuesWin() throws {
        let d = try #require(UserDefaults.test(suiteName: name()))
        d.register(defaults: ["volume": 7, "mode": "auto"])
        #expect(d.integer(forKey: "volume") == 7)
        d.set(2, forKey: "volume")
        #expect(d.integer(forKey: "volume") == 2)
        #expect(d.dictionaryRepresentation()["mode"] as? String == "auto")
    }

    @Test func nothingIsWrittenToThePreferencesFolder() async throws {
        let n = name()
        let d = try #require(UserDefaults.test(suiteName: n))
        d.set("x", forKey: "k"); _ = d.synchronize()
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(!FileManager.default.fileExists(atPath: "\(prefsFolder)/\(n).plist"))
    }

    @Test func theAppsOwnPreferencesInATestRunAreInMemory() {
        #expect(TestIsolation.defaults is MemoryDefaults)
        #expect(!FileManager.default.fileExists(atPath: "\(prefsFolder)/reddy-isolated-\(ProcessInfo.processInfo.processIdentifier).plist"))
    }
}
