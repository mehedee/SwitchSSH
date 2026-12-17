import Foundation

actor RepositoryIntelligenceService {
    private let fileManager = FileManager.default
    private let maximumRepositories = 1_000
    private let workerLimit = 4

    func scan(roots: [RepositoryRoot], assignments: [RepositoryAssignment], profiles: [SSHProfile]) async -> [RepositoryRecord] {
        // Explicitly linked projects also belong in the list when no parent folder is registered.
        var seen = Set<String>()
        let paths = assignments.map(\.repositoryPath).filter { !$0.isEmpty } + discoverRepositories(roots: roots)
        let candidates = paths.filter { seen.insert($0).inserted }.prefix(maximumRepositories)
        var iterator = Array(candidates).makeIterator()
        var records: [RepositoryRecord] = []
        await withTaskGroup(of: RepositoryRecord?.self) { group in
            for _ in 0..<workerLimit {
                guard let path = iterator.next() else { break }
                group.addTask { await Self.inspect(path: path, assignments: assignments, profiles: profiles) }
            }
            while let record = await group.next() {
                if Task.isCancelled { group.cancelAll(); break }
                if let record { records.append(record) }
                if let path = iterator.next() { group.addTask { await Self.inspect(path: path, assignments: assignments, profiles: profiles) } }
            }
        }
        return records.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    func suggestions(records: [RepositoryRecord], rules: [ProfileRule]) -> [ProfileSuggestion] {
        records.compactMap { record in
            guard record.assignedProfileID == nil else { return nil }
            let matches = rules.filter { $0.enabled && Self.matches($0, record) }.sorted { $0.priority > $1.priority }
            guard let winner = matches.first else { return nil }
            let tied = matches.filter { $0.priority == winner.priority }
            guard Set(tied.map(\.profileID)).count == 1 else { return nil }
            let reasons = [winner.rootPathPrefix.map { "path begins with \($0)" }, winner.remoteHostname.map { "host is \($0)" }, winner.remoteOwner.map { "owner is \($0)" }, winner.repositoryNamePattern.map { "name matches \($0)" }].compactMap { $0 }
            return ProfileSuggestion(repositoryPath: record.path, profileID: winner.profileID, ruleID: winner.id, ruleName: winner.name, reason: reasons.joined(separator: " • "))
        }
    }

    private func discoverRepositories(roots: [RepositoryRoot]) -> [String] {
        var result: [String] = []
        for root in roots where root.enabled && fileManager.fileExists(atPath: root.path) {
            let rootURL = URL(fileURLWithPath: root.path, isDirectory: true).standardizedFileURL
            guard let enumerator = fileManager.enumerator(at: rootURL, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey], options: [.skipsPackageDescendants]) else { continue }
            while let url = enumerator.nextObject() as? URL, result.count < maximumRepositories {
                if Task.isCancelled { return Array(Set(result)) }
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
                if values?.isSymbolicLink == true { enumerator.skipDescendants(); continue }
                if url.lastPathComponent == ".git", values?.isDirectory == true || values?.isRegularFile == true {
                    result.append(url.deletingLastPathComponent().standardizedFileURL.path)
                    enumerator.skipDescendants()
                    continue
                }
                guard values?.isDirectory == true else { continue }
                if url.lastPathComponent.hasPrefix(".") { enumerator.skipDescendants(); continue }
                if root.excludedDirectoryNames.contains(where: { $0.caseInsensitiveCompare(url.lastPathComponent) == .orderedSame }) { enumerator.skipDescendants(); continue }
            }
        }
        return Array(Set(result))
    }

    private static func inspect(path: String, assignments: [RepositoryAssignment], profiles: [SSHProfile]) async -> RepositoryRecord? {
        guard !Task.isCancelled, FileManager.default.fileExists(atPath: path) else { return nil }
        let remotesResult = try? await ProcessRunner.runAsync("/usr/bin/git", arguments: ["-C", path, "remote", "-v"], timeout: 5, outputLimit: 256 * 1024)
        guard !Task.isCancelled else { return nil }
        let remotes = remotesResult.flatMap { try? RepositoryService.remoteURLs($0.stdout) }
        let uniqueRemotes = remotes ?? []
        let primary = uniqueRemotes.first
        let parsed = primary.map(parseRemote)
        // One read gives a coherent author, SSH and signing snapshot for all health checks.
        let result = try? await ProcessRunner.runAsync("/usr/bin/git",
            arguments: ["-C", path, "config", "--local"] + RepositoryService.query, timeout: 5)
        guard !Task.isCancelled else { return nil }
        let values = result.flatMap { try? RepositoryService.parseValues($0) }
        let userName = values?["user.name"]
        let userEmail = values?["user.email"]
        let sshCommand = values?["core.sshCommand"]
        let assignment = assignments.first { URL(fileURLWithPath: $0.repositoryPath).standardizedFileURL.path == URL(fileURLWithPath: path).standardizedFileURL.path }
        let profile = assignment.flatMap { item in profiles.first { $0.id == item.profileID } }
        let health: RepositoryHealth
        let detail: String
        if values == nil || remotes == nil || remotesResult?.status != 0 {
            health = .unavailable
            detail = "Local Git settings could not be verified. Check for duplicate entries or a missing repository."
        }
        else if assignment != nil, profile == nil { health = .missingProfile; detail = "The assigned account no longer exists." }
        else if let profile, !FileManager.default.fileExists(atPath: profile.privateKeyPath) { health = .missingKey; detail = "The account’s private key is unavailable." }
        else if let assignment, let values, !RepositoryService.matches(assignment, values: values) {
            health = .drifted
            detail = "SSH, Git author or commit signing changed outside SwitchSSH."
        }
        else if primary?.lowercased().hasPrefix("http") == true { health = .httpsRemote; detail = "The primary remote uses HTTPS and bypasses SSH identity routing." }
        else if let profile, !uniqueRemotes.allSatisfy({ RepositoryService.accepts($0, profile: profile) }) {
            health = .wrongAlias
            detail = "One or more fetch or push URLs do not match this SSH account."
        }
        else if assignment == nil { health = .unassigned; detail = "No \(BrandingService.displayName) account is assigned." }
        else { health = .healthy; detail = "SSH command and account paths are valid." }
        return RepositoryRecord(path: path, remotes: uniqueRemotes, primaryRemote: primary, remoteHost: parsed?.host, remoteOwner: parsed?.owner, gitUserName: userName, gitUserEmail: userEmail, currentSSHCommand: sshCommand, assignedProfileID: assignment?.profileID, health: health, healthDetail: detail, validatedAt: Date())
    }

    private static func parseRemote(_ remote: String) -> (host: String?, owner: String?) {
        if remote.contains("://"), let url = URL(string: remote), url.scheme != nil {
            let owner = url.path.split(separator: "/").first.map(String.init)
            return (url.host, owner)
        }
        let withoutUser = remote.split(separator: "@", maxSplits: 1).last.map(String.init) ?? remote
        let pieces = withoutUser.split(separator: ":", maxSplits: 1).map(String.init)
        let owner = pieces.count > 1 ? pieces[1].split(separator: "/").first.map(String.init) : nil
        return (pieces.first, owner)
    }

    private static func matches(_ rule: ProfileRule, _ record: RepositoryRecord) -> Bool {
        if let prefix = rule.rootPathPrefix, !prefix.isEmpty, !record.path.lowercased().hasPrefix(prefix.lowercased()) { return false }
        if let host = rule.remoteHostname, !host.isEmpty, record.remoteHost?.caseInsensitiveCompare(host) != .orderedSame { return false }
        if let owner = rule.remoteOwner, !owner.isEmpty, record.remoteOwner?.caseInsensitiveCompare(owner) != .orderedSame { return false }
        if let pattern = rule.repositoryNamePattern, !pattern.isEmpty {
            let name = URL(fileURLWithPath: record.path).lastPathComponent
            let regex = "^" + NSRegularExpression.escapedPattern(for: pattern).replacingOccurrences(of: "\\*", with: ".*") + "$"
            if name.range(of: regex, options: [.regularExpression, .caseInsensitive]) == nil { return false }
        }
        return [rule.rootPathPrefix, rule.remoteHostname, rule.remoteOwner, rule.repositoryNamePattern].contains { ($0 ?? "").isEmpty == false }
    }
}

