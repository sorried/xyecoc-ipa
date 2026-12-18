//
//  KeychainManager.swift
//  XyecocMail
//
//  Multi-account secure storage (up to 15 mailboxes). Each account's token is a
//  separate generic-password Keychain item keyed by email; an index item holds
//  the ordered list of emails and another marks the active account.
//
//  Backwards-compatible convenience accessors (`getToken`/`getEmail`) resolve to
//  the currently active account, so the rest of the app is unaffected.
//

import Foundation
import Security

final class KeychainManager {

    static let shared = KeychainManager()
    static let maxAccounts = 15

    private let service = "com.xyecoc.mail"
    private let indexKey = "accounts_index"   // JSON [String] of emails, insertion order
    private let activeKey = "active_email"
    private func tokenKey(_ email: String) -> String { "token:\(email)" }

    private init() {}

    // MARK: - Low-level SecItem access

    @discardableResult
    private func set(_ value: String?, account: String) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        guard let value else {
            let status = SecItemDelete(base as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let changes = [kSecValueData as String: data]
        let status = SecItemUpdate(base as CFDictionary, changes as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var attributes = base
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    private func get(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - Account index

    /// Ordered list of stored account emails.
    func accounts() -> [String] {
        guard let json = get(account: indexKey),
              let data = json.data(using: .utf8),
              let list = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return list
    }

    @discardableResult
    private func saveIndex(_ emails: [String]) -> Bool {
        guard let data = try? JSONEncoder().encode(emails),
              let json = String(data: data, encoding: .utf8) else { return false }
        return set(json, account: indexKey)
    }

    // MARK: - Active account

    func activeEmail() -> String? { get(account: activeKey) }
    @discardableResult
    func setActiveEmail(_ email: String?) -> Bool { set(email, account: activeKey) }

    // MARK: - Tokens

    func token(forEmail email: String) -> String? { get(account: tokenKey(email)) }

    func activeToken() -> String? {
        guard let email = activeEmail() else { return nil }
        return token(forEmail: email)
    }

    /// Add a new account or update an existing one's token.
    @discardableResult
    func upsertAccount(email: String, token: String) -> Bool {
        let list = accounts()
        let key = tokenKey(email)
        if list.contains(email) { return set(token, account: key) }
        guard list.count < Self.maxAccounts, set(token, account: key) else { return false }
        guard saveIndex(list + [email]) else {
            set(nil, account: key)
            return false
        }
        return true
    }

    /// Never redirect a delayed refresh to another mailbox or recreate a deleted token.
    func replaceActiveToken(_ expiredToken: String, with token: String) -> Bool {
        guard !expiredToken.isEmpty, !token.isEmpty, let email = activeEmail(),
              self.token(forEmail: email) == expiredToken else { return false }
        let match: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: tokenKey(email)
        ]
        let changes = [kSecValueData as String: Data(token.utf8)]
        guard SecItemUpdate(match as CFDictionary, changes as CFDictionary) == errSecSuccess,
              activeEmail() == email else { return false }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "token_refreshed_at")
        return true
    }

    func removeAccount(email: String) {
        set(nil, account: tokenKey(email))
        var list = accounts()
        list.removeAll { $0 == email }
        saveIndex(list)
        if activeEmail() == email {
            setActiveEmail(list.first)   // promote next account, or clear
        }
    }

    func clearAll() -> Bool {
        // Delete the whole mailbox service, including tokens absent from the index.
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    // MARK: - Convenience (active account) — keeps existing call sites working

    func getToken() -> String? { activeToken() }
    func getEmail() -> String? { activeEmail() }
    var isLoggedIn: Bool { !(activeToken() ?? "").isEmpty }
    var canAddAccount: Bool { accounts().count < Self.maxAccounts }
}
