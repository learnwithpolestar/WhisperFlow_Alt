import Foundation
import Security

/// Provider settings. Secrets live in the macOS Keychain; everything else (custom
/// provider URLs) lives in an owner-only file in Application Support.
enum AppSettingsStorage {
    /// The Keychain operations storage needs, injectable so tests never touch a real Keychain.
    struct SecretStore {
        var read: (String) -> String?
        var write: (String, String) -> Bool
        var delete: (String) -> Void
    }

    static let legacyAccount = "groq_api_key"
    static let secretAccounts: Set<String> = [legacyAccount, "transcription_api_key"]
    /// Written by earlier versions, which moved the main key out of the Keychain.
    static let fileMigrationKey = "keychain_migration_done"

    private static let bundleID = Bundle.main.bundleIdentifier ?? "so.notype"

    private static var settingsFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent(AppName.displayName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent(".settings")
    }

    // MARK: - Public API

    static func load(account: String) -> String? {
        load(account: account, from: settingsFileURL, secrets: keychain)
    }

    /// Returns false when the value could not be stored. A secret is never written to
    /// the settings file as a fallback.
    @discardableResult
    static func save(_ value: String, account: String) -> Bool {
        set(value, account: account, in: settingsFileURL, secrets: keychain)
    }

    @discardableResult
    static func delete(account: String) -> Bool {
        set(nil, account: account, in: settingsFileURL, secrets: keychain)
    }

    // MARK: - Storage rules

    static func load(account: String, from url: URL, secrets: SecretStore) -> String? {
        let settings = loadSettings(from: url)
        guard secretAccounts.contains(account) else { return settings[account] }

        // A key in the file is the newest choice made in an earlier version. Move it to
        // the Keychain, and clear the plaintext copy only once it reads back correctly.
        if let value = settings[account],
           !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if secrets.write(value, account), secrets.read(account) == value {
                removePlaintext(account: account, in: url)
            }
            return value
        }

        // An earlier version finished its migration and the key was then removed, so any
        // Keychain copy is stale. Forget the marker first so this can only happen once.
        if account == legacyAccount, settings[fileMigrationKey] != nil {
            if removePlaintext(account: account, in: url) { secrets.delete(account) }
            return nil
        }
        return secrets.read(account)
    }

    @discardableResult
    static func set(_ value: String?, account: String, in url: URL, secrets: SecretStore) -> Bool {
        guard secretAccounts.contains(account) else {
            var settings = loadSettings(from: url)
            settings[account] = value
            return writeSettings(settings, to: url)
        }
        if let value {
            guard secrets.write(value, account) else { return false }
        } else {
            secrets.delete(account)
        }
        return removePlaintext(account: account, in: url)
    }

    // MARK: - File I/O

    @discardableResult
    private static func removePlaintext(account: String, in url: URL) -> Bool {
        var settings = loadSettings(from: url)
        let hadValue = settings.removeValue(forKey: account) != nil
        let hadMarker = account == legacyAccount && settings.removeValue(forKey: fileMigrationKey) != nil
        return hadValue || hadMarker ? writeSettings(settings, to: url) : true
    }

    private static func loadSettings(from url: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return dict
    }

    private static func writeSettings(_ dict: [String: String], to url: URL) -> Bool {
        do {
            try JSONEncoder().encode(dict).write(to: url, options: [.atomic])
            // Restrict to owner-only read/write (0600)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Keychain

    private static let keychain = SecretStore(
        read: readFromKeychain, write: writeToKeychain, delete: deleteFromKeychain
    )

    private static func keychainQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: bundleID,
            kSecAttrAccount as String: account
        ]
    }

    private static func readFromKeychain(account: String) -> String? {
        var query = keychainQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func writeToKeychain(value: String, account: String) -> Bool {
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8)]
        let query = keychainQuery(account)
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        let item = query.merging(attributes) { _, new in new }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    private static func deleteFromKeychain(account: String) {
        SecItemDelete(keychainQuery(account) as CFDictionary)
    }
}