actor RepositoryCloneService {
    func normalizedSSHURL(_ value: String) -> String? {
        guard let url = URL(string: value), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host else { return nil }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !path.isEmpty else { return nil }
        return "git@\(host):\(path.hasSuffix(".git") ? path : path + ".git")"
    }

    func clone(remote: String, destination: String, profile: SSHProfile, profileService: ProfileService) async throws -> String {
        guard destination.hasPrefix("/"), !remote.hasPrefix("-"),
              RepositoryService.accepts(remote, profile: profile) else {
            throw RepositoryChangeError.incompatibleRemote
        }
        let parent = URL(fileURLWithPath: destination).deletingLastPathComponent()
        _ = try await profileService.write(profile)
        let command = await profileService.command(for: profile) + " -o BatchMode=yes -o StrictHostKeyChecking=yes"
        let result = try await ProcessRunner.runAsync("/usr/bin/git", arguments: ["clone", "--", remote, destination],
            currentDirectory: parent, environment: ["GIT_SSH_COMMAND": command, "GIT_ALLOW_PROTOCOL": "ssh",
                                                   "GIT_TERMINAL_PROMPT": "0"], timeout: 600, outputLimit: 2 * 1024 * 1024)
        guard result.status == 0 else {
            throw NSError(domain: "SwitchSSH.Clone", code: Int(result.status), userInfo: [
                NSLocalizedDescriptionKey: "Clone failed. Check the destination, host fingerprint and SSH agent, then retry."
            ])
        }
        return destination
    }
}

