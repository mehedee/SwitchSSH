import Foundation

enum PremiumFeature: String, CaseIterable, Codable, Identifiable {
    case sync = "Sync"
    case security = "Security"
    case recovery = "Recovery"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .sync: "icloud.fill"
        case .security: "lock.shield.fill"
        case .recovery: "clock.arrow.circlepath"
        }
    }
}

enum PremiumEntitlementError: LocalizedError, Equatable {
    case invalidActivationCode
    case premiumRequired(PremiumFeature)

    var errorDescription: String? {
        switch self {
        case .invalidActivationCode: "The activation code is incorrect. Enter it exactly as provided."
        case .premiumRequired(let feature): "\(feature.rawValue) requires \(BrandingService.displayName) Premium."
        }
    }
}

/// Process-wide entitlement boundary used by UI models and protected services.
/// Only the Boolean entitlement is persisted; activation input is never stored.
final class PremiumEntitlementService: @unchecked Sendable {
    static let shared = PremiumEntitlementService()
    private let lock = NSLock()
    private var unlocked = false

    private init() {}

    func configure(isUnlocked: Bool) { lock.lock(); unlocked = isUnlocked; lock.unlock() }
    func isUnlocked() -> Bool { lock.lock(); defer { lock.unlock() }; return unlocked }

    @discardableResult
    func unlock(withCode code: String) throws -> Bool {
        guard Self.constantTimeActivationMatch(code) else { throw PremiumEntitlementError.invalidActivationCode }
        lock.lock(); unlocked = true; lock.unlock()
        return true
    }

    func requirePremium(_ feature: PremiumFeature) throws {
        guard isUnlocked() else { throw PremiumEntitlementError.premiumRequired(feature) }
    }

    private static func constantTimeActivationMatch(_ candidate: String) -> Bool {
        // UTF-8 bytes for the activation value. Avoids retaining submitted text
        // or placing it in logs, persistence, analytics, or error messages.
        let expected: [UInt8] = [83, 97, 118, 101, 77, 101]
        let supplied = Array(candidate.utf8)
        let count = max(expected.count, supplied.count)
        var difference = UInt64(expected.count ^ supplied.count)
        for index in 0..<count {
            let left = index < expected.count ? expected[index] : 0
            let right = index < supplied.count ? supplied[index] : 0
            difference |= UInt64(left ^ right)
        }
        return difference == 0
    }
}

enum BrandingService {
    static var displayName: String {
        PremiumEntitlementService.shared.isUnlocked() ? "SwitchSSH+" : "SwitchSSH"
    }

    /// Applies runtime product branding only to user-facing copy.
    static func text(_ source: String) -> String {
        source.replacingOccurrences(of: "SwitchSSH", with: displayName)
    }
}

enum RecoveryPreferenceService {
    static func validateEnable() throws { try PremiumEntitlementService.shared.requirePremium(.recovery) }
    static func automaticSnapshotsAllowed(for store: SwitchSSHStore) -> Bool {
        store.premiumUnlocked && store.recoveryEnabled && PremiumEntitlementService.shared.isUnlocked()
    }
}
