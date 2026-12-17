import Foundation

struct AssignmentReview: Equatable, Sendable {
    let repositoryPath: String
    let profile: SSHProfile
    let previous: RepositoryAssignment?
    let before: [String: String]
    let after: [String: String]
    let hasDrift: Bool
    let remoteHost: String?
    let isHTTPS: Bool
    let hostMatches: Bool
    fileprivate let remotes: [String]
    fileprivate let original: [String: String]
    fileprivate let desired: [String: String]
    var hasRemote: Bool { !remotes.isEmpty }
}

enum RepositoryChangeError: LocalizedError {
    case stale, invalidConfig, inUse, shared, incompatibleRemote, restoreFailed, unavailable, missingKey
    var errorDescription: String? {
        switch self {
        case .missingKey: "The account’s SSH key is missing or unreadable. Check the key in Accounts."
        case .stale: "The repository or account changed. Review the latest settings before continuing."
        case .invalidConfig: "Unable to verify unique local Git settings. Check the repository configuration."
        case .inUse: "Git configuration is busy or cannot be locked. Finish other Git operations and try again."
        case .shared: "Linked worktrees share Git settings. SwitchSSH cannot change only this worktree."
        case .incompatibleRemote: "Choose an SSH remote matching the selected account before applying."
        case .restoreFailed: "Could not restore every original setting. Review the affected repositories before continuing."
        case .unavailable: "The repository is unavailable or the app is locked."
        }
    }
}

