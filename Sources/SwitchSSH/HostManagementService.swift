import Foundation

enum HostManagementError: LocalizedError {
    case invalidAlias
    case invalidHostname
    case duplicateAlias
    case sourceUnavailable
    case ambiguousAlias
    var errorDescription: String? {
        switch self {
        case .invalidAlias: "Host aliases may contain only letters, numbers, dots, underscores, and hyphens."
        case .invalidHostname: "Enter a valid hostname or IP address."
        case .duplicateAlias: "That host alias already exists in ~/.ssh/config."
        case .sourceUnavailable: "The SSH configuration file containing this Host is unavailable or not writable."
        case .ambiguousAlias: "\(BrandingService.displayName) could not identify one exact Host directive to rename safely."
        }
    }
}

actor HostManagementService {
    private let fileManager = FileManager.default

    func add(alias: String, hostname: String, user: String, port: Int?, identityFile: String?) throws {
        let cleanAlias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHostname = hostname.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        guard !cleanAlias.isEmpty, cleanAlias.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { throw HostManagementError.invalidAlias }
        guard !cleanHostname.isEmpty, !cleanHostname.contains(where: { $0.isWhitespace || $0 == ";" || $0 == "\n" }) else { throw HostManagementError.invalidHostname }

        let sshDirectory = fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".ssh", isDirectory: true)
        let config = sshDirectory.appendingPathComponent("config")
        try fileManager.createDirectory(at: sshDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let existing = (try? String(contentsOf: config, encoding: .utf8)) ?? ""
        let aliases = existing.split(whereSeparator: \.isNewline).flatMap { line -> [String] in
            let fields = line.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace)
            return fields.first?.lowercased() == "host" ? fields.dropFirst().map(String.init) : []
        }
        guard !aliases.contains(where: { $0.caseInsensitiveCompare(cleanAlias) == .orderedSame }) else { throw HostManagementError.duplicateAlias }

        var lines = ["", "# Added by \(BrandingService.displayName)", "Host \(cleanAlias)", "  HostName \(cleanHostname)"]
        if !user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lines.append("  User \(user.trimmingCharacters(in: .whitespacesAndNewlines))") }
        if let port { lines.append("  Port \(port)") }
        if let identityFile, !identityFile.isEmpty { lines += ["  IdentityFile \(quote(identityFile))", "  IdentitiesOnly yes"] }
        let updated = existing.trimmingCharacters(in: .newlines) + lines.joined(separator: "\n") + "\n"
        try updated.write(to: config, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: config.path)
    }

    func replace(host: SSHHostRecord) throws {
        let sshDirectory = fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".ssh", isDirectory: true)
        let config = sshDirectory.appendingPathComponent("config")
        let original = (try? String(contentsOf: config, encoding: .utf8)) ?? ""
        let lines = original.components(separatedBy: .newlines)
        var start: Int?, end: Int?
        for (index, line) in lines.enumerated() {
            let fields = line.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace)
            if fields.first?.lowercased() == "host" {
                if start != nil { end = index; break }
                if fields.dropFirst().contains(where: { $0.caseInsensitiveCompare(host.alias) == .orderedSame }) { start = index }
            }
        }
        if start != nil && end == nil { end = lines.count }
        guard let blockStart = start, let blockEnd = end else { throw HostManagementError.duplicateAlias }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let backup = sshDirectory.appendingPathComponent("config.switchssh-backup-\(stamp)")
        try original.write(to: backup, atomically: true, encoding: .utf8)
        var replacement = ["Host \(host.alias)", "  HostName \(host.hostname ?? host.alias)"]
        if let user = host.user, !user.isEmpty { replacement.append("  User \(user)") }; if let port = host.port { replacement.append("  Port \(port)") }
        if let identity = host.identityPaths.first { replacement += ["  IdentityFile \(quote(identity))", "  IdentitiesOnly yes"] }
        var updated = lines; updated.replaceSubrange(blockStart..<blockEnd, with: replacement)
        do {
            try updated.joined(separator: "\n").write(to: config, atomically: true, encoding: .utf8)
            let validation = try ProcessRunner.run("/usr/bin/ssh", arguments: ["-G", host.alias])
            guard validation.status == 0 else { throw HostManagementError.invalidHostname }
        } catch {
            try? original.write(to: config, atomically: true, encoding: .utf8)
            throw error
        }
    }

    func rename(_ host: SSHHostRecord, to alias: String) throws {
        let cleanAlias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        guard !cleanAlias.isEmpty, cleanAlias.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { throw HostManagementError.invalidAlias }
        guard host.alias.caseInsensitiveCompare(cleanAlias) != .orderedSame else { return }

        let config = URL(fileURLWithPath: host.sourcePath)
        guard fileManager.isWritableFile(atPath: config.path), let original = try? String(contentsOf: config, encoding: .utf8) else { throw HostManagementError.sourceUnavailable }
        var lines = original.components(separatedBy: .newlines)
        var matchingLines = [Int]()
        for (index, line) in lines.enumerated() {
            let content = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
            let fields = content.split(whereSeparator: \.isWhitespace)
            guard fields.first?.lowercased() == "host" else { continue }
            if fields.dropFirst().contains(where: { $0.caseInsensitiveCompare(host.alias) == .orderedSame }) { matchingLines.append(index) }
        }
        guard matchingLines.count == 1, let lineIndex = matchingLines.first else { throw HostManagementError.ambiguousAlias }

        let originalLine = lines[lineIndex]
        let commentIndex = originalLine.firstIndex(of: "#")
        let directive = commentIndex.map { String(originalLine[..<$0]) } ?? originalLine
        let comment = commentIndex.map { String(originalLine[$0...]) } ?? ""
        let leading = String(directive.prefix { $0.isWhitespace })
        var fields = directive.split(whereSeparator: \.isWhitespace).map(String.init)
        for index in fields.indices.dropFirst() where fields[index].caseInsensitiveCompare(host.alias) == .orderedSame { fields[index] = cleanAlias }
        lines[lineIndex] = leading + fields.joined(separator: " ") + (comment.isEmpty ? "" : " " + comment)

        let attributes = try? fileManager.attributesOfItem(atPath: config.path)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let backup = config.deletingLastPathComponent().appendingPathComponent(config.lastPathComponent + ".switchssh-backup-" + stamp)
        try original.write(to: backup, atomically: true, encoding: .utf8)
        do {
            try lines.joined(separator: "\n").write(to: config, atomically: true, encoding: .utf8)
            if let permissions = attributes?[.posixPermissions] { try? fileManager.setAttributes([.posixPermissions: permissions], ofItemAtPath: config.path) }
            let validation = try ProcessRunner.run("/usr/bin/ssh", arguments: ["-G", cleanAlias])
            guard validation.status == 0 else { throw HostManagementError.invalidHostname }
        } catch {
            try? original.write(to: config, atomically: true, encoding: .utf8)
            throw error
        }
    }

    private func quote(_ value: String) -> String { value.contains(" ") ? "\"\(value.replacingOccurrences(of: "\"", with: "\\\\\""))\"" : value }
}
