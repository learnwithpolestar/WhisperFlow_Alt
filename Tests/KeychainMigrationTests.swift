import Foundation

enum KeychainMigrationTests {
    private final class FakeKeychain {
        var items: [String: String] = [:]
        var acceptsWrites = true

        var store: AppSettingsStorage.SecretStore {
            .init(
                read: { self.items[$0] },
                write: { value, account in
                    guard self.acceptsWrites else { return false }
                    self.items[account] = value
                    return true
                },
                delete: { self.items[$0] = nil }
            )
        }
    }

    static func run() {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: directory) }
        let url = directory.appendingPathComponent(".settings")
        let account = AppSettingsStorage.legacyAccount
        let marker = AppSettingsStorage.fileMigrationKey
        let keychain = FakeKeychain()

        func write(_ settings: [String: String]) throws {
            try JSONEncoder().encode(settings).write(to: url)
        }
        func contents() -> [String: String] {
            guard let data = try? Data(contentsOf: url),
                  let settings = try? JSONDecoder().decode([String: String].self, from: data) else {
                return ["unreadable": ""]
            }
            return settings
        }
        func load(_ name: String) -> String? {
            AppSettingsStorage.load(account: name, from: url, secrets: keychain.store)
        }

        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)

            // Plaintext keys move to the Keychain, replacing any stale copy.
            try write([account: "file-key", "transcription_api_key": "speech-key", marker: "true", "api_base_url": "url"])
            keychain.items[account] = "stale"
            TestSupport.expectEqual(load(account), "file-key")
            TestSupport.expectEqual(load("transcription_api_key"), "speech-key")
            TestSupport.expectEqual(keychain.items[account], "file-key")
            TestSupport.expectEqual(keychain.items["transcription_api_key"], "speech-key")
            TestSupport.expectEqual(contents(), ["api_base_url": "url"])
            TestSupport.expectEqual(load(account), "file-key")
            TestSupport.expectEqual(load("api_base_url"), "url")

            // A failed move keeps the only copy and still returns the key.
            try write([account: "file-key", marker: "true"])
            keychain.items = [:]
            keychain.acceptsWrites = false
            TestSupport.expectEqual(load(account), "file-key")
            TestSupport.expectEqual(contents()[account], "file-key")

            // A failed save is reported and never falls back to the file.
            try write([:])
            TestSupport.expect(!AppSettingsStorage.set("new-key", account: account, in: url, secrets: keychain.store), "Failed Keychain save must be reported")
            TestSupport.expectEqual(contents(), [:])
            keychain.acceptsWrites = true

            // A key removed in an earlier version stays removed, and a later key survives relaunch.
            try write([marker: "true"])
            keychain.items[account] = "stale"
            TestSupport.expect(load(account) == nil, "A removed key must not return")
            TestSupport.expect(keychain.items[account] == nil, "The stale Keychain copy must be deleted")
            TestSupport.expect(AppSettingsStorage.set("new-key", account: account, in: url, secrets: keychain.store), "Save should succeed")
            TestSupport.expectEqual(load(account), "new-key")
            TestSupport.expectEqual(contents(), [:])

            // Saving over a plaintext key removes it, and deleting clears the Keychain.
            try write([account: "old", marker: "true"])
            AppSettingsStorage.set("newest", account: account, in: url, secrets: keychain.store)
            TestSupport.expectEqual(load(account), "newest")
            TestSupport.expectEqual(contents(), [:])
            AppSettingsStorage.set(nil, account: account, in: url, secrets: keychain.store)
            TestSupport.expect(load(account) == nil, "Deleted key must not return")

            // Ordinary settings stay in the owner-only file.
            AppSettingsStorage.set("other", account: "other-setting", in: url, secrets: keychain.store)
            TestSupport.expectEqual(load("other-setting"), "other")
            TestSupport.expect(keychain.items["other-setting"] == nil, "Ordinary settings must not reach the Keychain")
            let attributes = try files.attributesOfItem(atPath: url.path)
            TestSupport.expectEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        } catch {
            TestSupport.expect(false, "Could not create or inspect synthetic settings files")
        }
    }
}
