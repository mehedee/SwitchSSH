import Foundation

struct StoreMetadata: Codable, Hashable {
    var schemaVersion: Int
    var appVersion: String
    var appBuild: String
    var installationFingerprint: String
    var executableIdentifier: String
    var lastSavedAt: Date
}

struct StoredEnvelope: Codable {
    var metadata: StoreMetadata
    var store: SwitchSSHStore
}

struct RecoveryCandidate: Identifiable {
    let id = UUID()
    var envelope: StoredEnvelope
    var missingKeyPaths: [String]
    var missingRepositoryPaths: [String]
}

struct StoreLoadResult {
    var store: SwitchSSHStore
    var recoveryCandidate: RecoveryCandidate?
    var recoveredFromSnapshot: Bool
}

actor AppStorage {
    static let shared = AppStorage()
    private let fileManager: FileManager
    private let baseURL: URL
    private let fileURL: URL
    private let snapshotsURL: URL
    private let installationURL: URL
    private let sessionFingerprint: String

    init(fileManager: FileManager = .default, baseURL: URL? = nil) {
        self.fileManager = fileManager
        let applicationSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let base = baseURL ?? applicationSupport.appendingPathComponent("SwitchSSH", isDirectory: true)
        self.baseURL = base
        fileURL = base.appendingPathComponent("store.json")
        snapshotsURL = base.appendingPathComponent("Snapshots", isDirectory: true)
        let marker = base.appendingPathComponent("installation.json")
        installationURL = marker
        let existingMetadata = (try? Data(contentsOf: marker)).flatMap { try? JSONDecoder.storage.decode(StoreMetadata.self, from: $0) }
        sessionFingerprint = existingMetadata?.installationFingerprint ?? UUID().uuidString
        try? Self.secureDirectory(base, fileManager: fileManager)
        try? Self.secureDirectory(snapshotsURL, fileManager: fileManager)
    }

    var appDataPath: String { baseURL.path }
    var snapshotPath: String { snapshotsURL.path }

    func load() -> StoreLoadResult {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            writeInstallationMarker()
            return StoreLoadResult(store: SwitchSSHStore(), recoveryCandidate: nil, recoveredFromSnapshot: false)
        }

        if let envelope = decodeEnvelope(at: fileURL) {
            let needsReview = shouldReview(envelope.metadata)
            if needsReview {
                return StoreLoadResult(store: SwitchSSHStore(), recoveryCandidate: candidate(for: envelope), recoveredFromSnapshot: false)
            }
            writeInstallationMarker()
            return StoreLoadResult(store: envelope.store, recoveryCandidate: nil, recoveredFromSnapshot: false)
        }

        if let legacy = decodeLegacy(at: fileURL) {
            let envelope = StoredEnvelope(metadata: currentMetadata(), store: legacy)
            return StoreLoadResult(store: SwitchSSHStore(), recoveryCandidate: candidate(for: envelope), recoveredFromSnapshot: false)
        }

        if let snapshot = latestSnapshot() {
            return StoreLoadResult(store: SwitchSSHStore(), recoveryCandidate: candidate(for: snapshot), recoveredFromSnapshot: true)
        }
        return StoreLoadResult(store: SwitchSSHStore(), recoveryCandidate: nil, recoveredFromSnapshot: false)
    }

    func save(_ store: SwitchSSHStore) throws {
        try Self.secureDirectory(baseURL, fileManager: fileManager)
        try Self.secureDirectory(snapshotsURL, fileManager: fileManager)
        if RecoveryPreferenceService.automaticSnapshotsAllowed(for: store),
           fileManager.fileExists(atPath: fileURL.path), decodeEnvelope(at: fileURL) != nil {
            try snapshotCurrentStore()
        }
        let envelope = StoredEnvelope(metadata: currentMetadata(), store: store)
        try write(envelope, to: fileURL)
        writeInstallationMarker()
    }

    func enableRecovery(_ store: SwitchSSHStore) throws {
        try RecoveryPreferenceService.validateEnable()
        guard store.recoveryEnabled else { return }
        try Self.secureDirectory(baseURL, fileManager: fileManager)
        try Self.secureDirectory(snapshotsURL, fileManager: fileManager)
        let envelope = StoredEnvelope(metadata: currentMetadata(), store: store)
        try writeSnapshot(envelope)
        try write(envelope, to: fileURL)
        writeInstallationMarker()
    }

    func restore(_ candidate: RecoveryCandidate) throws -> SwitchSSHStore {
        try PremiumEntitlementService.shared.requirePremium(.recovery)
        try write(candidate.envelope, to: fileURL)
        writeInstallationMarker()
        return candidate.envelope.store
    }

    func startFresh(retaining candidate: RecoveryCandidate?) throws -> SwitchSSHStore {
        try PremiumEntitlementService.shared.requirePremium(.recovery)
        if let candidate, RecoveryPreferenceService.automaticSnapshotsAllowed(for: candidate.envelope.store) { try writeSnapshot(candidate.envelope) }
        let fresh = SwitchSSHStore()
        try write(StoredEnvelope(metadata: currentMetadata(), store: fresh), to: fileURL)
        writeInstallationMarker()
        return fresh
    }

    func permanentlyDeleteManagedData() throws -> SwitchSSHStore {
        try PremiumEntitlementService.shared.requirePremium(.recovery)
        if fileManager.fileExists(atPath: baseURL.path) { try fileManager.removeItem(at: baseURL) }
        let generated = fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/switchssh", isDirectory: true)
        if fileManager.fileExists(atPath: generated.path) { try fileManager.removeItem(at: generated) }
        try Self.secureDirectory(baseURL, fileManager: fileManager)
        try Self.secureDirectory(snapshotsURL, fileManager: fileManager)
        let fresh = SwitchSSHStore()
        try write(StoredEnvelope(metadata: currentMetadata(), store: fresh), to: fileURL)
        writeInstallationMarker()
        return fresh
    }

    func availableSnapshots() throws -> [RecoveryCandidate] {
        try PremiumEntitlementService.shared.requirePremium(.recovery)
        return unguardedSnapshots()
    }

    private func unguardedSnapshots() -> [RecoveryCandidate] {
        guard let urls = try? fileManager.contentsOfDirectory(at: snapshotsURL, includingPropertiesForKeys: nil) else { return [] }
        return urls.compactMap(decodeEnvelope).map(candidate).sorted { $0.envelope.metadata.lastSavedAt > $1.envelope.metadata.lastSavedAt }
    }

    private func candidate(for envelope: StoredEnvelope) -> RecoveryCandidate {
        let missingKeys = envelope.store.profiles.map(\.privateKeyPath).filter { !fileManager.fileExists(atPath: $0) }
        let missingRepositories = envelope.store.assignments.map(\.repositoryPath).filter { !fileManager.fileExists(atPath: $0) }
        return RecoveryCandidate(envelope: envelope, missingKeyPaths: missingKeys, missingRepositoryPaths: missingRepositories)
    }

    private func shouldReview(_ metadata: StoreMetadata) -> Bool {
        guard let data = try? Data(contentsOf: installationURL), let installed = try? JSONDecoder.storage.decode(StoreMetadata.self, from: data) else { return true }
        if installed.appVersion != currentMetadata().appVersion { return false }
        return installed.executableIdentifier != currentMetadata().executableIdentifier || installed.installationFingerprint != metadata.installationFingerprint
    }

    private func currentMetadata() -> StoreMetadata {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "development"
        let build = info["CFBundleVersion"] as? String ?? "0"
        let executable = Bundle.main.executableURL
        let attributes = executable.flatMap { try? fileManager.attributesOfItem(atPath: $0.path) }
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let identifier = "\(executable?.lastPathComponent ?? "SwitchSSH")-\(size)-\(Int(modified))"
        return StoreMetadata(schemaVersion: 6, appVersion: version, appBuild: build, installationFingerprint: sessionFingerprint, executableIdentifier: identifier, lastSavedAt: Date())
    }

    private func writeInstallationMarker() {
        try? write(currentMetadata(), to: installationURL)
    }

    private func snapshotCurrentStore() throws {
        guard let envelope = decodeEnvelope(at: fileURL) else { return }
        try writeSnapshot(envelope)
    }

    private func writeSnapshot(_ envelope: StoredEnvelope) throws {
        let formatter = ISO8601DateFormatter()
        let name = formatter.string(from: envelope.metadata.lastSavedAt).replacingOccurrences(of: ":", with: "-") + ".json"
        try write(envelope, to: snapshotsURL.appendingPathComponent(name))
        let snapshots = (try? fileManager.contentsOfDirectory(at: snapshotsURL, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for old in snapshots.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).dropFirst(5) { try? fileManager.removeItem(at: old) }
    }

    private func latestSnapshot() -> StoredEnvelope? {
        unguardedSnapshots().first?.envelope
    }

    private func decodeEnvelope(at url: URL) -> StoredEnvelope? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.storage.decode(StoredEnvelope.self, from: data)
    }

    private func decodeLegacy(at url: URL) -> SwitchSSHStore? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.storage.decode(SwitchSSHStore.self, from: data)
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        let data = try JSONEncoder.storage.encode(value)
        try data.write(to: url, options: [.atomic])
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func secureDirectory(_ url: URL, fileManager: FileManager) throws {
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }
}

private extension JSONEncoder {
    static var storage: JSONEncoder { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601; return encoder }
}

private extension JSONDecoder {
    static var storage: JSONDecoder { let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601; return decoder }
}