/// Whether the system SSH agent answered the last request.
enum SSHAgentStatus: Equatable, Sendable {
    case checking
    case available
    case unavailable(String)
}

struct SSHAgentSnapshot: Equatable, Sendable {
    var status: SSHAgentStatus
    var identities: [AgentIdentity]
}

/// How long the agent keeps a key after SwitchSSH loads it.
enum AgentKeyLifetime: String, CaseIterable, Identifiable, Sendable {
    case fifteenMinutes, oneHour, eightHours, session

    var id: String { rawValue }
    var title: String {
        switch self {
        case .fifteenMinutes: "15 minutes"
        case .oneHour: "1 hour"
        case .eightHours: "8 hours"
        case .session: "Until the agent stops"
        }
    }
    /// `nil` leaves the key loaded until it is removed or the agent stops.
    var seconds: Int? {
        switch self {
        case .fifteenMinutes: 900
        case .oneHour: 3_600
        case .eightHours: 28_800
        case .session: nil
        }
    }
}

enum SSHAgentError: LocalizedError, Equatable {
    case unavailable
    case invalidPassphrase
    case passphraseRequired
    case keychainPassphraseMissing
    case incorrectPassphrase
    case keyFileChanged
    case stillLoaded
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable: "The SSH agent is not available. Try again after it restarts."
        case .invalidPassphrase: "The passphrase contains a line break or is too long."
        case .passphraseRequired: "Enter the passphrase for this key."
        case .keychainPassphraseMissing: "Keychain has no passphrase for this key. Enter it to continue."
        case .incorrectPassphrase: "The passphrase is incorrect."
        case .keyFileChanged: "The key file no longer matches the loaded identity. Refresh and try again."
        case .stillLoaded: "The agent still has this key loaded."
        case .failed(let detail): detail
        }
    }
}

struct SSHToolRequest: Equatable, Sendable {
    var executable: String
    var arguments: [String]
    var timeout: TimeInterval
    /// Non-nil when the tool may ask for a passphrase. An empty value declines the request.
    var passphrase: String?
}

typealias SSHToolRunner = @Sendable (SSHToolRequest) async throws -> ProcessResult