actor RepositoryService {
    private static let commandKey = "core.sshCommand"
    private static let fields = ["core.sshCommand", "user.name", "user.email", "gpg.format", "user.signingkey", "commit.gpgsign"]
    static let query = ["--null", "--get-regexp", #"^(core\.sshcommand|user\.(name|email|signingkey)|gpg\.format|commit\.gpgsign)$"#]

    /// Preserve whitespace, absent keys and empty strings as distinct values. Never flatten duplicate entries.
    static func parseValues(_ result: ProcessResult) throws -> [String: String] {
        if result.status == 1, result.stdout.isEmpty, result.stderr.isEmpty { return [:] }
        guard result.status == 0, result.stdout.last == "\0", !result.stdout.contains("\u{fffd}"),
              result.stdout.utf8.count < ProcessRunner.defaultOutputLimit else { throw RepositoryChangeError.invalidConfig }
        var output: [String: String] = [:]
        for item in result.stdout.split(separator: "\0") {
            let pair = item.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2, let key = fields.first(where: { $0.lowercased() == pair[0].lowercased() }),
                  output[key] == nil else { throw RepositoryChangeError.invalidConfig }
            output[key] = String(pair[1])
        }
        return output
    }

    private func git(_ path: String, _ arguments: [String]) throws -> String {
        let result = try ProcessRunner.run("/usr/bin/git", arguments: ["-C", path] + arguments, timeout: 10)
        guard result.status == 0, result.stdout.utf8.count < ProcessRunner.defaultOutputLimit else {
            throw RepositoryChangeError.invalidConfig
        }
        return result.stdout.hasSuffix("\n") ? String(result.stdout.dropLast()) : result.stdout
    }

    private func values(_ path: String, file: String? = nil) throws -> [String: String] {
        let source = file.map { ["--file", $0] } ?? ["--local"]
        let result = try ProcessRunner.run("/usr/bin/git", arguments: ["-C", path, "config"] + source + Self.query, timeout: 10)
        return try Self.parseValues(result)
    }

    private func root(_ path: String) throws -> String {
        let root = try git(path, ["rev-parse", "--show-toplevel"])
        guard !root.isEmpty else { throw RepositoryChangeError.unavailable }
        return root
    }

    func checkAccountKey(_ profile: SSHProfile) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: profile.privateKeyPath, isDirectory: &isDirectory),
              !isDirectory.boolValue, FileManager.default.isReadableFile(atPath: profile.privateKeyPath) else {
            throw RepositoryChangeError.missingKey
        }
    }

    private func verifiedRoot(_ repositoryPath: String) throws -> String {
        let path = try root(repositoryPath)
        // Finder and Git may spell the same directory differently (for example /var and /private/var).
        // Refuse to walk up to a parent repository when the chosen folder is no longer a checkout.
        var selected = stat()
        var topLevel = stat()
        guard stat(repositoryPath, &selected) == 0, stat(path, &topLevel) == 0,
              selected.st_dev == topLevel.st_dev, selected.st_ino == topLevel.st_ino else {
            throw RepositoryChangeError.unavailable
        }
        return path
    }

    func inspect(repositoryPath: String) throws -> (root: String, remotes: [String]) {
        let path = try verifiedRoot(repositoryPath)
        return (path, try Self.remoteURLs(git(path, ["remote", "-v"])))
    }

    /// Prefer origin and include distinct push URLs in the review's stale-state check.
    static func remoteURLs(_ output: String) throws -> [String] {
        let lines = output.split(separator: "\n")
        let ordered = lines.filter { $0.hasPrefix("origin\t") } + lines.filter { !$0.hasPrefix("origin\t") }
        var remotes: [String] = []
        for line in ordered {
            guard let tab = line.firstIndex(of: "\t"), let suffix = line.lastIndex(of: " "), tab < suffix else {
                throw RepositoryChangeError.invalidConfig
            }
            let remote = String(line[line.index(after: tab)..<suffix])
            if !remotes.contains(remote) { remotes.append(remote) }
        }
        return remotes
    }

    static func remoteHost(_ remote: String) -> String? {
        if remote.contains("://") { return URL(string: remote)?.host }
        guard let colon = remote.firstIndex(of: ":"), !remote[..<colon].contains("/") else { return nil }
        return remote[..<colon].split(separator: "@").last.map(String.init)
    }

    static func accepts(_ remote: String, profile: SSHProfile) -> Bool {
        if remote.contains("://"), URL(string: remote)?.scheme?.lowercased() != "ssh" { return false }
        guard let host = remoteHost(remote), !host.isEmpty else { return false }
        return ([profile.hostname, profile.hostAlias] + profile.legacyHostAliases).contains {
            $0.caseInsensitiveCompare(host) == .orderedSame
        }
    }

    static func matches(_ assignment: RepositoryAssignment, values: [String: String]) -> Bool {
        values[commandKey] == assignment.assignedCommand &&
        (assignment.appliedGitConfiguration ?? [:]).allSatisfy { values[$0.key] == $0.value }
    }

    /// Reconstruct the user's configuration first, then layer the new account over it.
    /// A setting omitted by the new account returns to its real baseline, including absence.
    func review(repositoryPath: String, profile: SSHProfile, profileService: ProfileService,
                assignments: [RepositoryAssignment]) async throws -> AssignmentReview {
        let command = await profileService.command(for: profile)
        try Task.checkCancellation()
        let (path, remotes) = try inspect(repositoryPath: repositoryPath)
        let previous = assignments.first { $0.repositoryPath == path }
        let before = try values(path)
        let original = previous.map { restoredValues(for: $0, current: before) } ?? before
        let desired = gitConfiguration(for: profile)
        var after = original.merging(desired) { _, desired in desired }
        after[Self.commandKey] = command
        let remote = remotes.first
        let host = remote.flatMap(Self.remoteHost)
        let isHTTPS = remote.map { ["http", "https"].contains(URL(string: $0)?.scheme?.lowercased()) } ?? false
        let hostMatches = remotes.allSatisfy { Self.accepts($0, profile: profile) }
        return AssignmentReview(repositoryPath: path, profile: profile, previous: previous, before: before,
                                after: after, hasDrift: previous.map { !Self.matches($0, values: before) } ?? false,
                                remoteHost: host, isHTTPS: isHTTPS, hostMatches: hostMatches, remotes: remotes,
                                original: original, desired: desired)
    }

    func apply(_ review: AssignmentReview, profileService: ProfileService) async throws -> RepositoryAssignment {
        guard review.hostMatches, !review.isHTTPS else { throw RepositoryChangeError.incompatibleRemote }
        guard let command = review.after[Self.commandKey], await profileService.command(for: review.profile) == command else {
            throw RepositoryChangeError.stale
        }
        try Task.checkCancellation()
        _ = try await profileService.write(review.profile)
        try Task.checkCancellation()
        let path = review.repositoryPath
        try replace(path: path, expected: review.before, desired: review.after, remotes: review.remotes)
        return RepositoryAssignment(id: UUID(), repositoryPath: path, normalizedRemotes: review.remotes.map(normalizeRemote),
            profileID: review.profile.id, previousSSHCommand: review.original[Self.commandKey], assignedCommand: command,
            previousGitConfiguration: review.original.filter { review.desired[$0.key] != nil },
            appliedGitConfiguration: review.desired, createdAt: Date())
    }

    // Direct assignment is reserved for a fresh repository. Existing mappings require a review.
    func assign(repositoryPath: String, profile: SSHProfile, profileService: ProfileService) async throws -> RepositoryAssignment {
        let plan = try await review(repositoryPath: repositoryPath, profile: profile, profileService: profileService, assignments: [])
        return try await apply(plan, profileService: profileService)
    }

    private func restoredValues(for assignment: RepositoryAssignment, current: [String: String]) -> [String: String] {
        var result = current
        result[Self.commandKey] = assignment.previousSSHCommand
        for key in (assignment.appliedGitConfiguration ?? [:]).keys where key != Self.commandKey {
            result[key] = assignment.previousGitConfiguration?[key]
        }
        return result
    }

    private func removal(_ assignment: RepositoryAssignment) throws -> RepositoryChange {
        let current = try values(assignment.repositoryPath)
        guard Self.matches(assignment, values: current) else { throw RepositoryChangeError.stale }
        return RepositoryChange(before: current, after: restoredValues(for: assignment, current: current),
                                previous: assignment, applied: nil)
    }

    func remove(_ assignment: RepositoryAssignment) throws -> RepositoryChange {
        let change = try removal(assignment)
        try replace(path: assignment.repositoryPath, expected: change.before, desired: change.after)
        return change
    }

    func unassign(_ assignment: RepositoryAssignment) throws -> Bool {
        do { _ = try remove(assignment); return true }
        catch RepositoryChangeError.stale { return false }
    }

    func undo(_ change: RepositoryChange) throws {
        guard let binding = change.applied ?? change.previous else { throw RepositoryChangeError.stale }
        try replace(path: binding.repositoryPath, expected: change.after, desired: change.before)
    }

    func restoreForProfileDeletion(_ assignments: [RepositoryAssignment]) throws {
        let changes = try assignments.map(removal)
        var restored: [RepositoryChange] = []
        do {
            for (assignment, change) in zip(assignments, changes) {
                try replace(path: assignment.repositoryPath, expected: change.before, desired: change.after)
                restored.append(change)
            }
        } catch {
            var failed = false
            for change in restored.reversed() {
                do { try undo(change) } catch { failed = true }
            }
            if failed { throw RepositoryChangeError.restoreFailed }
            throw error
        }
    }

    /// Stage through Git's parser in its exclusive lockfile. A failed command, stale read or
    /// verification error leaves the live file untouched. Only the final rename publishes.
    private func replace(path: String, expected: [String: String], desired: [String: String], remotes: [String]? = nil) throws {
        _ = try verifiedRoot(path)
        let trees = try git(path, ["worktree", "list", "--porcelain", "-z"])
        guard trees.split(separator: "\0").filter({ $0.hasPrefix("worktree ") }).count == 1 else { throw RepositoryChangeError.shared }
        let config = try git(path, ["rev-parse", "--path-format=absolute", "--git-path", "config"])
        let lock = config + ".lock"
        let fileManager = FileManager.default
        let attributes = try fileManager.attributesOfItem(atPath: config)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let mode = attributes[.posixPermissions] as? NSNumber else { throw RepositoryChangeError.invalidConfig }
        let fd = open(lock, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw RepositoryChangeError.inUse }
        var published = false
        defer { if !published { unlink(lock) } }
        let staged = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let original = try Data(contentsOf: URL(fileURLWithPath: config))
        try staged.write(contentsOf: original)
        try staged.close()
        if let remotes, try Self.remoteURLs(git(path, ["remote", "-v"])) != remotes {
            throw RepositoryChangeError.stale
        }
        guard try values(path, file: lock) == expected else { throw RepositoryChangeError.stale }
        let keys = Self.fields.filter { expected[$0] != desired[$0] }
        for key in keys {
            let operation = desired[key].map { ["--replace-all", key, $0] } ?? ["--unset-all", key]
            _ = try git(path, ["config", "--file", lock] + operation)
        }
        guard try values(path, file: lock) == desired else { throw RepositoryChangeError.invalidConfig }
        guard try Data(contentsOf: URL(fileURLWithPath: config)) == original else { throw RepositoryChangeError.stale }
        if keys.isEmpty { return }
        guard chmod(lock, mode.uint16Value) == 0, rename(lock, config) == 0 else { throw RepositoryChangeError.inUse }
        published = true
    }

    func normalizeRemote(_ remote: String) -> String {
        var value = remote.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: value), let host = url.host {
            value = host + url.path
        } else if let host = Self.remoteHost(value), let colon = value.firstIndex(of: ":") {
            value = host + "/" + value[value.index(after: colon)...]
        }
        if value.hasSuffix(".git") { value.removeLast(4) }
        return value
    }

    private func gitConfiguration(for profile: SSHProfile) -> [String: String] {
        guard let identity = profile.gitIdentity else { return [:] }
        var values: [String: String] = [:]
        if let name = identity.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { values["user.name"] = name }
        if let email = identity.email?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty { values["user.email"] = email }
        if let key = identity.signingKeyPath?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty { values["gpg.format"] = "ssh"; values["user.signingkey"] = key }
        if identity.signCommits { values["commit.gpgsign"] = "true" }
        return values
    }
}
