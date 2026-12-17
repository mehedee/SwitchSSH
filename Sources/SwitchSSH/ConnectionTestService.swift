import Foundation

enum ConnectionTestStatus: String, Sendable {
    case success = "Connected"
    case attention = "Attention"
    case failure = "Failed"

    var symbol: String { switch self { case .success: "checkmark.circle.fill"; case .attention: "exclamationmark.triangle.fill"; case .failure: "xmark.octagon.fill" } }
}

struct ConnectionTestResult: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let status: ConnectionTestStatus
    let summary: String
    let command: String
    let output: String
}

actor ConnectionTestService {
    static let options = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10",
                          "-o", "StrictHostKeyChecking=yes", "-o", "UpdateHostKeys=no", "-o", "AddKeysToAgent=no"]

    func test(profile: SSHProfile, profileConfig: URL) -> ConnectionTestResult {
        let arguments = ["-F", profileConfig.path] + Self.options + ["-T", "--", profile.hostAlias]
        let command = terminalCommand("/usr/bin/ssh", arguments)
        do {
            let result = try ProcessRunner.run("/usr/bin/ssh", arguments: arguments, timeout: 14)
            return interpret(result, title: profile.name, command: command, git: false)
        } catch {
            return .init(title: profile.name, status: .attention, summary: error.localizedDescription, command: command, output: "")
        }
    }

    func test(assignment: RepositoryAssignment, profile: SSHProfile?, profiles: ProfileService) async -> ConnectionTestResult {
        let path = assignment.repositoryPath
        let name = URL(fileURLWithPath: path).lastPathComponent
        func skipped(_ reason: String) -> ConnectionTestResult {
            .init(title: name, status: .attention, summary: reason, command: "", output: "")
        }
        guard let profile, profile.id == assignment.profileID else { return skipped("Choose an available account first.") }
        let trusted = await profiles.command(for: profile)
        guard trusted == assignment.assignedCommand else { return skipped("Review the repository’s SSH settings before testing.") }
        do {
            let configured = try ProcessRunner.run("/usr/bin/git", arguments: ["-C", path, "config", "--local", "--get-all", "core.sshCommand"], timeout: 5)
            guard configured.status == 0, configured.stdout == trusted + "\n" else {
                return skipped("Git settings changed outside SwitchSSH. Review this repository before testing.")
            }
            let origin = try ProcessRunner.run("/usr/bin/git", arguments: ["-C", path, "remote", "get-url", "origin"], timeout: 5)
            let url = origin.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            guard origin.status == 0, RepositoryService.accepts(url, profile: profile) else {
                return skipped("This repository needs an SSH origin matching the selected account.")
            }
            _ = try await profiles.write(profile)
            let ssh = trusted + " " + Self.options.joined(separator: " ")
            let command = "cd \(shellQuoted(path)) && GIT_ALLOW_PROTOCOL=ssh GIT_SSH_COMMAND=\(shellQuoted(ssh)) git ls-remote --heads origin"
            let result = try ProcessRunner.run("/usr/bin/git", arguments: ["-C", path, "ls-remote", "--heads", "origin"],
                environment: ["GIT_SSH_COMMAND": ssh, "GIT_ALLOW_PROTOCOL": "ssh", "GIT_TERMINAL_PROMPT": "0"], timeout: 18)
            return interpret(result, title: name, command: command, git: true)
        } catch { return skipped(error.localizedDescription) }
    }

    func interpret(_ result: ProcessResult, title: String, command: String, git: Bool) -> ConnectionTestResult {
        let output = sanitized(result.stderr + result.stdout)
        let lower = output.lowercased()
        func report(_ status: ConnectionTestStatus, _ message: String) -> ConnectionTestResult {
            .init(title: title, status: status, summary: message, command: command, output: output)
        }
        if lower.contains("remote host identification has changed") || lower.contains("host key for") && lower.contains("has changed") {
            return report(.failure, "Host key changed. Verify its fingerprint with the provider before updating Known Hosts.")
        }
        if lower.contains("host key verification failed") || lower.contains("host key is known for") {
            return report(.attention, "Host unverified. Check the provider’s published fingerprint before trusting this host.")
        }
        if ["could not resolve hostname", "network is unreachable", "connection timed out", "no route to host"].contains(where: lower.contains) {
            return report(.attention, "Couldn’t reach the host. Check the network and test again.")
        }
        if lower.contains("permission denied") || lower.contains("agent refused operation") {
            return report(.failure, "Authentication failed. Check that the key is unlocked in SSH Keys and registered with the provider.")
        }
        let accepted = !git && ["successfully authenticated", "welcome to gitlab", "shell access is disabled"].contains(where: lower.contains)
        if result.status == 0 || accepted {
            return report(.success, git ? "Git reached origin with the selected account." : "The server accepted this account’s SSH identity.")
        }
        return report(.failure, git ? "Git couldn’t read origin with this account." : "The server couldn’t verify this SSH identity.")
    }

    private func sanitized(_ value: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return value.replacingOccurrences(of: home, with: "~").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private func terminalCommand(_ executable: String, _ arguments: [String]) -> String { ([executable] + arguments).map(shellQuoted).joined(separator: " ") }
    private func shellQuoted(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
