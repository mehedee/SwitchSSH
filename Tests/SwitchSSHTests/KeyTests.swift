import Foundation
import XCTest
@testable import SwitchSSH

/// Agent calls use a scripted runner and key files live in a temporary directory,
/// so these tests never reach the user's agent, Keychain or ~/.ssh.
final class KeyTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("switchssh-key-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    // MARK: Agent

    func testIdentityParsingKeepsCommentSpacesAndDropsCertificateDuplicate() {
        let output = "256 SHA256:aaa work laptop (2026) (ED25519)\n256 SHA256:aaa work laptop (ED25519-CERT)\n3072 SHA256:bbb (RSA)\nnoise\n"
        XCTAssertEqual(SSHAgentService.identities(from: output), [
            AgentIdentity(bits: "256", fingerprint: "SHA256:aaa", comment: "work laptop (2026)", algorithm: "ED25519"),
            AgentIdentity(bits: "3072", fingerprint: "SHA256:bbb", comment: "", algorithm: "RSA")
        ])
    }

    func testEmptyAgentIsNotReportedAsUnavailable() {
        let empty = SSHAgentService.snapshot(from: ProcessResult(status: 1, stdout: "The agent has no identities.\n", stderr: ""))
        XCTAssertEqual(empty, SSHAgentSnapshot(status: .available, identities: []))
        let refused = SSHAgentService.snapshot(from: ProcessResult(status: 1, stdout: "", stderr: "error fetching identities: communication failed\n"))
        XCTAssertEqual(refused.status, .unavailable("error fetching identities: communication failed"))
        XCTAssertEqual(SSHAgentService.snapshot(from: ProcessResult(status: 2, stdout: "", stderr: "")).status, .unavailable("The SSH agent did not respond."))
    }

    func testLoadPassesLifetimeAndKeychainButNeverThePassphraseAsAnArgument() async throws {
        let expected: [(AgentKeyLifetime, [String])] = [(.fifteenMinutes, ["-t", "900"]), (.oneHour, ["-t", "3600"]), (.eightHours, ["-t", "28800"]), (.session, [])]
        for (lifetime, arguments) in expected {
            let tool = ScriptedTool([ProcessResult(status: 0, stdout: "", stderr: "")])
            try await SSHAgentService(runTool: tool.run).load(keyPath: "/k/id", lifetime: lifetime, useKeychain: lifetime == .oneHour, passphrase: "secret")
            let requests = await tool.requests
            XCTAssertEqual(requests.map(\.arguments), [(lifetime == .oneHour ? ["--apple-use-keychain"] : []) + arguments + ["/k/id"]])
            XCTAssertEqual(requests.first?.passphrase, "secret")
        }
    }

    func testSilentLoadFailureExplainsThePassphraseProblem() async {
        func failure(passphrase: String, keychain: Bool, protected: Bool?, status: Int32 = 1) async -> SSHAgentError? {
            let tool = ScriptedTool([ProcessResult(status: status, stdout: "", stderr: "")])
            do { try await SSHAgentService(runTool: tool.run).load(keyPath: "/k/id", lifetime: .session, useKeychain: keychain, passphrase: passphrase, isPassphraseProtected: protected); return nil }
            catch { return error as? SSHAgentError }
        }
        let wrong = await failure(passphrase: "x", keychain: false, protected: true)
        let missing = await failure(passphrase: "", keychain: false, protected: true)
        let keychain = await failure(passphrase: "", keychain: true, protected: true)
        let offline = await failure(passphrase: "", keychain: false, protected: false, status: 2)
        let lineBreak = await failure(passphrase: "a\nb", keychain: false, protected: true)
        XCTAssertEqual([wrong, missing, keychain, offline, lineBreak], [.incorrectPassphrase, .passphraseRequired, .keychainPassphraseMissing, .unavailable, .invalidPassphrase])
    }

    func testUnloadChecksTheFileAndConfirmsRemoval() async throws {
        let listed = ProcessResult(status: 0, stdout: "256 SHA256:aaa work (ED25519)\n", stderr: "")
        let empty = ProcessResult(status: 1, stdout: "The agent has no identities.\n", stderr: "")
        let ok = ProcessResult(status: 0, stdout: "", stderr: "")

        let success = ScriptedTool([listed, listed, ok, empty])
        try await SSHAgentService(runTool: success.run).unload(keyPath: "/k/id", fingerprint: "SHA256:aaa")
        let requests = await success.requests
        XCTAssertEqual(requests[2].arguments, ["-d", "/k/id"])

        let replaced = ScriptedTool([listed, ProcessResult(status: 0, stdout: "256 SHA256:zzz other (ED25519)\n", stderr: "")])
        await assertThrows(SSHAgentError.keyFileChanged) { try await SSHAgentService(runTool: replaced.run).unload(keyPath: "/k/id", fingerprint: "SHA256:aaa") }
        let replacedRequests = await replaced.requests
        XCTAssertFalse(replacedRequests.contains { $0.arguments.first == "-d" }, "A replaced key file must not unload another identity")

        let stuck = ScriptedTool([listed, listed, ok, listed])
        await assertThrows(SSHAgentError.stillLoaded) { try await SSHAgentService(runTool: stuck.run).unload(keyPath: "/k/id", fingerprint: "SHA256:aaa") }
    }

    /// `ssh-keygen -y` reads its passphrase the same way as `ssh-add`, without an agent.
    func testAskpassHelperDeliversPassphraseAndDeclinesCleanly() async throws {
        // Decomposed "é": Foundation decomposes process arguments, which is how this fixture sets the passphrase.
        let secret = #"p a$s"\n%s"# + "e\u{301}"
        let key = try makeKey("locked", passphrase: secret)
        func derive(_ passphrase: String) async throws -> ProcessResult {
            try await SSHToolProcess.run(SSHToolRequest(executable: "/usr/bin/ssh-keygen", arguments: ["-y", "-f", key.privatePath], timeout: 20, passphrase: passphrase))
        }
        let good = try await derive(secret)
        XCTAssertEqual(good.status, 0, good.stderr)
        XCTAssertTrue(good.stdout.hasPrefix("ssh-ed25519 "))
        let wrong = try await derive("wrong"), declined = try await derive("")
        XCTAssertNotEqual(wrong.status, 0)
        XCTAssertNotEqual(declined.status, 0)
    }

    // MARK: Key files

    func testProtectionIsDetectedInOpenSSHAndPEMFormats() async throws {
        let service = SSHKeyManagementService()
        let open = await service.isPassphraseProtected(try makeKey("open"))
        let locked = await service.isPassphraseProtected(try makeKey("locked", passphrase: "secret"))
        let pem = await service.isPassphraseProtected(try makeKey("pem", passphrase: "secret", type: ["-t", "rsa", "-b", "2048", "-m", "PEM"]))
        let missing = await service.isPassphraseProtected(record("/missing/key", fingerprint: nil))
        XCTAssertEqual([open, locked, pem, missing], [false, true, true, nil])
    }

    func testPublicKeyIsCopiedOnlyWhenItMatches() async throws {
        let service = SSHKeyManagementService()
        let key = try makeKey("work"), other = try makeKey("other")
        let publicPath = try XCTUnwrap(key.publicPath)
        let original = try String(contentsOfFile: publicPath, encoding: .utf8)
        let copied = try await service.validatedPublicKey(for: key)
        XCTAssertEqual(copied, original.trimmingCharacters(in: .newlines))

        try String(contentsOfFile: try XCTUnwrap(other.publicPath), encoding: .utf8).write(toFile: publicPath, atomically: true, encoding: .utf8)
        await assertThrows(SSHKeyManagementError.mismatchedPublicKey) { _ = try await service.validatedPublicKey(for: key) }

        // The scanned fingerprint can come from a swapped .pub file; the private key header still disagrees.
        var swapped = key; swapped.fingerprint = other.fingerprint
        await assertThrows(SSHKeyManagementError.mismatchedPublicKey) { _ = try await service.validatedPublicKey(for: swapped) }

        for bad in [try String(contentsOfFile: key.privatePath, encoding: .utf8), original + original, "", "ssh-rsa " + original.split(separator: " ")[1]] {
            try bad.write(toFile: publicPath, atomically: true, encoding: .utf8)
            await assertThrows(SSHKeyManagementError.invalidPublicKey) { _ = try await service.validatedPublicKey(for: key) }
        }
        try FileManager.default.removeItem(atPath: publicPath)
        await assertThrows(SSHKeyManagementError.missingPublicKey) { _ = try await service.validatedPublicKey(for: key) }
    }

    func testDeletionRefusesSystemAndReplacedKeys() async throws {
        let service = SSHKeyManagementService()
        let key = try makeKey("managed")
        var system = key; system.ownership = .systemManaged
        await assertThrows(SSHKeyManagementError.systemKeyProtected) { try await service.delete(system) }
        var replaced = key; replaced.fingerprint = "SHA256:reviewed-earlier"
        await assertThrows(SSHKeyManagementError.keyFileChanged) { try await service.delete(replaced) }
        await assertThrows(SSHKeyManagementError.keyFileChanged) { _ = try await service.rotate(replaced, type: .ed25519, comment: "", passphrase: "", existingFingerprints: []) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: key.privatePath))
        try await service.delete(key)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    // MARK: Inventory and preferences

    func testInventoryMatchesByFingerprintAndFilters() {
        let work = record("/k/id_work", fingerprint: "SHA256:a"), old = record("/k/id_old", fingerprint: "SHA256:b"), odd = record("/k/id_odd", fingerprint: nil)
        let health = [KeyHealth(privatePath: old.privatePath, permissions: "644", publicKeyPresent: false, duplicateFingerprint: false, modifiedAt: nil, rotationDate: nil, issues: ["Matching public key is missing"])]
        let identities = ["SHA256:a", "SHA256:x"].map { AgentIdentity(bits: "256", fingerprint: $0, comment: "c", algorithm: "ED25519") }

        let items = KeyInventory.items(keys: [work, old, odd], health: health, identities: identities, status: .available)
        XCTAssertEqual(items.map(\.state), [.loaded, .notLoaded, .unverifiable, .loaded])
        XCTAssertEqual(items.last?.origin, "Agent only")
        XCTAssertNil(items.last?.key)
        XCTAssertEqual(KeyInventory.filter(items, by: .loaded).map(\.id), ["file:/k/id_work", "agent:SHA256:x"])
        XCTAssertEqual(KeyInventory.filter(items, by: .attention).map(\.id), ["file:/k/id_old"])

        let offline = KeyInventory.items(keys: [work], health: [], identities: identities, status: .unavailable("down"))
        XCTAssertEqual(offline.map(\.state), [.unavailable])
    }

    func testKeychainAndFirstUsePreferencesAreIndependent() async throws {
        let service = ProfileService(directory: directory)
        func agentLines(_ autoLoad: Bool?, _ keychain: Bool) async throws -> [String] {
            let url = try await service.write(profile(autoLoad: autoLoad, useKeychain: keychain))
            return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("AddKeys") || $0.hasPrefix("UseKeychain") }
        }
        let legacyOn = try await agentLines(nil, true), legacyOff = try await agentLines(nil, false)
        let loadOnly = try await agentLines(true, false), keychainOnly = try await agentLines(false, true)
        XCTAssertEqual([legacyOn, legacyOff, loadOnly, keychainOnly], [["AddKeysToAgent yes", "UseKeychain yes"], [], ["AddKeysToAgent yes"], ["UseKeychain yes"]])
    }

    func testProfilesSavedBeforeFirstUsePreferenceStillDecode() throws {
        let legacy = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Work","hostAlias":"w","hostname":"example.com","privateKeyPath":"/k","useKeychain":true}"#
        let decoded = try JSONDecoder().decode(SSHProfile.self, from: Data(legacy.utf8))
        XCTAssertNil(decoded.autoLoad)
        XCTAssertTrue(decoded.loadsOnFirstUse)
        let saved = profile(autoLoad: false, useKeychain: true)
        XCTAssertEqual(try JSONDecoder().decode(SSHProfile.self, from: JSONEncoder().encode(saved)).autoLoad, false)
    }

    // MARK: Helpers

    private func makeKey(_ name: String, passphrase: String = "", type: [String] = ["-t", "ed25519", "-a", "4"]) throws -> SSHKeyRecord {
        let path = directory.appendingPathComponent(name).path
        let made = try ProcessRunner.run("/usr/bin/ssh-keygen", arguments: ["-q"] + type + ["-f", path, "-N", passphrase, "-C", "\(name) key"], timeout: 20)
        XCTAssertEqual(made.status, 0, made.stderr)
        let listed = try ProcessRunner.run("/usr/bin/ssh-keygen", arguments: ["-lf", path + ".pub"], timeout: 5)
        return record(path, publicPath: path + ".pub", fingerprint: String(listed.stdout.split(separator: " ")[1]), ownership: .appManaged)
    }

    private func record(_ path: String, publicPath: String? = nil, fingerprint: String?, ownership: SSHKeyOwnership = .systemManaged) -> SSHKeyRecord {
        SSHKeyRecord(id: UUID(), privatePath: path, publicPath: publicPath, fingerprint: fingerprint, algorithm: "(ED25519)", comment: nil, isEncrypted: false, isUsable: true, ownership: ownership)
    }

    private func profile(autoLoad: Bool?, useKeychain: Bool) -> SSHProfile {
        SSHProfile(id: UUID(), name: "Work", hostAlias: "work", hostname: "example.com", privateKeyPath: "/k/id", knownHostsPaths: [], useKeychain: useKeychain, autoLoad: autoLoad, createdAt: Date(), updatedAt: Date())
    }

    private func assertThrows<E: Error & Equatable>(_ expected: E, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> Void) async {
        do { try await body(); XCTFail("Expected \(expected)", file: file, line: line) }
        catch { XCTAssertEqual(error as? E, expected, file: file, line: line) }
    }
}

/// Returns prepared results in order and records every request.
private actor ScriptedTool {
    private(set) var requests: [SSHToolRequest] = []
    private var results: [ProcessResult]

    init(_ results: [ProcessResult]) { self.results = results }

    @Sendable nonisolated func run(_ request: SSHToolRequest) async throws -> ProcessResult { try await next(request) }

    private func next(_ request: SSHToolRequest) throws -> ProcessResult {
        requests.append(request)
        guard !results.isEmpty else { throw SSHAgentError.failed("Unexpected request") }
        return results.removeFirst()
    }
}
