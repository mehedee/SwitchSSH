import CryptoKit
import Foundation

enum SSHKeyOwnership: String, Codable, CaseIterable {
    case systemManaged
    case appManaged

    var title: String { self == .appManaged ? "App Managed" : "System Managed" }
}

enum SSHKeyManagementError: LocalizedError, Equatable {
    case systemKeyProtected
    case missingFingerprint
    case missingKey
    case keyFileChanged
    case missingPublicKey
    case invalidPublicKey
    case mismatchedPublicKey
    case operationFailed(String)

    var errorDescription: String? {
        switch self {
        case .systemKeyProtected: "System Managed keys cannot be deleted or rotated by \(BrandingService.displayName)."
        case .missingFingerprint: "The key fingerprint could not be determined safely."
        case .missingKey: "The SSH key no longer exists."
        case .keyFileChanged: "The key file changed since the last scan. Refresh and review it before continuing."
        case .missingPublicKey: "The matching public key file is missing. Nothing was copied."
        case .invalidPublicKey: "The public key file is not a valid SSH public key. Nothing was copied."
        case .mismatchedPublicKey: "The public key file does not match this private key. Nothing was copied."
        case .operationFailed(let detail): detail
        }
    }
}

actor SSHKeyManagementService {
    private let fileManager: FileManager
    private let generator: KeyGenerationService

    init(fileManager: FileManager = .default, generator: KeyGenerationService = KeyGenerationService()) {
        self.fileManager = fileManager
        self.generator = generator
    }

    func delete(_ key: SSHKeyRecord) throws {
        try validateAppOwnership(key)
        guard fileManager.fileExists(atPath: key.privatePath) else { throw SSHKeyManagementError.missingKey }
        try validateUnchanged(key)
        try fileManager.removeItem(atPath: key.privatePath)
        if let publicPath = key.publicPath, fileManager.fileExists(atPath: publicPath) {
            try fileManager.removeItem(atPath: publicPath)
        }
    }

    func rotate(_ key: SSHKeyRecord, type: SSHKeyType, comment: String, passphrase: String, existingFingerprints: Set<String>) async throws -> URL {
        try validateAppOwnership(key)
        guard fileManager.fileExists(atPath: key.privatePath) else { throw SSHKeyManagementError.missingKey }
        try validateUnchanged(key)

        let privateURL = URL(fileURLWithPath: key.privatePath)
        let publicURL = URL(fileURLWithPath: key.publicPath ?? key.privatePath + ".pub")
        let suffix = ".switchssh-rotation-" + String(Int(Date().timeIntervalSince1970))
        let privateBackup = URL(fileURLWithPath: key.privatePath + suffix)
        let publicBackup = URL(fileURLWithPath: publicURL.path + suffix)

        do {
            try fileManager.moveItem(at: privateURL, to: privateBackup)
            if fileManager.fileExists(atPath: publicURL.path) { try fileManager.moveItem(at: publicURL, to: publicBackup) }
            do {
                let fingerprints = existingFingerprints.subtracting(key.fingerprint.map { [$0] } ?? [])
                let generated = try await generator.generate(type: type, name: privateURL.lastPathComponent, directory: privateURL.deletingLastPathComponent(), comment: comment, passphrase: passphrase, existingFingerprints: fingerprints)
                try? fileManager.removeItem(at: privateBackup)
                try? fileManager.removeItem(at: publicBackup)
                return generated
            } catch {
                try? fileManager.removeItem(at: privateURL)
                try? fileManager.removeItem(at: publicURL)
                try fileManager.moveItem(at: privateBackup, to: privateURL)
                if fileManager.fileExists(atPath: publicBackup.path) { try fileManager.moveItem(at: publicBackup, to: publicURL) }
                throw error
            }
        } catch let error as SSHKeyManagementError { throw error }
        catch { throw SSHKeyManagementError.operationFailed(error.localizedDescription) }
    }

    private func validateAppOwnership(_ key: SSHKeyRecord) throws {
        guard key.ownership == .appManaged else { throw SSHKeyManagementError.systemKeyProtected }
        guard key.fingerprint?.isEmpty == false else { throw SSHKeyManagementError.missingFingerprint }
    }

    /// Stops deletion or rotation when a different key has replaced the one the user reviewed.
    private func validateUnchanged(_ key: SSHKeyRecord) throws {
        let result = try ProcessRunner.run("/usr/bin/ssh-keygen", arguments: ["-l", "-E", "sha256", "-f", key.privatePath], timeout: 5)
        guard result.status == 0, result.stdout.split(whereSeparator: \.isWhitespace).dropFirst().first.map(String.init) == key.fingerprint else { throw SSHKeyManagementError.keyFileChanged }
    }

    /// Returns the public key line for the clipboard after checking it against the scanned
    /// fingerprint and, when the format allows it, the private key file.
    func validatedPublicKey(for key: SSHKeyRecord) throws -> String {
        guard let fingerprint = key.fingerprint, !fingerprint.isEmpty else { throw SSHKeyManagementError.missingFingerprint }
        let path = key.publicPath ?? key.privatePath + ".pub"
        guard fileManager.fileExists(atPath: path) else { throw SSHKeyManagementError.missingPublicKey }
        guard let data = Self.readKeyFile(path), let text = String(data: data, encoding: .utf8) else { throw SSHKeyManagementError.invalidPublicKey }
        let embedded = Self.readKeyFile(key.privatePath).flatMap { SSHPrivateKeyHeader(data: $0)?.publicBlob }
        return try SSHPublicKeyLine.validated(text, fingerprint: fingerprint, embeddedBlob: embedded)
    }

    /// Reads only the unencrypted header. Returns `nil` when the format is not recognized.
    func isPassphraseProtected(_ key: SSHKeyRecord) -> Bool? {
        Self.readKeyFile(key.privatePath).flatMap { SSHPrivateKeyHeader(data: $0)?.isPassphraseProtected }
    }

    private static func readKeyFile(_ path: String) -> Data? {
        let limit = 256 * 1_024
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        // Opening a named pipe would block, so accept regular files only.
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { return nil }
        return data
    }
}

