import Foundation

enum KeyGenerationError: LocalizedError {
    case existingFile
    case failed(String)
    var errorDescription: String? {
        switch self { case .existingFile: "A key already exists at this location."; case .failed(let detail): detail }
    }
}

actor KeyGenerationService {
    private let fileManager = FileManager.default

    func generate(type: SSHKeyType, name: String, directory: URL, comment: String, passphrase: String, existingFingerprints: Set<String>) throws -> URL {
        let keyURL = directory.appendingPathComponent(name)
        guard !fileManager.fileExists(atPath: keyURL.path), !fileManager.fileExists(atPath: keyURL.path + ".pub") else { throw KeyGenerationError.existingFile }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        process.arguments = type.arguments + ["-f", keyURL.path, "-C", comment]
        let output = Pipe(), error = Pipe(), input = Pipe()
        process.standardOutput = output; process.standardError = error; process.standardInput = input
        do { try process.run() } catch { throw KeyGenerationError.failed(error.localizedDescription) }
        let response = Data("\(passphrase)\n\(passphrase)\n".utf8)
        input.fileHandleForWriting.write(response)
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let details = String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw KeyGenerationError.failed(details.isEmpty ? "ssh-keygen could not create the key." : details)
        }
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
        if let fingerprint = fingerprint(for: URL(fileURLWithPath: keyURL.path + ".pub")), existingFingerprints.contains(fingerprint) {
            try? fileManager.removeItem(at: keyURL); try? fileManager.removeItem(at: URL(fileURLWithPath: keyURL.path + ".pub"))
            throw KeyGenerationError.failed("This public-key fingerprint already exists in your SSH inventory.")
        }
        return keyURL
    }

    private func fingerprint(for url: URL) -> String? {
        guard let result = try? ProcessRunner.run("/usr/bin/ssh-keygen", arguments: ["-lf", url.path, "-E", "sha256"]), result.status == 0 else { return nil }
        return result.stdout.split(separator: " ").dropFirst().first.map(String.init)
    }
}
