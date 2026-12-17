import Foundation

enum VerificationFailure: Error { case failed(String) }
func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws { if !condition() { throw VerificationFailure.failed(message) } }

@main
struct PersistenceHarness {
    static func main() async throws {
        let legacyJSON = #"{"appearance":"dark","appIcon":"forest","accent":"forest","ambientMotionEnabled":false,"glassIntensity":0.6,"profiles":[],"assignments":[],"pendingAssignments":[]}"#.data(using: .utf8)!
        let migrated = try JSONDecoder().decode(SwitchSSHStore.self, from: legacyJSON)
        try expect(migrated.schemaVersion == 6, "Legacy schema did not migrate")
        try expect(migrated.theme == .forest, "Legacy forest accent did not migrate")
        try expect(migrated.appIcon == .terminalKey, "Legacy icon did not fall back safely")

        var custom = SwitchSSHStore()
        custom.accentSelection = .custom(CodableRGBAColor(red: 0.12, green: 0.34, blue: 0.56, alpha: 1))
        let roundTrip = try JSONDecoder().decode(SwitchSSHStore.self, from: JSONEncoder().encode(custom))
        try expect(roundTrip.accentSelection == custom.accentSelection, "Custom accent failed round trip")
        try expect(SSHKeyType.ed25519.arguments == ["-t", "ed25519", "-a", "100"], "Ed25519 arguments changed")
        try expect(SSHKeyType.rsa4096.arguments.contains("4096"), "RSA 4096 arguments missing")
        try expect(SSHKeyType.ecdsa521.arguments.suffix(2) == ["-b", "521"], "ECDSA P-521 arguments changed")
        try expect(SwitchSSHStore().appLock.inactivity == .fiveMinutes, "Default lock interval changed")
        try expect(LockInterval.focusLost.seconds == 0, "Focus Lost interval changed")
        try expect(LockInterval.oneMinute.seconds == 60, "One-minute lock interval changed")
        try expect(LockInterval.never.seconds == nil, "Never must not schedule an inactivity lock")
        var lockPolicy = AppLockSettings()
        lockPolicy.enabled = true
        lockPolicy.inactivity = .oneMinute
        try expect(AppLockPolicy.delayedFocusLossInterval(lockPolicy) == 60, "One-minute focus-loss timer was not scheduled")
        try expect(!AppLockPolicy.focusLossIntervalExpired(lockPolicy, elapsed: 59), "One-minute lock fired early")
        try expect(AppLockPolicy.focusLossIntervalExpired(lockPolicy, elapsed: 60), "One-minute lock did not fire")
        lockPolicy.inactivity = .focusLost
        try expect(AppLockPolicy.locksImmediatelyOnFocusLoss(lockPolicy), "Focus Lost lock did not fire")
        lockPolicy.inactivity = .never
        try expect(AppLockPolicy.delayedFocusLossInterval(lockPolicy) == nil, "Never scheduled a timer")
        let legacyLockJSON = #"{"enabled":true,"requireOnLaunch":true,"lockOnForeground":true,"lockOnMacLock":true,"inactivity":300}"#.data(using: .utf8)!
        let migratedLock = try JSONDecoder().decode(AppLockSettings.self, from: legacyLockJSON)
        try expect(migratedLock.inactivity == .focusLost && !migratedLock.lockOnForeground, "Legacy focus-loss setting did not migrate")
        try expect(SwitchSSHStore().onboarding.lastActiveStep == .welcome, "Onboarding default changed")
        try expect(SwitchSSHStore().fontSize == 13 && migrated.fontSize >= 9, "Font-size preference did not migrate safely")
        try expect(migrated.repositoryRoots.isEmpty && migrated.profileRules.isEmpty && migrated.auditEvents.isEmpty, "Git-first defaults did not migrate safely")
        try expect(!migrated.premiumUnlocked && !migrated.recoveryEnabled && migrated.keyOwnership.isEmpty, "Premium, Recovery, or ownership did not default safely")

        let entitlement = PremiumEntitlementService.shared
        entitlement.configure(isUnlocked: false)
        try expect(!entitlement.isUnlocked(), "Premium was not locked by default")
        for invalid in ["saveme", "SAVEME", "Save Me", " SaveMe", "SaveMe ", "SAVEme"] {
            do { _ = try entitlement.unlock(withCode: invalid); throw VerificationFailure.failed("Invalid activation code succeeded") }
            catch PremiumEntitlementError.invalidActivationCode { }
        }
        do { try entitlement.requirePremium(.sync); throw VerificationFailure.failed("Sync bypassed Premium") }
        catch PremiumEntitlementError.premiumRequired(.sync) { }
        do { try entitlement.requirePremium(.security); throw VerificationFailure.failed("Security bypassed Premium") }
        catch PremiumEntitlementError.premiumRequired(.security) { }
        do { try entitlement.requirePremium(.recovery); throw VerificationFailure.failed("Recovery bypassed Premium") }
        catch PremiumEntitlementError.premiumRequired(.recovery) { }
        try expect(BrandingService.displayName == "SwitchSSH", "Base branding was incorrect")
        _ = try entitlement.unlock(withCode: "SaveMe")
        try expect(entitlement.isUnlocked() && BrandingService.displayName == "SwitchSSH+", "Premium activation or branding failed")

        var premiumRoundTrip = SwitchSSHStore()
        premiumRoundTrip.premiumUnlocked = true
        premiumRoundTrip.keyOwnership["SHA256:test"] = .appManaged
        let decodedPremium = try JSONDecoder().decode(SwitchSSHStore.self, from: JSONEncoder().encode(premiumRoundTrip))
        try expect(decodedPremium.premiumUnlocked && decodedPremium.keyOwnership["SHA256:test"] == .appManaged, "Premium or ownership persistence failed")
        try expect(!decodedPremium.recoveryEnabled, "Premium activation enabled Recovery")
        entitlement.configure(isUnlocked: decodedPremium.premiumUnlocked)
        try expect(BrandingService.displayName == "SwitchSSH+", "Persisted Premium did not restore runtime branding")

        let profileID = UUID()
        let record = RepositoryRecord(path: "/Projects/acme/widget", remotes: ["git@github.com:acme/widget.git"], primaryRemote: "git@github.com:acme/widget.git", remoteHost: "github.com", remoteOwner: "acme", gitUserName: nil, gitUserEmail: nil, currentSSHCommand: nil, assignedProfileID: nil, health: .unassigned, healthDetail: "", validatedAt: Date())
        let lowRule = ProfileRule(name: "Host fallback", profileID: UUID(), remoteHostname: "github.com", priority: 10)
        let highRule = ProfileRule(name: "Acme", profileID: profileID, remoteOwner: "acme", priority: 100)
        let suggestions = await RepositoryIntelligenceService().suggestions(records: [record], rules: [lowRule, highRule])
        try expect(suggestions.count == 1 && suggestions[0].profileID == profileID && suggestions[0].reason.contains("owner"), "Rule priority or explanation failed")
        let conflicting = ProfileRule(name: "Conflict", profileID: UUID(), remoteOwner: "acme", priority: 100)
        let conflictSuggestions = await RepositoryIntelligenceService().suggestions(records: [record], rules: [highRule, conflicting])
        try expect(conflictSuggestions.isEmpty, "Equal-priority conflicting rules must not select silently")
        let normalizedCloneURL = await RepositoryCloneService().normalizedSSHURL("https://github.com/acme/widget")
        try expect(normalizedCloneURL == "git@github.com:acme/widget.git", "HTTPS clone preview normalization failed")

        let importedHost = SSHHostRecord(id: UUID(), alias: "github-work", sourcePath: "archive", hostname: "github.com", user: "git", port: 22, identityPaths: [], knownHostsPaths: [])
        let localHost = SSHHostRecord(id: UUID(), alias: "GitHub-Work", sourcePath: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config").path, hostname: "github.com", user: "git", port: 22, identityPaths: [], knownHostsPaths: [])
        let manifest = ArchiveManifest(createdAt: Date(), profiles: [], assignments: [], publicKeys: [:], knownHosts: [:], privateKeys: [:], hosts: [importedHost])
        let importPlan = await ImportService().plan(manifest, existingKeys: [], existingHosts: [localHost])
        try expect(importPlan.conflicts.count == 1 && importPlan.conflicts[0].kind == .host, "Case-insensitive Host conflict was not detected")

        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("SwitchSSHTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let storage = AppStorage(baseURL: temporary)
        var stored = SwitchSSHStore()
        stored.profiles = [SSHProfile(id: UUID(), name: "Test", hostAlias: "example", hostname: "example.com", privateKeyPath: "/missing/key", knownHostsPaths: [], useKeychain: false, createdAt: Date(), updatedAt: Date())]
        stored.keyOwnership["SHA256:persisted-app-key"] = .appManaged
        stored.premiumUnlocked = true
        stored.recoveryEnabled = true
        entitlement.configure(isUnlocked: false)
        do { try await storage.enableRecovery(stored); throw VerificationFailure.failed("AppStorage bypassed the Recovery Premium boundary") }
        catch PremiumEntitlementError.premiumRequired(.recovery) { }
        do { _ = try await storage.availableSnapshots(); throw VerificationFailure.failed("Recovery snapshot reads bypassed Premium") }
        catch PremiumEntitlementError.premiumRequired(.recovery) { }
        _ = try entitlement.unlock(withCode: "SaveMe")
        let snapshotsAfterBlockedEnable = try await storage.availableSnapshots()
        try expect(snapshotsAfterBlockedEnable.isEmpty, "Blocked Recovery enable created a snapshot")
        stored.premiumUnlocked = false
        stored.recoveryEnabled = false
        try await storage.save(stored)
        stored.theme = .forest
        try await storage.save(stored)
        let snapshotsWhileOff = try await storage.availableSnapshots()
        try expect(snapshotsWhileOff.isEmpty, "Recovery OFF created an automatic snapshot")
        stored.premiumUnlocked = true
        stored.recoveryEnabled = true
        try await storage.enableRecovery(stored)
        var snapshots = try await storage.availableSnapshots()
        try expect(snapshots.count == 1, "Enabling Recovery did not create exactly one initial snapshot")
        stored.theme = .ocean
        try await storage.save(stored)
        snapshots = try await storage.availableSnapshots()
        try expect(!snapshots.isEmpty, "Recovery ON stopped the existing snapshot workflow")
        let snapshotCount = snapshots.count
        stored.recoveryEnabled = false
        try await storage.save(stored)
        let snapshotsAfterDisable = try await storage.availableSnapshots()
        try expect(snapshotsAfterDisable.count == snapshotCount, "Recovery OFF created or deleted snapshots")
        try expect(snapshots[0].missingKeyPaths.count == 1, "Recovery validation did not flag a missing key")
        let normalReload = await storage.load()
        try expect(normalReload.recoveryCandidate == nil, "A normal launch incorrectly requested recovery")
        try expect(normalReload.store.premiumUnlocked && !normalReload.store.recoveryEnabled, "Persisted Premium or Recovery preference did not reload")
        try expect(normalReload.store.keyOwnership["SHA256:persisted-app-key"] == .appManaged, "App-key ownership did not survive AppStorage reload")

        let keyDirectory = temporary.appendingPathComponent("keys", isDirectory: true)
        try FileManager.default.createDirectory(at: keyDirectory, withIntermediateDirectories: true)
        let systemPrivate = keyDirectory.appendingPathComponent("system-key")
        try Data("system".utf8).write(to: systemPrivate)
        let systemKey = SSHKeyRecord(id: UUID(), privatePath: systemPrivate.path, publicPath: nil, fingerprint: "SHA256:system", algorithm: "ED25519", comment: nil, isEncrypted: false, isUsable: true, ownership: .systemManaged)
        let keyManager = SSHKeyManagementService()
        do { try await keyManager.delete(systemKey); throw VerificationFailure.failed("System key deletion was allowed") }
        catch SSHKeyManagementError.systemKeyProtected { }
        do { _ = try await keyManager.rotate(systemKey, type: .ed25519, comment: "", passphrase: "", existingFingerprints: []); throw VerificationFailure.failed("System key rotation was allowed") }
        catch SSHKeyManagementError.systemKeyProtected { }
        try expect(FileManager.default.fileExists(atPath: systemPrivate.path), "Protected System key was modified")

        let generatedURL = try await KeyGenerationService().generate(type: .ed25519, name: "app-key", directory: keyDirectory, comment: "test", passphrase: "", existingFingerprints: [])
        let firstFingerprint = try ProcessRunner.run("/usr/bin/ssh-keygen", arguments: ["-lf", generatedURL.path]).stdout.split(separator: " ")[1].description
        let appKey = SSHKeyRecord(id: UUID(), privatePath: generatedURL.path, publicPath: generatedURL.path + ".pub", fingerprint: firstFingerprint, algorithm: "ED25519", comment: nil, isEncrypted: false, isUsable: true, ownership: .appManaged)
        _ = try await keyManager.rotate(appKey, type: .ed25519, comment: "rotated", passphrase: "", existingFingerprints: [firstFingerprint])
        let rotatedFingerprint = try ProcessRunner.run("/usr/bin/ssh-keygen", arguments: ["-lf", generatedURL.path]).stdout.split(separator: " ")[1].description
        try expect(rotatedFingerprint != firstFingerprint, "App key rotation did not generate a new pair")
        var rotatedKey = appKey; rotatedKey.fingerprint = rotatedFingerprint
        try await keyManager.delete(rotatedKey)
        try expect(!FileManager.default.fileExists(atPath: generatedURL.path), "App key deletion failed")

        let repository = temporary.appendingPathComponent("repository")
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        _ = try ProcessRunner.run("/usr/bin/git", arguments: ["-C", repository.path, "init"])
        let discovered = await RepositoryIntelligenceService().scan(roots: [RepositoryRoot(path: temporary.path)], assignments: [], profiles: [])
        try expect(discovered.contains { $0.path == repository.standardizedFileURL.path }, "Repository-root scan did not discover hidden .git metadata")
        if let liveRoot = ProcessInfo.processInfo.environment["SWITCHSSH_SCAN_ROOT"] {
            let liveRepositories = await RepositoryIntelligenceService().scan(roots: [RepositoryRoot(path: liveRoot)], assignments: [], profiles: [])
            try expect(!liveRepositories.isEmpty, "Live repository root did not discover any Git repositories")
            print("Live repository scan discovered \(liveRepositories.count) repositories")
        }
        let assigned = "/usr/bin/ssh -F '/tmp/profile.conf'"
        _ = try ProcessRunner.run("/usr/bin/git", arguments: ["-C", repository.path, "config", "--local", "core.sshCommand", assigned])
        let assignment = RepositoryAssignment(id: UUID(), repositoryPath: repository.path, normalizedRemotes: [], profileID: UUID(), previousSSHCommand: nil, assignedCommand: assigned, createdAt: Date())
        try await RepositoryService().restoreForProfileDeletion([assignment])
        let restored = try ProcessRunner.run("/usr/bin/git", arguments: ["-C", repository.path, "config", "--local", "--get", "core.sshCommand"])
        try expect(restored.status != 0, "Profile deletion did not restore the default Git SSH state")

        _ = try ProcessRunner.run("/usr/bin/git", arguments: ["-C", repository.path, "config", "--local", "user.name", "Previous Author"])
        let fixtureKey = temporary.appendingPathComponent("fixture-key")
        try Data("temporary test key".utf8).write(to: fixtureKey)
        let identityProfile = SSHProfile(id: UUID(), name: "Work", hostAlias: "github-work", hostname: "github.com", privateKeyPath: fixtureKey.path, knownHostsPaths: [], useKeychain: false, gitIdentity: GitIdentitySettings(name: "Work Author", email: "work@example.test", signingKeyPath: "/tmp/test-key.pub", signCommits: true), createdAt: Date(), updatedAt: Date())
        let identityAssignment = try await RepositoryService().assign(repositoryPath: repository.path, profile: identityProfile, profileService: ProfileService(directory: temporary.appendingPathComponent("profiles")))
        let appliedAuthor = try ProcessRunner.run("/usr/bin/git", arguments: ["-C", repository.path, "config", "--local", "--get", "user.name"])
        try expect(appliedAuthor.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "Work Author", "Git identity bundle was not applied")
        let identityRestored = try await RepositoryService().unassign(identityAssignment)
        try expect(identityRestored, "Identity assignment could not be restored")
        let restoredAuthor = try ProcessRunner.run("/usr/bin/git", arguments: ["-C", repository.path, "config", "--local", "--get", "user.name"])
        try expect(restoredAuthor.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "Previous Author", "Previous Git author was not restored")

        let boundedOutput = try await ProcessRunner.runAsync("/bin/zsh", arguments: ["-c", "yes x | head -c 200000"], timeout: 5, outputLimit: 4096)
        try expect(boundedOutput.stdout.utf8.count == 4096, "Async process output was not bounded")
        print("Professional persistence checks passed")
    }
}
