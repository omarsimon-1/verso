import Foundation
import LocalAuthentication
import Security

/// Opt-in Touch ID unlock backed by LocalAuthentication + legacy login Keychain.
///
/// Ad-hoc signed macOS apps cannot use the Data Protection Keychain / Secure Enclave
/// access groups (`errSecMissingEntitlement`), so Touch ID is enforced by evaluating
/// `LAContext` before reading a login Keychain item scoped to the vault ID.
public enum TouchIDStore {
    private static let service = "app.verso.mac.touchid"

    public static var isBiometryAvailable: Bool {
        let ctx = LAContext()
        var err: NSError?
        return ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
    }

    public static var biometryLabel: String {
        let ctx = LAContext()
        var err: NSError?
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
        switch ctx.biometryType {
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        case .faceID: return "Face ID"
        default: return "Touch ID"
        }
    }

    public static func hasStoredPassword(account: String) -> Bool {
        guard !account.isEmpty else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: false,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    public static func savePassword(_ password: String, account: String) -> Bool {
        guard !account.isEmpty, let data = password.data(using: .utf8) else { return false }
        deletePassword(account: account)
        let attrs: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "Verso Journal (\(account.prefix(10)))",
            kSecValueData as String: data,
        ]
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }

    public static func deletePassword(account: String) {
        guard !account.isEmpty else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    public static func readPassword(account: String) -> String? {
        guard !account.isEmpty else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func authenticateAndLoadPassword(account: String) async -> String? {
        guard isBiometryAvailable, hasStoredPassword(account: account) else { return nil }
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Use Password"
        do {
            let ok = try await ctx.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: "Unlock your Verso journal"
            )
            guard ok else { return nil }
            return readPassword(account: account)
        } catch {
            return nil
        }
    }
}
