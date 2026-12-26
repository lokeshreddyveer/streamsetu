import Foundation
@testable import StreamSetu

/// Keeps secrets in memory only, for the tests that build an `AppContainer`. It lives in the test bundle (the app's own copy exists only in Debug builds, so the tests could not be built in Release).
final class InMemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private var items: [String: Credentials] = [:]
    private let lock = NSLock()
    func save(_ credentials: Credentials, ref: String) throws { lock.lock(); items[ref] = credentials; lock.unlock() }
    func load(ref: String) throws -> Credentials? { lock.lock(); defer { lock.unlock() }; return items[ref] }
    func delete(ref: String) throws { lock.lock(); items[ref] = nil; lock.unlock() }
}
