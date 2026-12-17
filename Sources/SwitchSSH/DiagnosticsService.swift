import Foundation

enum DiagnosticStatus: String, Codable {
    case available = "Available"
    case attention = "Attention"
    case unavailable = "Unavailable"
}

struct DiagnosticItem: Identifiable, Codable {
    var id = UUID()
    var label: String
    var value: String
    var status: DiagnosticStatus
}

struct DiagnosticSnapshot: Codable {
    var system: [DiagnosticItem]
    var tools: [DiagnosticItem]
    var environment: [DiagnosticItem]
    var generatedAt: Date

    var redactedReport: String {
        let sections = [("System", system), ("Tools", tools), ("SSH Environment", environment)]
        return (["\(BrandingService.displayName) Diagnostic Report", "Generated: \(generatedAt.formatted())"] + sections.flatMap { title, items in ["", "[\(title)]"] + items.map { "\($0.label): \($0.value) [\($0.status.rawValue)]" } }).joined(separator: "\n")
    }
}

enum DiagnosticsService {
    static func scan(store: SwitchSSHStore, keyCount: Int, hostCount: Int) async -> DiagnosticSnapshot {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser
            let sshDirectory = home.appendingPathComponent(".ssh", isDirectory: true)
            let config = sshDirectory.appendingPathComponent("config")
            let generated = sshDirectory.appendingPathComponent("switchssh", isDirectory: true)
            let appData = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SwitchSSH")
            let osVersion = process("/usr/bin/sw_vers", ["-productVersion"]) ?? ProcessInfo.processInfo.operatingSystemVersionString
            let osBuild = process("/usr/bin/sw_vers", ["-buildVersion"]) ?? "Unknown"
            let architecture = process("/usr/bin/uname", ["-m"]) ?? "Unknown"
            let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"
            let sshVersion = process("/usr/bin/ssh", ["-V"], includeError: true) ?? "Unavailable"
            let gitVersion = process("/usr/bin/git", ["--version"]) ?? "Unavailable"
            let toolPaths = ["ssh": "/usr/bin/ssh", "ssh-keygen": "/usr/bin/ssh-keygen", "ssh-add": "/usr/bin/ssh-add", "git": "/usr/bin/git"]
            var tools = [DiagnosticItem(label: "OpenSSH", value: sshVersion, status: sshVersion == "Unavailable" ? .unavailable : .available), DiagnosticItem(label: "Git", value: gitVersion, status: gitVersion == "Unavailable" ? .unavailable : .available)]
            tools += toolPaths.map { DiagnosticItem(label: $0.key, value: $0.value, status: fm.isExecutableFile(atPath: $0.value) ? .available : .unavailable) }.sorted { $0.label < $1.label }
            let agentPresent = !(ProcessInfo.processInfo.environment["SSH_AUTH_SOCK"] ?? "").isEmpty
            tools.append(DiagnosticItem(label: "SSH agent", value: agentPresent ? "Socket detected" : "No socket detected", status: agentPresent ? .available : .attention))
            tools.append(DiagnosticItem(label: "Keychain integration", value: "Apple OpenSSH supported", status: .available))

            let sshPermissions = permissions(at: sshDirectory)
            let configReadable = fm.isReadableFile(atPath: config.path)
            let configParses = !configReadable || (try? ProcessRunner.run("/usr/bin/ssh", arguments: ["-G", "github.com"]).status) == 0
            let missingKeys = store.profiles.filter { !fm.fileExists(atPath: $0.privateKeyPath) }.count
            let missingRepositories = store.assignments.filter { !fm.fileExists(atPath: $0.repositoryPath) }.count
            let driftedAssignments = store.assignments.filter { assignment in
                guard fm.fileExists(atPath: assignment.repositoryPath), let result = try? ProcessRunner.run("/usr/bin/git", arguments: ["-C", assignment.repositoryPath, "config", "--local", "--get", "core.sshCommand"]) else { return false }
                return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) != assignment.assignedCommand
            }.count
            let environment = [
                DiagnosticItem(label: "~/.ssh directory", value: fm.fileExists(atPath: sshDirectory.path) ? "Present • permissions \(sshPermissions)" : "Missing", status: fm.fileExists(atPath: sshDirectory.path) ? (sshPermissions == "700" ? .available : .attention) : .attention),
                DiagnosticItem(label: "SSH config", value: configReadable ? (configParses ? "Readable and parseable" : "Parse failed") : "Not present", status: configReadable ? (configParses ? .available : .attention) : .attention),
                DiagnosticItem(label: "\(BrandingService.displayName) account directory", value: fm.fileExists(atPath: generated.path) ? "Present" : "Created when an account is written", status: .available),
                DiagnosticItem(label: "Inventory", value: "\(keyCount) keys • \(hostCount) hosts • \(store.profiles.count) accounts • \(store.assignments.count) assignments", status: .available),
                DiagnosticItem(label: "Missing key paths", value: "\(missingKeys)", status: missingKeys == 0 ? .available : .attention),
                DiagnosticItem(label: "Missing repositories", value: "\(missingRepositories)", status: missingRepositories == 0 ? .available : .attention),
                DiagnosticItem(label: "Changed Git assignments", value: "\(driftedAssignments)", status: driftedAssignments == 0 ? .available : .attention)
            ]
            let system = [
                DiagnosticItem(label: "macOS", value: "\(osVersion) (\(osBuild))", status: .available),
                DiagnosticItem(label: "Architecture", value: architecture, status: architecture == "arm64" ? .available : .attention),
                DiagnosticItem(label: BrandingService.displayName, value: appVersion, status: .available),
                DiagnosticItem(label: "Application data", value: appData.path.replacingOccurrences(of: home.path, with: "~"), status: .available),
                DiagnosticItem(label: "Generated profiles", value: generated.path.replacingOccurrences(of: home.path, with: "~"), status: .available)
            ]
            return DiagnosticSnapshot(system: system, tools: tools, environment: environment, generatedAt: Date())
        }.value
    }

    private static func process(_ launchPath: String, _ arguments: [String], includeError: Bool = false) -> String? {
        guard let result = try? ProcessRunner.run(launchPath, arguments: arguments), result.status == 0 else { return nil }
        let output = includeError && result.stdout.isEmpty ? result.stderr : result.stdout
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func permissions(at url: URL) -> String {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path), let permissions = attributes[.posixPermissions] as? NSNumber else { return "unknown" }
        return String(permissions.intValue, radix: 8)
    }
}
