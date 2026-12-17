import Foundation
import XCTest
@testable import SwitchSSH

/// Actual Git files, an isolated profile directory and an inert private-key placeholder.
/// No network requests, SSH agent calls, credentials or commits are needed.
final class SwitchingTests: XCTestCase, @unchecked Sendable {
    private struct Fixture {
        let directory: URL
        let service = RepositoryService()
        let profiles: ProfileService
        let work: SSHProfile
        let personal: SSHProfile
        var path: String { directory.path }
        var lock: URL { directory.appendingPathComponent(".git/config.lock") }

        init() throws {
            directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
                .appendingPathComponent("SwitchSSH test \(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            profiles = ProfileService(directory: directory.appendingPathComponent("profiles"))
            let key = directory.appendingPathComponent("placeholder")
            try Data().write(to: key)
            work = SSHProfile(id: UUID(), name: "Work", hostAlias: "work", hostname: "example.com",
                privateKeyPath: key.path, knownHostsPaths: [], useKeychain: false,
                gitIdentity: GitIdentitySettings(name: "Work", email: "work@example.com",
                    signingKeyPath: key.path + ".pub", signCommits: true), createdAt: Date(), updatedAt: Date())
            personal = SSHProfile(id: UUID(), name: "Personal", hostAlias: "personal", hostname: "example.com",
                privateKeyPath: key.path, knownHostsPaths: [], useKeychain: false, createdAt: Date(), updatedAt: Date())
            try git("init", "--quiet", "--template=")
            try git("remote", "add", "origin", "git@example.com:org/project.git")
        }

        func cleanup() { try? FileManager.default.removeItem(at: directory) }

        func git(_ arguments: String...) throws {
            let result = try ProcessRunner.run("/usr/bin/git", arguments: ["-C", path] + arguments,
                environment: ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"], timeout: 10)
            guard result.status == 0 else { throw RepositoryChangeError.invalidConfig }
        }

        func review(_ profile: SSHProfile, replacing previous: RepositoryAssignment? = nil) async throws -> AssignmentReview {
            try await service.review(repositoryPath: path, profile: profile, profileService: profiles,
                                     assignments: previous.map { [$0] } ?? [])
        }

        func assignWork() async throws -> RepositoryAssignment {
            try await service.apply(review(work), profileService: profiles)
        }
    }

    func testUnavailableKeyAndNestedDirectoryAreRejected() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.service.checkAccountKey(f.work)
        try FileManager.default.removeItem(atPath: f.work.privateKeyPath)
        do {
            try await f.service.checkAccountKey(f.work)
            XCTFail("A missing private key must block switching")
        } catch RepositoryChangeError.missingKey {}
        let nested = f.directory.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        do {
            _ = try await f.service.inspect(repositoryPath: nested.path)
            XCTFail("A nested folder cannot silently switch its parent repository")
        } catch RepositoryChangeError.unavailable {}
    }

    func testCloneRejectsIncompatibleRemotesBeforeWritingAnything() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let cloner = RepositoryCloneService()
        let destination = f.directory.appendingPathComponent("clone")
        for remote in ["https://example.com/org/project.git", "git@other.example.com:org/project", "--upload-pack=example"] {
            do {
                _ = try await cloner.clone(remote: remote, destination: destination.path, profile: f.work, profileService: f.profiles)
                XCTFail("Unsafe clone input was accepted")
            } catch RepositoryChangeError.incompatibleRemote {}
        }
        let profileURL = await f.profiles.configURL(for: f.work)
        XCTAssertFalse(FileManager.default.fileExists(atPath: profileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testProfileCommandSafelyQuotesApostrophesAndSpaces() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let profiles = ProfileService(directory: f.directory.appendingPathComponent("user's profiles"))
        let command = await profiles.command(for: f.work)
        // Set positional parameters only. No SSH process runs.
        let result = try ProcessRunner.run("/bin/sh", arguments: ["-c", "set -- \(command)\nprintf '%s' \"$3\""])
        let config = await profiles.configURL(for: f.work)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.stdout, config.path)
    }

    func testSwitchClearsOldIdentityAndUndoThenRemoveRestoresOriginal() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try f.git("config", "core.sshCommand", "original command")
        try f.git("config", "user.name", "  Original Name  ")
        try f.git("config", "user.email", "")
        try f.git("config", "commit.gpgsign", "false")
        let initial = try await f.review(f.work)
        let work = try await f.service.apply(initial, profileService: f.profiles)
        let change = try await f.review(f.personal, replacing: work)
        XCTAssertFalse(change.hasDrift)
        XCTAssertEqual(change.before["user.email"], "work@example.com")
        XCTAssertEqual(change.before["gpg.format"], "ssh")
        let personal = try await f.service.apply(change, profileService: f.profiles)
        let actual = try await f.review(f.work, replacing: personal)
        var expected = initial.before
        expected["core.sshCommand"] = personal.assignedCommand
        XCTAssertEqual(actual.before, expected)
        XCTAssertEqual(personal.previousSSHCommand, "original command")

