import Foundation

enum ImportConflictKind: String { case key, host }
enum ImportConflictDecision: String, CaseIterable, Identifiable { case skip, replace; var id: String { rawValue }; var title: String { rawValue.capitalized } }
struct ImportConflict: Identifiable {
    let id: String; let kind: ImportConflictKind; let title: String; let localSummary: String; let importedSummary: String; let canReplace: Bool
}
struct ImportPlan { let manifest: ArchiveManifest; var conflicts: [ImportConflict]; var decisions: [String: ImportConflictDecision] }

actor ImportService {
    private let fileManager = FileManager.default

    func plan(_ manifest: ArchiveManifest, existingKeys: [SSHKeyRecord], existingHosts: [SSHHostRecord]) -> ImportPlan {
        var conflicts: [ImportConflict] = []
        for (path, data) in manifest.publicKeys {
            guard let fingerprint = fingerprint(data: data) else { continue }
            if let local = existingKeys.first(where: { $0.fingerprint == fingerprint }) { conflicts.append(ImportConflict(id: "key:\(path)", kind: .key, title: URL(fileURLWithPath: path).lastPathComponent, localSummary: "Existing fingerprint \(fingerprint) at \(local.privatePath)", importedSummary: "Imported key has the same fingerprint", canReplace: true)) }
        }
        for host in manifest.hosts {
            if let local = existingHosts.first(where: { $0.alias.caseInsensitiveCompare(host.alias) == .orderedSame }) { conflicts.append(ImportConflict(id: "host:\(host.alias.lowercased())", kind: .host, title: host.alias, localSummary: "\(local.user ?? "")@\(local.hostname ?? local.alias):\(local.port ?? 22)", importedSummary: "\(host.user ?? "")@\(host.hostname ?? host.alias):\(host.port ?? 22)", canReplace: local.sourcePath.hasSuffix("/.ssh/config") || local.sourcePath.hasSuffix("/config"))) }
        }
        return ImportPlan(manifest: manifest, conflicts: conflicts, decisions: Dictionary(uniqueKeysWithValues: conflicts.map { ($0.id, .skip) }))
    }

    func apply(_ plan: ImportPlan, existingProfiles: [SSHProfile], existingKeys: [SSHKeyRecord], hostManager: HostManagementService) async throws -> (profiles: [SSHProfile], pendingAssignments: [RepositoryAssignment]) {
        let manifest = plan.manifest
        let importID = UUID().uuidString.lowercased()
        let base = fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/switchssh/imported/\(importID)", isDirectory: true)
        try fileManager.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        var keyPaths = [String: String]()
        for (publicPath, data) in manifest.publicKeys {
            guard publicPath.hasSuffix(".pub"), plan.decisions["key:\(publicPath)"] == .skip, let fingerprint = fingerprint(data: data), let existing = existingKeys.first(where: { $0.fingerprint == fingerprint }) else { continue }
            keyPaths[String(publicPath.dropLast(4))] = existing.privatePath
        }
        for (originalPath, data) in manifest.privateKeys {
            let publicData = manifest.publicKeys[originalPath + ".pub"]
            if let publicData, let fingerprint = fingerprint(data: publicData), let existing = existingKeys.first(where: { $0.fingerprint == fingerprint }), plan.decisions["key:\(originalPath + ".pub")"] == .skip { keyPaths[originalPath] = existing.privatePath; continue }
            let target = uniqueTarget(in: base, preferredName: URL(fileURLWithPath: originalPath).lastPathComponent)
            try data.write(to: target, options: [.atomic])
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            keyPaths[originalPath] = target.path
            if let publicData = manifest.publicKeys[originalPath + ".pub"] {
                let publicTarget = URL(fileURLWithPath: target.path + ".pub")
                try publicData.write(to: publicTarget, options: [.atomic])
                try fileManager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: publicTarget.path)
            }
        }

        for host in manifest.hosts where plan.decisions["host:\(host.alias.lowercased())"] == .replace {
            try await hostManager.replace(host: host)
        }

        var knownHostsPaths = [String: String]()
        for (originalPath, data) in manifest.knownHosts {
            let target = uniqueTarget(in: base, preferredName: "known_hosts_\(URL(fileURLWithPath: originalPath).lastPathComponent)")
            try data.write(to: target, options: [.atomic])
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            knownHostsPaths[originalPath] = target.path
        }

        var names = Set(existingProfiles.map { $0.name.lowercased() })
        var newIDs = [UUID: UUID]()
        let profiles = manifest.profiles.map { imported -> SSHProfile in
            var profile = imported
            let originalID = profile.id
            profile.id = UUID()
            newIDs[originalID] = profile.id
            profile.name = uniqueName(profile.name, used: &names)
            if let importedKey = keyPaths[profile.privateKeyPath] { profile.privateKeyPath = importedKey }
            profile.knownHostsPaths = profile.knownHostsPaths.compactMap { knownHostsPaths[$0] ?? $0 }
            profile.createdAt = Date(); profile.updatedAt = Date()
            return profile
        }
        let pending = manifest.assignments.compactMap { assignment -> RepositoryAssignment? in
            guard let mappedID = newIDs[assignment.profileID] else { return nil }
            var value = assignment; value.id = UUID(); value.profileID = mappedID; value.createdAt = Date(); return value
        }
        return (profiles, pending)
    }

    private func fingerprint(data: Data) -> String? {
        let url = fileManager.temporaryDirectory.appendingPathComponent("switchssh-fingerprint-\(UUID().uuidString).pub")
        defer { try? fileManager.removeItem(at: url) }
        guard (try? data.write(to: url, options: .atomic)) != nil, let result = try? ProcessRunner.run("/usr/bin/ssh-keygen", arguments: ["-lf", url.path, "-E", "sha256"]), result.status == 0 else { return nil }
        return result.stdout.split(separator: " ").dropFirst().first.map(String.init)
    }

    private func uniqueTarget(in directory: URL, preferredName: String) -> URL {
        let clean = preferredName.isEmpty ? "imported_key" : preferredName
        var candidate = directory.appendingPathComponent(clean)
        var index = 2
        while fileManager.fileExists(atPath: candidate.path) { candidate = directory.appendingPathComponent("\(clean)-\(index)"); index += 1 }
        return candidate
    }

    private func uniqueName(_ base: String, used: inout Set<String>) -> String {
        let safeBase = base.isEmpty ? "Imported Account" : base
        var candidate = safeBase
        var index = 2
        while used.contains(candidate.lowercased()) { candidate = "\(safeBase) (Imported \(index))"; index += 1 }
        used.insert(candidate.lowercased())
        return candidate
    }
}
