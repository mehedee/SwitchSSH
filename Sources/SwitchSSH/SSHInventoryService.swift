import Foundation

actor SSHInventoryService {
    private let fileManager = FileManager.default

    func scan(directory: URL? = nil, accountPaths: [String] = []) -> (keys: [SSHKeyRecord], hosts: [SSHHostRecord]) {
        let home = fileManager.homeDirectoryForCurrentUser
        let sshDirectory = directory ?? home.appendingPathComponent(".ssh", isDirectory: true)
        let configURLs = collectConfigFiles(startingAt: sshDirectory.appendingPathComponent("config"))
        let hosts = configURLs.flatMap(parseHosts)
        let keyURLs = collectKeyCandidates(in: sshDirectory, hosts: hosts, accountPaths: accountPaths)
        let keys = keyURLs.map(inspectKey)
        return (keys.filter(\.isUsable), hosts)
    }

    private func collectConfigFiles(startingAt root: URL) -> [URL] {
        var seen = Set<String>()
        var queue = [root]
        var result = [URL]()
        while let current = queue.popLast(), fileManager.fileExists(atPath: current.path) {
            let resolved = current.resolvingSymlinksInPath().path
            guard seen.insert(resolved).inserted, let text = try? String(contentsOf: current, encoding: .utf8) else { continue }
            result.append(current)
            let parent = current.deletingLastPathComponent()
            for line in text.split(whereSeparator: \.isNewline) {
                let parts = line.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace)
                guard parts.count > 1, parts[0].lowercased() == "include" else { continue }
                for rawPath in parts.dropFirst() {
                    let expanded = NSString(string: String(rawPath)).expandingTildeInPath
                    let url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : parent.appendingPathComponent(expanded)
                    if url.path.contains("*") || url.path.contains("?") {
                        let directory = url.deletingLastPathComponent()
                        let pattern = url.lastPathComponent
                        let items = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
                        queue.append(contentsOf: items.filter { $0.lastPathComponent.range(of: pattern, options: .regularExpression) != nil })
                    } else { queue.append(url) }
                }
            }
        }
        return result
    }

    private func parseHosts(configURL: URL) -> [SSHHostRecord] {
        guard let text = try? String(contentsOf: configURL, encoding: .utf8) else { return [] }
        var records = [SSHHostRecord]()
        var aliases = [String]()
        var settings = [String: [String]]()
        func flush() {
            for alias in aliases where !alias.contains("*") && !alias.contains("?") && !alias.hasPrefix("!") {
                records.append(SSHHostRecord(
                    id: UUID(), alias: alias, sourcePath: configURL.path,
                    hostname: settings["hostname"]?.last, user: settings["user"]?.last,
                    port: settings["port"]?.last.flatMap(Int.init), identityPaths: settings["identityfile"] ?? [],
                    knownHostsPaths: settings["userknownhostsfile"] ?? []
                ))
            }
        }
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let parts = rawLine.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace)
            guard let first = parts.first else { continue }
            let key = first.lowercased()
            if key == "host" {
                flush(); aliases = parts.dropFirst().map(String.init); settings = [:]
            } else if !aliases.isEmpty, parts.count > 1 {
                settings[key, default: []].append(parts.dropFirst().joined(separator: " "))
            }
        }
        flush()
        return records
    }

    private func collectKeyCandidates(in directory: URL, hosts: [SSHHostRecord], accountPaths: [String]) -> [URL] {
        var urls = Set<URL>()
        if let enumerator = fileManager.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator {
                let name = url.lastPathComponent
                if name == "known_hosts" || name == "config" || name.hasSuffix(".pub") { continue }
                if name.hasSuffix(".key") || name.hasPrefix("id_") || fileManager.fileExists(atPath: url.path + ".pub") { urls.insert(url) }
            }
        }
        for path in hosts.flatMap(\.identityPaths) + accountPaths {
            urls.insert(URL(fileURLWithPath: NSString(string: path).expandingTildeInPath))
        }
        return urls.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }.sorted { $0.path < $1.path }
    }

    private func inspectKey(url: URL) -> SSHKeyRecord {
        let result = try? ProcessRunner.run("/usr/bin/ssh-keygen", arguments: ["-lf", url.path])
        let output = result?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parts = output.split(separator: " ", omittingEmptySubsequences: true)
        let fingerprint = parts.count > 1 ? String(parts[1]) : nil
        let algorithm = parts.last.map(String.init)
        let publicURL = URL(fileURLWithPath: url.path + ".pub")
        let encrypted = (try? String(contentsOf: url, encoding: .utf8).contains("ENCRYPTED")) ?? false
        return SSHKeyRecord(id: UUID(), privatePath: url.path, publicPath: fileManager.fileExists(atPath: publicURL.path) ? publicURL.path : nil,
                            fingerprint: fingerprint, algorithm: algorithm, comment: nil, isEncrypted: encrypted, isUsable: result?.status == 0)
    }
}
