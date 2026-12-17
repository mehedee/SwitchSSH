import AppKit
import SwiftUI
import XCTest
@testable import SwitchSSH

final class RevampTests: XCTestCase {
    private var directory: URL!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    @MainActor private func fixtureModel() -> AppModel {
        AppModel(startAutomatically: false,
                 storage: AppStorage(baseURL: directory.appendingPathComponent("state")),
                 profiles: ProfileService(directory: directory.appendingPathComponent("profiles")))
    }

    private func account() -> SSHProfile {
        SSHProfile(id: UUID(), name: "Work", hostAlias: "work", hostname: "example.test",
                   privateKeyPath: "/Demo/keys/work", knownHostsPaths: ["/Demo/trust"], useKeychain: false,
                   createdAt: Date(), updatedAt: Date())
    }

    func testSyncExcludesPathsHostsAndSetupAndPreservesNewerEdits() throws {
        var local = SwitchSSHStore()
        local.profiles = [account()]
        local.onboarding.projectPath = "/Demo/unreleased"
        local.onboarding.accountID = local.profiles[0].id
        let original = CloudPreferences(local)
        let json = String(decoding: try JSONEncoder().encode(original), as: UTF8.self)
        XCTAssertFalse(json.contains("Demo"))
        XCTAssertFalse(json.contains("example.test"))
        XCTAssertFalse(json.contains("onboarding"))
        var other = local
        other.profiles[0].name = "Team"
        other.profiles[0].updatedAt.addTimeInterval(1)
        other.appearance = .dark
        local.appearance = .light
        let incoming = CloudPreferences(other)
        incoming.apply(to: &local, original: original)
        XCTAssertEqual(local.appearance, .light)
        XCTAssertEqual(local.profiles.first?.name, "Team")
        local.profiles[0].name = "Local"
        local.profiles[0].updatedAt.addTimeInterval(1)
        incoming.apply(to: &local, original: original)
        XCTAssertEqual(local.profiles.first?.name, "Local")
        let restored = try JSONDecoder().decode(SwitchSSHStore.self, from: JSONEncoder().encode(local))
        XCTAssertEqual(restored.onboarding.accountID, restored.profiles.first?.id)
        XCTAssertEqual(restored.onboarding.projectPath, "/Demo/unreleased")
        XCTAssertFalse(restored.ambientMotionEnabled)
        XCTAssertTrue(PreferenceSection.data.matches("recovery"))
        XCTAssertTrue(PreferenceSection.security.matches("Touch ID"))
    }

    func testInventoryIgnoresCommentsAndFindsCustomKey() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "#\n# Host commented\nHost actual # note\n Hostname example.test\n".write(to: dir.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        let key = dir.appendingPathComponent("engineering")
        let result = try ProcessRunner.run("/usr/bin/ssh-keygen", arguments: ["-q", "-t", "ed25519", "-N", "", "-C", "fixture", "-f", key.path])
        XCTAssertEqual(result.status, 0)
        let scan = await SSHInventoryService().scan(directory: dir)
        XCTAssertEqual(scan.hosts.map(\.alias), ["actual"])
        XCTAssertEqual(scan.keys.count, 1)
        let discovered = try XCTUnwrap(scan.keys.first?.privatePath)
        let actual = try FileManager.default.attributesOfItem(atPath: discovered)
        let expected = try FileManager.default.attributesOfItem(atPath: key.path)
        XCTAssertEqual(try XCTUnwrap(actual[.systemFileNumber] as? NSNumber), try XCTUnwrap(expected[.systemFileNumber] as? NSNumber))
    }