/// Lists, loads and unloads identities in the system SSH agent through Apple's `ssh-add`.
actor SSHAgentService {
    private static let sshAdd = "/usr/bin/ssh-add"
    private let runTool: SSHToolRunner

    init(runTool: @escaping SSHToolRunner = SSHToolProcess.run) { self.runTool = runTool }

    func snapshot() async -> SSHAgentSnapshot {
        do {
            let result = try await runTool(SSHToolRequest(executable: Self.sshAdd, arguments: ["-l"], timeout: 5))
            return Self.snapshot(from: result)
        } catch {
            return SSHAgentSnapshot(status: .unavailable(error.localizedDescription), identities: [])
        }
    }

    /// Adds a key file to the agent. `isPassphraseProtected` only selects a clearer failure message.
    func load(keyPath: String, lifetime: AgentKeyLifetime, useKeychain: Bool, passphrase: String = "", isPassphraseProtected: Bool? = nil) async throws {
        guard passphrase.utf8.count < 1_024, !passphrase.unicodeScalars.contains(where: { ["\n", "\r", "\0"].contains($0) }) else { throw SSHAgentError.invalidPassphrase }
        var arguments: [String] = []
        if useKeychain { arguments.append("--apple-use-keychain") }
        if let seconds = lifetime.seconds { arguments += ["-t", String(seconds)] }
        arguments.append(keyPath)
        let result = try await runTool(SSHToolRequest(executable: Self.sshAdd, arguments: arguments, timeout: 30, passphrase: passphrase))
        guard result.status != 0 else { return }
        guard result.status != 2 else { throw SSHAgentError.unavailable }

        // ssh-add exits silently when a passphrase request is declined or fails.
        let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if detail.isEmpty || detail.localizedCaseInsensitiveContains("incorrect passphrase") {
            if !passphrase.isEmpty { throw SSHAgentError.incorrectPassphrase }
            if isPassphraseProtected != false { throw useKeychain ? SSHAgentError.keychainPassphraseMissing : SSHAgentError.passphraseRequired }
        }
        if detail.localizedCaseInsensitiveContains("unprotected private key") { throw SSHAgentError.failed("Other users can read this key file. Set its permissions to 600, then try again.") }
        throw SSHAgentError.failed(detail.isEmpty ? "The SSH agent could not load this key." : detail)
    }

    /// Removes one identity and confirms it is gone. The fingerprint is checked first because
    /// `ssh-add -d` takes a path, and the file may have been replaced since the last scan.
    func unload(keyPath: String, fingerprint: String) async throws {
        let before = await snapshot()
        guard before.status == .available else { throw SSHAgentError.unavailable }
        guard before.identities.contains(where: { $0.fingerprint == fingerprint }) else { return }

        let onDisk = try await runTool(SSHToolRequest(executable: "/usr/bin/ssh-keygen", arguments: ["-l", "-E", "sha256", "-f", keyPath], timeout: 5))
        guard onDisk.status == 0, onDisk.stdout.split(whereSeparator: \.isWhitespace).dropFirst().first.map(String.init) == fingerprint else { throw SSHAgentError.keyFileChanged }

        let result = try await runTool(SSHToolRequest(executable: Self.sshAdd, arguments: ["-d", keyPath], timeout: 10))
        guard result.status == 0 else {
            if result.status == 2 { throw SSHAgentError.unavailable }
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw SSHAgentError.failed(detail.isEmpty ? "The SSH agent could not unload this key." : detail)
        }
        let after = await snapshot()
        guard after.status == .available else { throw SSHAgentError.unavailable }
        guard !after.identities.contains(where: { $0.fingerprint == fingerprint }) else { throw SSHAgentError.stillLoaded }
    }

    /// `ssh-add -l` exits 1 both for an empty agent and for a refused request, so the text decides.
    static func snapshot(from result: ProcessResult) -> SSHAgentSnapshot {
        if result.status == 0 { return SSHAgentSnapshot(status: .available, identities: identities(from: result.stdout)) }
        if result.status == 1, (result.stdout + result.stderr).localizedCaseInsensitiveContains("no identities") { return SSHAgentSnapshot(status: .available, identities: []) }
        let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return SSHAgentSnapshot(status: .unavailable(detail.isEmpty ? "The SSH agent did not respond." : detail), identities: [])
    }

    /// Parses `bits fingerprint comment (TYPE)`. Comments may contain spaces. A key and its
    /// certificate share a fingerprint, so only the first is kept.
    static func identities(from output: String) -> [AgentIdentity] {
        var seen = Set<String>()
        return output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(maxSplits: 2, whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count >= 2, Int(parts[0]) != nil, seen.insert(parts[1]).inserted else { return nil }
            var comment = parts.count > 2 ? parts[2] : ""
            var algorithm = "SSH"
            if comment.hasSuffix(")"), let open = comment.lastIndex(of: "(") {
                algorithm = String(comment[comment.index(after: open)...].dropLast())
                comment = String(comment[..<open]).trimmingCharacters(in: .whitespaces)
            }
            return AgentIdentity(bits: parts[0], fingerprint: parts[1], comment: comment, algorithm: algorithm)
        }
    }
}

/// Runs an OpenSSH tool that may ask for a passphrase. The passphrase travels through standard
/// input to a short-lived askpass helper, so it never appears in arguments, the environment or a file.
enum SSHToolProcess {
    private static let helper = """
    #!/bin/sh
    IFS= read -r value || exit 1
    printf '%s\\n' "$value"

    """

    @Sendable static func run(_ request: SSHToolRequest) async throws -> ProcessResult {
        guard let passphrase = request.passphrase else {
            return try await ProcessRunner.runAsync(request.executable, arguments: request.arguments, timeout: request.timeout)
        }
        return try await Task.detached(priority: .userInitiated) { try run(request, passphrase: passphrase) }.value
    }

