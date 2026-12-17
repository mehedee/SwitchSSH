import Foundation
import LocalAuthentication
import Security
import CryptoKit

enum SecurityService {
    private static let service = "com.workerslab.switchssh.app-lock"
    private static let legacyService = "com.mehedee.switchssh.app-lock"
    private static let account = "recovery-passcode"

    static func biometricAvailability() -> String {
        let context = LAContext(); var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else { return "Touch ID unavailable; recovery passcode will be used." }
        return context.biometryType == .touchID ? "Touch ID available" : "Biometric authentication available"
    }

    enum AuthenticationResult: Equatable { case success, cancelled, unavailable, failed(String) }

    static func authenticate(reason: String) async -> AuthenticationResult {
        let context = LAContext(); context.localizedCancelTitle = "Use Passcode"
        var availabilityError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &availabilityError) else { return .unavailable }
        do { return try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) ? .success : .failed("Authentication was not accepted.") }
        catch let error as LAError {
            if [.userCancel, .appCancel, .systemCancel].contains(error.code) { return .cancelled }
            return .failed(error.localizedDescription)
        } catch { return .failed(error.localizedDescription) }
    }

    static func savePasscode(_ passcode: String) throws {
        try PremiumEntitlementService.shared.requirePremium(.security)
        let salt = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
        let digest = hash(passcode, salt: salt)
        let data = salt + digest
        SecItemDelete(query(service: service) as CFDictionary)
        SecItemDelete(query(service: legacyService) as CFDictionary)
        var values = query(); values[kSecValueData as String] = data
        let status = SecItemAdd(values as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func verifyPasscode(_ passcode: String) -> Bool {
        guard let data = storedPasscodeData(), data.count == 64 else { return false }
        return Data(hash(passcode, salt: data.prefix(32))) == data.suffix(32)
    }

    static func removePasscode() throws {
        try PremiumEntitlementService.shared.requirePremium(.security)
        SecItemDelete(query(service: service) as CFDictionary)
        SecItemDelete(query(service: legacyService) as CFDictionary)
    }
    private static func hash(_ passcode: String, salt: Data) -> Data { Data(SHA256.hash(data: salt + Data(passcode.utf8))) }
    private static func query(service: String = service) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account] }
    private static func storedPasscodeData() -> Data? {
        for candidate in [service, legacyService] {
            var q = query(service: candidate); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data {
                return data
            }
        }
        return nil
    }
}
