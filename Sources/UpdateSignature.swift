import Foundation
import Security

/// Checks that a downloaded update was signed by the same Apple developer team as the
/// running app. Builds without a team (local, ad hoc) can never update in place.
enum UpdateSignature {
    enum Failure: LocalizedError {
        case unsignedBuild
        case rejected(OSStatus)

        var errorDescription: String? {
            switch self {
            case .unsignedBuild:
                return "This copy was built locally, so it can't verify or install updates by itself."
            case .rejected(let status):
                return "The update's signature doesn't match this app, so it was not installed (code \(status))."
            }
        }
    }

    /// Nil unless both identifiers are plain, so neither can alter the requirement.
    static func requirement(bundleIdentifier: String, team: String) -> String? {
        let letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
        let teamCharacters = CharacterSet(charactersIn: letters)
        let identifierCharacters = CharacterSet(charactersIn: letters + ".-")
        guard team.count == 10, team.unicodeScalars.allSatisfy(teamCharacters.contains),
              !bundleIdentifier.isEmpty,
              bundleIdentifier.unicodeScalars.allSatisfy(identifierCharacters.contains) else { return nil }
        return "anchor apple generic and identifier \"\(bundleIdentifier)\""
            + " and certificate leaf[subject.OU] = \"\(team)\""
    }

    /// The team that signed the running app, or nil for local and ad hoc builds.
    static func currentTeam() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, SecCSFlags(), &staticCode) == errSecSuccess,
              let staticCode else { return nil }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(
            staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information
        ) == errSecSuccess, let values = information as? [String: Any] else { return nil }
        return values[kSecCodeInfoTeamIdentifier as String] as? String
    }

    static func currentRequirement() -> String? {
        guard let team = currentTeam(), let identifier = Bundle.main.bundleIdentifier else { return nil }
        return requirement(bundleIdentifier: identifier, team: team)
    }

    static func verify(appAt url: URL, requirement text: String) throws {
        var requirement: SecRequirement?
        var status = SecRequirementCreateWithString(text as CFString, SecCSFlags(), &requirement)
        guard status == errSecSuccess, let requirement else { throw Failure.rejected(status) }
        var code: SecStaticCode?
        status = SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &code)
        guard status == errSecSuccess, let code else { throw Failure.rejected(status) }
        let flags = SecCSFlags(
            rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate
        )
        status = SecStaticCodeCheckValidity(code, flags, requirement)
        guard status == errSecSuccess else { throw Failure.rejected(status) }
    }
}