/// The unencrypted part of a private key file.
struct SSHPrivateKeyHeader: Equatable {
    var isPassphraseProtected: Bool
    /// Present for OpenSSH-format keys, which store the public key outside the encrypted section.
    var publicBlob: Data?

    init?(data: Data) {
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let begin = lines.firstIndex(where: { $0.hasPrefix("-----BEGIN ") && $0.hasSuffix("PRIVATE KEY-----") }) else { return nil }
        guard lines[begin] == "-----BEGIN OPENSSH PRIVATE KEY-----" else {
            isPassphraseProtected = lines[begin].contains("ENCRYPTED") || lines.contains { $0.hasPrefix("Proc-Type:") && $0.hasSuffix("ENCRYPTED") }
            return
        }
        let magic = Data("openssh-key-v1\0".utf8)
        guard let body = Data(base64Encoded: lines[(begin + 1)...].prefix { !$0.hasPrefix("-----END") }.joined()), body.starts(with: magic) else { return nil }
        var reader = SSHWireReader(body.dropFirst(magic.count))
        guard let cipher = reader.string(), reader.string() != nil, reader.string() != nil, let count = reader.integer() else { return nil }
        isPassphraseProtected = cipher != Data("none".utf8)
        publicBlob = count == 1 ? reader.string() : nil
    }
}

enum SSHPublicKeyLine {
    private static let types: Set<String> = [
        "ssh-ed25519", "ssh-rsa", "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384", "ecdsa-sha2-nistp521",
        "sk-ssh-ed25519@openssh.com", "sk-ecdsa-sha2-nistp256@openssh.com"
    ]

    /// Accepts exactly one `type base64 [comment]` line whose key data matches the expected identity.
    static func validated(_ text: String, fingerprint: String, embeddedBlob: Data?) throws -> String {
        let lines = text.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }
        guard lines.count == 1 else { throw SSHKeyManagementError.invalidPublicKey }
        let parts = lines[0].split(maxSplits: 2, whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count >= 2, types.contains(parts[0]), let blob = Data(base64Encoded: parts[1]) else { throw SSHKeyManagementError.invalidPublicKey }
        var reader = SSHWireReader(blob)
        guard reader.string() == Data(parts[0].utf8), !reader.isAtEnd else { throw SSHKeyManagementError.invalidPublicKey }
        guard self.fingerprint(of: blob) == fingerprint, embeddedBlob == nil || embeddedBlob == blob else { throw SSHKeyManagementError.mismatchedPublicKey }
        let comment = parts.count > 2 ? String(String.UnicodeScalarView(parts[2].unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })).trimmingCharacters(in: .whitespaces) : ""
        return ([parts[0], parts[1]] + (comment.isEmpty ? [] : [comment])).joined(separator: " ")
    }

    static func fingerprint(of blob: Data) -> String {
        "SHA256:" + Data(SHA256.hash(data: blob)).base64EncodedString().trimmingCharacters(in: CharacterSet(charactersIn: "="))
    }
}

/// Reads length-prefixed fields from SSH binary data, refusing lengths past the end.
private struct SSHWireReader {
    private var bytes: ArraySlice<UInt8>

    init(_ data: some Sequence<UInt8>) { bytes = ArraySlice(data) }

    var isAtEnd: Bool { bytes.isEmpty }

    mutating func integer() -> Int? {
        guard bytes.count >= 4 else { return nil }
        defer { bytes = bytes.dropFirst(4) }
        return bytes.prefix(4).reduce(0) { $0 << 8 | Int($1) }
    }

    mutating func string() -> Data? {
        guard let count = integer(), bytes.count >= count else { return nil }
        defer { bytes = bytes.dropFirst(count) }
        return Data(bytes.prefix(count))
    }
}