    func testConnectionReviewAndHostTrustWithoutNetwork() async throws {
        let tester = ConnectionTestService()
        XCTAssertTrue(ConnectionTestService.options.contains("StrictHostKeyChecking=yes"))
        XCTAssertTrue(ConnectionTestService.options.contains("UpdateHostKeys=no"))
        let cases: [(String, ConnectionTestStatus)] = [
            ("REMOTE HOST IDENTIFICATION HAS CHANGED! successfully authenticated", .failure),
            ("Host key verification failed.", .attention), ("Could not resolve hostname example.test", .attention),
            ("Permission denied (publickey).", .failure), ("Successfully authenticated", .success)
        ]
        for (text, expected) in cases {
            let result = await tester.interpret(.init(status: 1, stdout: "", stderr: text), title: "Work", command: "", git: false)
            XCTAssertEqual(result.status, expected)
        }
        var profile = account()
        let profiles = ProfileService(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let assignment = RepositoryAssignment(id: UUID(), repositoryPath: "/Demo/Unknown", normalizedRemotes: [], profileID: profile.id, previousSSHCommand: nil, assignedCommand: "unexpected", createdAt: Date())
        let result = await tester.test(assignment: assignment, profile: profile, profiles: profiles)
        XCTAssertEqual(result.status, .attention)
        XCTAssertTrue(result.command.isEmpty)
        profile.privateKeyPath += "\nHost other"
        do { _ = try await profiles.write(profile); XCTFail("Accepted injected configuration") } catch { }
    }

    @MainActor
    func testLockClearsTransientData() {
        let model = fixtureModel()
        XCTAssertFalse(model.canRevealData)
        model.store.appLock.enabled = true
        model.isLoaded = true
        model.showingOnboarding = true
        model.successMessage = "sample repository"
        model.errorMessage = "sample account"
        XCTAssertTrue(model.canRevealData)
        model.lockNow()
        XCTAssertFalse(model.canRevealData)
        XCTAssertFalse(model.showingOnboarding)
        XCTAssertNil(model.successMessage)
        XCTAssertNil(model.errorMessage)
    }

    @MainActor
    func testReviewCompensatesFailedSaveAndAllowsRetryAndUndo() async throws {
        let model = fixtureModel()
        model.isLoaded = true
        let repository = directory.appendingPathComponent("example")
        let key = directory.appendingPathComponent("fixture")
        try Data("sample".utf8).write(to: key)
        var work = account()
        work.privateKeyPath = key.path
        model.store.profiles = [work]
        func git(_ arguments: [String]) throws -> ProcessResult {
            try ProcessRunner.run("/usr/bin/git", arguments: ["-C", repository.path] + arguments)
        }
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        XCTAssertEqual(try git(["init", "-q"]).status, 0)
        let review = try await model.reviewAssignment(profile: work, to: repository.path)
        // A file occupying the snapshot directory causes save to fail after Git verifies its change.
        let obstruction = directory.appendingPathComponent("state/Snapshots", isDirectory: false)
        try FileManager.default.removeItem(at: obstruction)
        try Data("fixture".utf8).write(to: obstruction)
        let failed = await model.applyReview(review, rescan: false)
        XCTAssertFalse(failed)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertTrue(model.store.assignments.isEmpty)
        XCTAssertTrue(model.store.auditEvents.isEmpty)
        XCTAssertEqual(try git(["config", "--local", "--get", "core.sshCommand"]).status, 1)
        try FileManager.default.removeItem(at: obstruction)
        let succeeded = await model.applyReview(review, rescan: false)
        XCTAssertTrue(succeeded)
        let event = try XCTUnwrap(model.store.auditEvents.first)
        XCTAssertTrue(model.canUndo(event))
        let reloaded = await AppStorage(baseURL: directory.appendingPathComponent("state")).load()
        XCTAssertEqual(reloaded.store.assignments.first?.profileID, work.id)
        await model.rollbackAuditEvent(event)
        XCTAssertTrue(model.store.assignments.isEmpty)
        XCTAssertFalse(model.canUndo(event))
        XCTAssertEqual(try git(["config", "--local", "--get", "core.sshCommand"]).status, 1)
    }

    /// Opt-in AppKit captures. Only this test's own hosting views are rendered, with synthetic records.
    @MainActor
    func testNativeWindows() async throws {
        guard let location = ProcessInfo.processInfo.environment["SWITCHSSH_UI_EVIDENCE_DIR"], NSScreen.main != nil else {
            throw XCTSkip("Set SWITCHSSH_UI_EVIDENCE_DIR on a Mac with a window session.")
        }
        let directory = URL(fileURLWithPath: location, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let model = fixtureModel()
        model.isLoaded = true
        let work = account()
        model.store.profiles = [work]
        model.keys = [.init(id: UUID(), privatePath: work.privateKeyPath, publicPath: work.privateKeyPath + ".pub", fingerprint: "SHA256:SampleFingerprint", algorithm: "ED25519", comment: "Work", isEncrypted: true, isUsable: true)]
        model.agentStatus = .available
        model.agentIdentities = [.init(bits: "256", fingerprint: "SHA256:SampleFingerprint", comment: "Work", algorithm: "ED25519")]
        for name in ["api-server", "design-system", "website"] {
            let remote = "git@example.test:studio/\(name).git"
            let assigned = name != "website"
            let path = "/Demo/Projects/" + name
            model.repositoryRecords.append(.init(path: path, remotes: [remote], primaryRemote: remote, remoteHost: "example.test", remoteOwner: "studio", gitUserName: "Sam", gitUserEmail: "sam@example.test", currentSSHCommand: nil, assignedProfileID: assigned ? work.id : nil, health: assigned ? .healthy : .unassigned, healthDetail: assigned ? "Local settings match" : "Choose an account", validatedAt: Date()))
            if assigned {
                model.store.assignments.append(.init(id: UUID(), repositoryPath: path, normalizedRemotes: [remote], profileID: work.id, previousSSHCommand: nil, assignedCommand: "ssh", createdAt: Date()))
            }
        }
        func host<V: View>(_ view: V, _ width: CGFloat, _ height: CGFloat) -> NSWindow {
            let controller = NSHostingController(rootView: view.environmentObject(model).frame(width: width, height: height).background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentViewController: controller)
            window.title = "SwitchSSH"
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: width, height: height))
            window.appearance = NSAppearance(named: .aqua)
            window.orderFront(nil)
            return window
        }
        func capture(_ window: NSWindow, _ name: String) async throws {
            try await Task.sleep(for: .milliseconds(450))
            let view = try XCTUnwrap(window.contentView)
            view.layoutSubtreeIfNeeded()
            let output = directory.appendingPathComponent(name + ".png")
            if CGPreflightScreenCaptureAccess(), window.windowNumber > 0 {
                let shot = try ProcessRunner.run("/usr/sbin/screencapture", arguments: ["-x", "-o", "-l", String(window.windowNumber), output.path], timeout: 4)
                if shot.status == 0 {
                    XCTAssertNotNil(NSImage(contentsOf: output))
                    return
                }
            }
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let png = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 4000)
            try png.write(to: directory.appendingPathComponent(name + ".png"))
        }
        let window = host(ContentView(), 1120, 740)
        defer { window.close() }
        try await capture(window, "repositories")
        func searchField(_ view: NSView) -> NSSearchField? {
            if let search = view as? NSSearchField { return search }
            for child in view.subviews {
                if let found = searchField(child) { return found }
            }
            return nil
        }
        let commandK = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "k", charactersIgnoringModifiers: "k", isARepeat: false, keyCode: 40))
        XCTAssertTrue(window.performKeyEquivalent(with: commandK))
        window.appearance = NSAppearance(named: .darkAqua)
        model.destination = .keys
        try await capture(window, "keys")
        XCTAssertNil(model.destination)
        let menu = host(MenuBarView(), 355, 370)
        defer { menu.close() }
        try await capture(menu, "menu")
        menu.orderOut(nil)
        let settings = host(SettingsView(), 860, 650)
        defer { settings.close() }
        try await capture(settings, "settings")
        if let field = searchField(try XCTUnwrap(settings.contentView)), settings.makeFirstResponder(field) {
            field.currentEditor()?.insertText("Touch ID")
            try await capture(settings, "security")
            XCTAssertEqual(settings.title, "Security")
        } else { XCTFail("Settings search was unavailable") }
        settings.orderOut(nil)
        let setup = host(SetupJourneyView {}, 590, 420)
        defer { setup.close() }
        try await capture(setup, "setup")
        setup.orderOut(nil)
        model.store.appLock.enabled = true
        model.lockNow()
        try await capture(window, "locked")
        XCTAssertFalse(model.canRevealData)
    }
}