    private static func run(_ request: SSHToolRequest, passphrase: String) throws -> ProcessResult {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory.appendingPathComponent("switchssh-askpass-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fileManager.removeItem(at: directory) }
        let askpass = directory.appendingPathComponent("askpass")
        guard fileManager.createFile(atPath: askpass.path, contents: Data(helper.utf8), attributes: [.posixPermissions: 0o700]) else { throw CocoaError(.fileWriteUnknown) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: request.executable)
        process.arguments = request.arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["SSH_ASKPASS": askpass.path, "SSH_ASKPASS_REQUIRE": "force"]) { _, new in new }
        let input = Pipe(), output = Pipe(), error = Pipe()
        process.standardInput = input; process.standardOutput = output; process.standardError = error
        // Filled before launch, while this process still holds the read end: the pipe cannot break.
        if !passphrase.isEmpty { try input.fileHandleForWriting.write(contentsOf: Data((passphrase + "\n").utf8)) }
        try input.fileHandleForWriting.close()

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { throw ProcessRunnerError.launch(error.localizedDescription) }
        guard finished.wait(timeout: .now() + request.timeout) == .success else {
            process.terminate()
            throw ProcessRunnerError.timedOut(request.timeout)
        }
        return ProcessResult(
            status: process.terminationStatus,
            stdout: String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
            stderr: String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        )
    }
}

enum KeyHealthService {
    static func inspect(keys: [SSHKeyRecord], rotationDates: [String: Date]) async -> [KeyHealth] {
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            let fingerprints = Dictionary(grouping: keys.compactMap { key in key.fingerprint.map { ($0, key.privatePath) } }, by: \.0)
            return keys.map { key in
                let attributes = try? fm.attributesOfItem(atPath: key.privatePath)
                let permissions = (attributes?[.posixPermissions] as? NSNumber).map { String($0.intValue, radix: 8) } ?? "unknown"
                let modified = attributes?[.modificationDate] as? Date
                let publicPresent = key.publicPath.map { fm.fileExists(atPath: $0) } ?? false
                let duplicate = key.fingerprint.map { (fingerprints[$0]?.count ?? 0) > 1 } ?? false
                var issues: [String] = []
                if permissions != "600" { issues.append("Private-key permissions should be 600") }
                if !publicPresent { issues.append("Matching public key is missing") }
                if duplicate { issues.append("Duplicate fingerprint detected") }
                if !key.isUsable { issues.append("ssh-keygen could not inspect this key") }
                if let date = rotationDates[key.privatePath], date < Date().addingTimeInterval(30 * 86_400) { issues.append(date < Date() ? "Rotation date has passed" : "Rotation is due within 30 days") }
                return KeyHealth(privatePath: key.privatePath, permissions: permissions, publicKeyPresent: publicPresent, duplicateFingerprint: duplicate, modifiedAt: modified, rotationDate: rotationDates[key.privatePath], issues: issues)
            }
        }.value
    }
}

actor HostTrustService {
    func inspect(hosts: [SSHHostRecord]) -> [HostTrustRecord] {
        var records: [HostTrustRecord] = []
        for host in hosts {
            for path in host.knownHostsPaths where FileManager.default.fileExists(atPath: path) {
                guard let result = try? ProcessRunner.run("/usr/bin/ssh-keygen", arguments: ["-F", host.hostname ?? host.alias, "-f", path], timeout: 5) else { continue }
                for line in result.stdout.split(whereSeparator: \.isNewline).map(String.init) where !line.hasPrefix("#") {
                    let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
                    guard parts.count >= 3 else { continue }
                    let fingerprint = (try? fingerprint(line: line)) ?? "Fingerprint unavailable"
                    records.append(HostTrustRecord(host: host.hostname ?? host.alias, filePath: path, fingerprint: fingerprint, keyType: parts[1], line: line))
                }
            }
        }
        return records
    }
    func remove(_ record: HostTrustRecord) throws {
        let backup = record.filePath + ".switchssh-backup-" + String(Int(Date().timeIntervalSince1970))
        try FileManager.default.copyItem(atPath: record.filePath, toPath: backup)
        let result = try ProcessRunner.run("/usr/bin/ssh-keygen", arguments: ["-R", record.host, "-f", record.filePath], timeout: 10)
        guard result.status == 0 else { try? FileManager.default.removeItem(atPath: record.filePath); try? FileManager.default.copyItem(atPath: backup, toPath: record.filePath); throw NSError(domain: "SwitchSSH.Trust", code: Int(result.status), userInfo: [NSLocalizedDescriptionKey: result.stderr]) }
    }
    private func fingerprint(line: String) throws -> String {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("switchssh-host-\(UUID().uuidString).pub")
        try (line + "\n").write(to: temp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: temp) }
        let result = try ProcessRunner.run("/usr/bin/ssh-keygen", arguments: ["-lf", temp.path], timeout: 5)
        return result.stdout.split(whereSeparator: \.isWhitespace).dropFirst().first.map(String.init) ?? "Fingerprint unavailable"
    }
}