        let undo = RepositoryChange(before: change.before, after: change.after, previous: work, applied: personal)
        let saved = try JSONEncoder().encode(undo)
        try await f.service.undo(JSONDecoder().decode(RepositoryChange.self, from: saved))
        let restored = try await f.review(f.work, replacing: work)
        XCTAssertEqual(restored.before, initial.after)
        XCTAssertFalse(restored.hasDrift)
        _ = try await f.service.remove(work)
        let final = try await f.review(f.work)
        XCTAssertEqual(final.before, initial.before)
    }

    func testExternalEditsBlockStaleReviewRemovalAndUndoUntilReviewed() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let initial = try await f.review(f.work)
        let work = try await f.service.apply(initial, profileService: f.profiles)
        let stale = try await f.review(f.personal, replacing: work)
        try f.git("config", "user.email", "external@example.com")
        do {
            _ = try await f.service.apply(stale, profileService: f.profiles)
            XCTFail("A stale review was applied")
        } catch RepositoryChangeError.stale {}
        let removed = try await f.service.unassign(work)
        XCTAssertFalse(removed)
        do {
            try await f.service.undo(RepositoryChange(before: initial.before, after: initial.after, previous: nil, applied: work))
            XCTFail("Undo replaced external changes")
        } catch RepositoryChangeError.stale {}
        let repair = try await f.review(f.work, replacing: work)
        XCTAssertTrue(repair.hasDrift)
        XCTAssertEqual(repair.before["user.email"], "external@example.com")
        let repaired = try await f.service.apply(repair, profileService: f.profiles)
        _ = try await f.service.remove(repaired)
        let final = try await f.review(f.work)
        XCTAssertEqual(final.before, initial.before)
    }

    func testChangedRemoteAndMismatchedPushURLCannotBeApplied() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let initial = try await f.review(f.work)
        try f.git("remote", "set-url", "--push", "origin", "git@other.example.com:org/repo.git")
        do {
            _ = try await f.service.apply(initial, profileService: f.profiles)
            XCTFail("Remote changes must invalidate the review")
        } catch RepositoryChangeError.stale {}
        let mismatch = try await f.review(f.work)
        XCTAssertFalse(mismatch.hostMatches)
        try f.git("remote", "set-url", "origin", "https://example.com/org/project.git")
        let https = try await f.review(f.work)
        XCTAssertTrue(https.isHTTPS)
        do {
            _ = try await f.service.apply(https, profileService: f.profiles)
            XCTFail("HTTPS cannot use the SSH account")
        } catch RepositoryChangeError.incompatibleRemote {}
        XCTAssertEqual(initial.before, https.before)
    }

    func testDuplicateSettingsAreNeverFlattened() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try f.git("config", "--add", "user.email", "one@example.com")
        try f.git("config", "--add", "user.email", "two@example.com")
        do {
            _ = try await f.review(f.work)
            XCTFail("Multiple local email entries are ambiguous")
        } catch RepositoryChangeError.invalidConfig {}
    }

    func testProfileDeletionRollsBackEarlierRepositoriesOnLockFailure() async throws {
        let first = try Fixture()
        defer { first.cleanup() }
        let second = try Fixture()
        defer { second.cleanup() }
        let a = try await first.assignWork()
        let b = try await first.service.assign(repositoryPath: second.path, profile: first.work, profileService: first.profiles)
        let marker = Data("busy".utf8)
        try marker.write(to: second.lock)
        do {
            try await first.service.restoreForProfileDeletion([a, b])
            XCTFail("The second lock belongs to another Git process")
        } catch RepositoryChangeError.inUse {}
        XCTAssertEqual(try Data(contentsOf: second.lock), marker)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.lock.path))
        let restored = try await first.review(first.work, replacing: a)
        XCTAssertFalse(restored.hasDrift)
    }

    func testScannerDetectsSigningDriftWithoutRepositoryRoot() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let work = try await f.assignWork()
        let scanner = RepositoryIntelligenceService()
        let initial = await scanner.scan(roots: [], assignments: [work], profiles: [f.work])
        XCTAssertEqual(initial.first?.health, .healthy)
        try f.git("config", "commit.gpgsign", "false")
        let changed = await scanner.scan(roots: [], assignments: [work], profiles: [f.work])
        XCTAssertEqual(changed.first?.health, .drifted)
    }
}
