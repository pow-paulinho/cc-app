import Foundation

/// A world that reads a key or the person's session, as a world may not.
enum Keys {
    static func read(_ store: any KeyStore) { // expect: names KeyStore
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword] // expect: names kSecClass | names kSecClassGenericPassword
        _ = SecItemCopyMatching(query as CFDictionary, nil) // expect: names SecItemCopyMatching
        _ = KeychainKeyStore.self // expect: names KeychainKeyStore
        _ = PersonSession.self // expect: names PersonSession
        _ = SessionStore.self // expect: names SessionStore
    }
}
