import Foundation

/// Thin convenience over a `CredentialStore` for creating references and cleaning up.
struct SecureStorage: Sendable {
    let store: CredentialStore

    func newReference() -> String { "src-" + UUID().uuidString.lowercased() }

    func save(_ c: Credentials, ref: String? = nil) throws -> String {
        let r = ref ?? newReference()
        try store.save(c, ref: r)
        return r
    }

    func credentials(for source: PlaylistSource) -> Credentials? {
        guard let ref = source.credentialRef else { return nil }
        do {
            let found = try store.load(ref: ref)
            if found == nil { Trace.log("no saved login for \(source.type.rawValue) source (the Keychain has no item for it)") }
            return found
        }
        catch {
            // A login that could not be read looks the same as one that was never saved; the log says which, so a Keychain refusal is not mistaken for a missing login.
            Trace.log("login read failed for \(source.type.rawValue) source: \((error as? KeychainError).map { "Keychain status \($0.status)" } ?? error.localizedDescription)")
            return nil
        }
    }

    func remove(ref: String?) { if let ref { try? store.delete(ref: ref) } }
}
