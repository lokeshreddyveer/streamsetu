import Foundation

#if DEBUG
/// A preferences store that never touches the disk. Test runs and automation sessions use it instead of `UserDefaults(suiteName:)`, because every suite name
/// becomes a plist in ~/Library/Preferences and a domain the preferences daemon keeps open (hundreds of per-test suites once ran it out of file handles).
/// Suites with the same name share one store inside the process, like real suites do, so a test can open the same suite twice to simulate a relaunch.
/// Debug builds only; nothing here is part of a release.
final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stores: [String: [String: Any]] = [:]
    nonisolated(unsafe) private static var registered: [String: [String: Any]] = [:]

    private let name: String
    init(name: String) { self.name = name; super.init(suiteName: nil)! }
    // `init?(suiteName:)` of the superclass would open the real domain, so it is closed off.
    override init?(suiteName suitename: String?) { fatalError("use MemoryDefaults(name:)") }

    /// Number of suites held in memory (for tests).
    static var suiteCount: Int { lock.lock(); defer { lock.unlock() }; return stores.count }

    private func read(_ key: String) -> Any? {
        Self.lock.lock(); defer { Self.lock.unlock() }
        return Self.stores[name]?[key] ?? Self.registered[name]?[key]
    }
    private func write(_ value: Any?, _ key: String) {
        Self.lock.lock()
        var s = Self.stores[name] ?? [:]
        if let value { s[key] = value } else { s.removeValue(forKey: key) }
        Self.stores[name] = s
        Self.lock.unlock()
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: self)
    }

    override func object(forKey defaultName: String) -> Any? { read(defaultName) }
    override func set(_ value: Any?, forKey defaultName: String) { write(value, defaultName) }
    override func set(_ value: Int, forKey defaultName: String) { write(value, defaultName) }
    override func set(_ value: Float, forKey defaultName: String) { write(value, defaultName) }
    override func set(_ value: Double, forKey defaultName: String) { write(value, defaultName) }
    override func set(_ value: Bool, forKey defaultName: String) { write(value, defaultName) }
    override func set(_ url: URL?, forKey defaultName: String) { write(url.map { try! NSKeyedArchiver.archivedData(withRootObject: $0 as NSURL, requiringSecureCoding: true) }, defaultName) }
    override func removeObject(forKey defaultName: String) { write(nil, defaultName) }
    override func setValue(_ value: Any?, forKey key: String) { write(value, key) }
    override func value(forKey key: String) -> Any? { read(key) }

    override func string(forKey defaultName: String) -> String? { read(defaultName) as? String }
    override func array(forKey defaultName: String) -> [Any]? { read(defaultName) as? [Any] }
    override func dictionary(forKey defaultName: String) -> [String: Any]? { read(defaultName) as? [String: Any] }
    override func data(forKey defaultName: String) -> Data? { read(defaultName) as? Data }
    override func stringArray(forKey defaultName: String) -> [String]? { read(defaultName) as? [String] }
    override func integer(forKey defaultName: String) -> Int { (read(defaultName) as? NSNumber)?.intValue ?? Int(read(defaultName) as? String ?? "") ?? 0 }
    override func float(forKey defaultName: String) -> Float { (read(defaultName) as? NSNumber)?.floatValue ?? 0 }
    override func double(forKey defaultName: String) -> Double { (read(defaultName) as? NSNumber)?.doubleValue ?? Double(read(defaultName) as? String ?? "") ?? 0 }
    override func bool(forKey defaultName: String) -> Bool {
        if let n = read(defaultName) as? NSNumber { return n.boolValue }
        if let s = read(defaultName) as? String { return ["yes", "true", "1"].contains(s.lowercased()) }
        return false
    }
    override func url(forKey defaultName: String) -> URL? {
        if let d = read(defaultName) as? Data, let u = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSURL.self, from: d) { return u as URL }
        if let s = read(defaultName) as? String { return URL(string: s) }
        return nil
    }

    override func register(defaults registrationDictionary: [String: Any]) {
        Self.lock.lock(); defer { Self.lock.unlock() }
        Self.registered[name, default: [:]].merge(registrationDictionary) { _, new in new }
    }
    override func dictionaryRepresentation() -> [String: Any] {
        Self.lock.lock(); defer { Self.lock.unlock() }
        return (Self.registered[name] ?? [:]).merging(Self.stores[name] ?? [:]) { _, new in new }
    }
    override func persistentDomain(forName domainName: String) -> [String: Any]? {
        Self.lock.lock(); defer { Self.lock.unlock() }
        return Self.stores[domainName]
    }
    override func setPersistentDomain(_ domain: [String: Any], forName domainName: String) {
        Self.lock.lock(); Self.stores[domainName] = domain; Self.lock.unlock()
    }
    override func removePersistentDomain(forName domainName: String) {
        Self.lock.lock(); Self.stores.removeValue(forKey: domainName); Self.lock.unlock()
    }
    override func synchronize() -> Bool { true }
    override func addSuite(named suiteName: String) {}
    override func removeSuite(named suiteName: String) {}
}
#endif

extension UserDefaults {
    /// A preferences suite for tests and automation: in memory in a Debug build (no plist, no daemon domain), a real suite otherwise.
    static func test(suiteName: String?) -> UserDefaults? {
        #if DEBUG
        guard let suiteName else { return nil }
        // Only in a test run or an automation session: anywhere else this is an ordinary suite, so normal persistence can never be replaced by accident.
        return TestIsolation.isIsolated ? MemoryDefaults(name: suiteName) : UserDefaults(suiteName: suiteName)
        #else
        return UserDefaults(suiteName: suiteName)
        #endif
    }
}
