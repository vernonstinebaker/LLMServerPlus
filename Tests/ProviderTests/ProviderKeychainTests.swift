import Foundation
import Testing
import Providers

@Suite("ProviderKeychain Tests")
struct ProviderKeychainTests {
    @Test("store retrieve exists and delete")
    func storeRetrieveDelete() throws {
        let provider = "test-\(UUID().uuidString)"
        let key = "secret-key"

        defer { try? ProviderKeychain.delete(for: provider) }

        try ProviderKeychain.store(key, for: provider)

        #expect(ProviderKeychain.exists(for: provider))
        #expect(try ProviderKeychain.retrieve(for: provider) == key)

        try ProviderKeychain.delete(for: provider)
        #expect(!ProviderKeychain.exists(for: provider))
    }

    @Test("retrieve missing key throws notFound")
    func missingKeyThrowsNotFound() {
        let provider = "missing-\(UUID().uuidString)"

        #expect(throws: KeychainError.self) {
            _ = try ProviderKeychain.retrieve(for: provider)
        }
    }

    @Test("delete missing key does not throw")
    func deleteMissingKeyDoesNotThrow() throws {
        let provider = "missing-delete-\(UUID().uuidString)"
        try ProviderKeychain.delete(for: provider)
        #expect(!ProviderKeychain.exists(for: provider))
    }
}
