import Foundation
import CloudKit
import Security

struct ICloudStatus {
    var entitlementAvailable: Bool
    var accountDescription: String
}

actor ICloudSyncService {
    static let shared = ICloudSyncService()
    private let recordID = CKRecord.ID(recordName: "appearance-and-labels-v1")

    nonisolated static var hasEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil), let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-identifiers" as CFString, nil) else { return false }
        return (value as? [String])?.isEmpty == false
    }

    func status() async -> ICloudStatus {
        guard Self.hasEntitlement else { return ICloudStatus(entitlementAvailable: false, accountDescription: "This unsigned development build has no iCloud entitlement.") }
        do {
            let status = try await CKContainer.default().accountStatus()
            let text: String = switch status { case .available: "iCloud account available"; case .noAccount: "Sign in to iCloud"; case .restricted: "iCloud account restricted"; case .couldNotDetermine: "Could not determine iCloud status"; case .temporarilyUnavailable: "iCloud temporarily unavailable"; @unknown default: "Unknown iCloud status" }
            return ICloudStatus(entitlementAvailable: true, accountDescription: text)
        } catch { return ICloudStatus(entitlementAvailable: true, accountDescription: error.localizedDescription) }
    }

    func sync(_ local: CloudPreferences, lastSync: Date?) async throws -> CloudPreferences {
        try PremiumEntitlementService.shared.requirePremium(.sync)
        guard Self.hasEntitlement else { throw CKError(.notAuthenticated) }
        let database = CKContainer.default().privateCloudDatabase
        var record: CKRecord
        var payload = local
        do {
            record = try await database.record(for: recordID)
            guard let data = record["payload"] as? Data else { throw CKError(.invalidArguments) }
            let remote = try JSONDecoder().decode(CloudPreferences.self, from: data)
            if (record.modificationDate ?? .distantPast) > (lastSync ?? .distantPast) {
                payload.appearance = remote.appearance
            }
            payload.labels.merge(remote.labels) { $0.updatedAt >= $1.updatedAt ? $0 : $1 }
        } catch let error as CKError where error.code == .unknownItem {
            record = CKRecord(recordType: "SwitchSSHConfiguration", recordID: recordID)
        }
        record["payload"] = try JSONEncoder().encode(payload) as CKRecordValue
        record["modifiedAt"] = Date() as CKRecordValue
        _ = try await database.save(record)
        return payload
    }
}

/// A closed list of portable fields. Never encode the store, paths, SSH material or undo records.
struct CloudPreferences: Codable, Sendable {
    struct Label: Codable, Sendable {
        var name: String
        var updatedAt: Date
    }
    var appearance: AppearanceValues
    var labels: [String: Label]

    init(_ store: SwitchSSHStore) {
        appearance = AppearanceValues(store)
        labels = [:]
        for account in store.profiles {
            labels[account.id.uuidString] = Label(name: account.name, updatedAt: account.updatedAt)
        }
    }

    func apply(to store: inout SwitchSSHStore, original: CloudPreferences) {
        if AppearanceValues(store) == original.appearance { appearance.apply(to: &store) }
        for index in store.profiles.indices {
            let account = store.profiles[index]
            guard let label = labels[account.id.uuidString], label.updatedAt > account.updatedAt,
                  !label.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !store.profiles.contains(where: { $0.id != account.id && $0.name.caseInsensitiveCompare(label.name) == .orderedSame })
            else { continue }
            store.profiles[index].name = label.name
            store.profiles[index].updatedAt = label.updatedAt
        }
    }
}

struct AppearanceValues: Codable, Equatable, Sendable {
    let scheme: AppearancePreference
    let theme: AppTheme
    let material: WindowMaterialStyle
    let accent: AccentSelection
    let intensity: Double
    let size: Double
    let motion: Bool
    let style: AmbientAnimationStyle

    init(_ source: SwitchSSHStore) {
        scheme = source.appearance
        theme = source.theme
        material = source.materialStyle
        accent = source.accentSelection
        intensity = source.glassIntensity
        size = source.fontSize
        motion = source.ambientMotionEnabled
        style = source.ambientAnimation
    }

    func apply(to store: inout SwitchSSHStore) {
        store.appearance = scheme
        store.theme = theme
        store.materialStyle = material
        store.accentSelection = accent
        store.glassIntensity = max(0, min(1, intensity))
        store.fontSize = max(9, min(18, size))
        store.ambientMotionEnabled = motion
        store.ambientAnimation = style
    }
}
