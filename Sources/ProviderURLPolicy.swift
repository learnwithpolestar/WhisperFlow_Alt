import Foundation

/// API keys, audio and transcripts may only travel over TLS, except to this computer.
enum ProviderURLPolicy {
    static let message = "Provider URL must use https. Plain http is only allowed for localhost."

    static func allows(_ url: URL?) -> Bool {
        guard let url, let host = url.host?.lowercased(), !host.isEmpty else { return false }
        switch url.scheme?.lowercased() {
        case "https", "wss": return true
        case "http", "ws": return isLoopback(host)
        default: return false
        }
    }

    private static func isLoopback(_ host: String) -> Bool {
        ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }
}

struct InsecureProviderURLError: LocalizedError {
    var errorDescription: String? { ProviderURLPolicy.message }
}
