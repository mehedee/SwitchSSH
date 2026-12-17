import Foundation
import CryptoKit
import CommonCrypto

enum ArchiveError: LocalizedError {
    case malformed, unsupportedVersion, authenticationFailed, passwordMismatch
    var errorDescription: String? {
        switch self {
        case .malformed: return "The archive is malformed."
        case .unsupportedVersion: return "This \(BrandingService.displayName) archive version is unsupported."
        case .authenticationFailed: return "The password is incorrect or the archive was changed."
        case .passwordMismatch: return "The export passwords do not match."
        }
    }
}

struct ArchiveHeader: Codable {
    let version: Int
    let kdf: String
    let iterations: UInt32
    let salt: Data
}

enum EncryptedArchiveService {
    private static let magic = Data("SWITCHSSH1\n".utf8)
    private static let iterations: UInt32 = 600_000

    static func export(manifest: ArchiveManifest, password: String, confirmation: String) throws -> Data {
        guard password == confirmation else { throw ArchiveError.passwordMismatch }
        var salt = Data(count: 32)
        let status = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        guard status == errSecSuccess else { throw ArchiveError.malformed }
        let header = ArchiveHeader(version: ArchiveManifest.currentVersion, kdf: "PBKDF2-HMAC-SHA256", iterations: iterations, salt: salt)
        let payload = try JSONEncoder.switchSSH.encode(manifest)
        let key = try deriveKey(password: password, salt: salt, iterations: iterations)
        let sealed = try AES.GCM.seal(payload, using: key).combined!
        let headerData = try JSONEncoder.switchSSH.encode(header)
        var result = magic
        var length = UInt32(headerData.count).bigEndian
        withUnsafeBytes(of: &length) { result.append(contentsOf: $0) }
        result.append(headerData)
        result.append(sealed)
        return result
    }

    static func `import`(_ archive: Data, password: String) throws -> ArchiveManifest {
        guard archive.starts(with: magic), archive.count > magic.count + 4 else { throw ArchiveError.malformed }
        let start = magic.count
        let length = archive[start..<(start + 4)].withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
        let headerEnd = start + 4 + Int(length)
        guard headerEnd < archive.count else { throw ArchiveError.malformed }
        let header = try JSONDecoder.switchSSH.decode(ArchiveHeader.self, from: archive[(start + 4)..<headerEnd])
        guard header.version == 1 || header.version == ArchiveManifest.currentVersion else { throw ArchiveError.unsupportedVersion }
        let key = try deriveKey(password: password, salt: header.salt, iterations: header.iterations)
        do {
            let decrypted = try AES.GCM.open(try AES.GCM.SealedBox(combined: archive[headerEnd...]), using: key)
            return try JSONDecoder.switchSSH.decode(ArchiveManifest.self, from: decrypted)
        } catch { throw ArchiveError.authenticationFailed }
    }

    private static func deriveKey(password: String, salt: Data, iterations: UInt32) throws -> SymmetricKey {
        var bytes = [UInt8](repeating: 0, count: 32)
        let result = password.withCString { passwordPointer in
            salt.withUnsafeBytes { saltPointer in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), passwordPointer, password.utf8.count,
                                     saltPointer.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations, &bytes, bytes.count)
            }
        }
        guard result == kCCSuccess else { throw ArchiveError.malformed }
        return SymmetricKey(data: bytes)
    }
}

private extension JSONEncoder {
    static var switchSSH: JSONEncoder {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; return encoder
    }
}

private extension JSONDecoder {
    static var switchSSH: JSONDecoder {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601; return decoder
    }
}
