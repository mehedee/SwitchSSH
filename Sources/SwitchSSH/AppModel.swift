import SwiftUI
import UniformTypeIdentifiers
import AppKit
import Combine

@MainActor
final class AppModel: ObservableObject {
    @Published var store = SwitchSSHStore()
    @Published var keys: [SSHKeyRecord] = []
    @Published var hosts: [SSHHostRecord] = []
    @Published var isScanning = false
    @Published var errorMessage: String?
    @Published var statusMessage = "Ready"
    @Published var pendingImport: ArchiveManifest?
    @Published var importPlan: ImportPlan?
    @Published var successMessage: String?
    @Published var recoveryCandidate: RecoveryCandidate?
    @Published var recoverySnapshots: [RecoveryCandidate] = []
    @Published var assignmentConfirmation: AssignmentConfirmation?
    @Published var isLoaded = false
    @Published var destination: SwitchSSHSection?
    @Published private(set) var syncing = false
    var canRevealData: Bool { isLoaded && !isLocked }
    private var needsStartup = true
    private var scanGeneration = UUID()
    @Published var showingOnboarding = false
    @Published var profileDeletionCandidate: ProfileDeletionCandidate?
    @Published var isLocked = false
    @Published var iCloudStatus = "Checking iCloud…"
    @Published var failedUnlockAttempts = 0
    @Published var isBiometricAuthenticating = false
    @Published var biometricFocusGeneration = 0
    @Published var connectionTestResult: ConnectionTestResult?
    @Published var isTestingConnection = false
    @Published var isMenuBarInserted = true
    @Published private(set) var menuBarIconImage: NSImage?
    @Published var repositoryRecords: [RepositoryRecord] = []
    @Published var profileSuggestions: [ProfileSuggestion] = []
    @Published var isScanningRepositories = false
    @Published var agentIdentities: [AgentIdentity] = []
    @Published var agentStatus: SSHAgentStatus = .checking
    /// Expiry times for keys loaded from this app, by fingerprint. `ssh-add` does not report lifetimes.
    @Published var agentKeyExpirations: [String: Date] = [:]
    @Published var keyHealth: [KeyHealth] = []
    @Published var hostTrust: [HostTrustRecord] = []
    @Published var activeOperationCount = 0
    @Published var lastRepositoryScanDuration: TimeInterval?
    @Published var recentOperationFailures = 0
    @Published var premiumFeatureRequest: PremiumFeature?
    @Published var keyDeletionCandidate: SSHKeyRecord?
    @Published var keyRotationCandidate: SSHKeyRecord?
    private var lockoutUntil: Date?
    private var inactiveSince: Date?
    private var inactivityLockTask: Task<Void, Never>?
    private var applicationIsActive = NSApplication.shared.isActive
    private var lifecycleCancellables = Set<AnyCancellable>()
    private var screenLockObserver: NSObjectProtocol?
    private var persistenceTask: Task<Void, Never>?
    private var attemptedBiometricGeneration: Int?
    private var iconImageCache: [AppIconChoice: NSImage] = [:]
    private var appliedIconChoice: AppIconChoice?
    private var repositoryScanTask: Task<Void, Never>?

    let inventory = SSHInventoryService()
    let profiles: ProfileService
    private let storage: AppStorage
    let repositories = RepositoryService()
    let importer = ImportService()
    let keyGenerator = KeyGenerationService()
    let hostManager = HostManagementService()
    let connectionTester = ConnectionTestService()
    let intelligence = RepositoryIntelligenceService()
    let cloner = RepositoryCloneService()
    let agent = SSHAgentService()
    let trust = HostTrustService()
    let keyManagement = SSHKeyManagementService()

    var displayName: String { BrandingService.displayName }
    var isPremiumUnlocked: Bool { store.premiumUnlocked }

    var colorScheme: ColorScheme? {
        switch store.appearance { case .system: nil; case .light: .light; case .dark: .dark }
    }

    var accentColor: Color {
        switch store.accentSelection {
        case .theme:
            return ThemePalette.palette(for: store.theme, scheme: colorScheme ?? .dark).primaryAccent
        case .custom(let custom):
            return custom.color
        case .preset(let preset):
            switch preset {
            case .teal: return Color(red: 0.19, green: 0.62, blue: 0.61)
            case .glass: return Color(red: 0.42, green: 0.50, blue: 0.76)
            case .forest: return Color(red: 0.35, green: 0.58, blue: 0.43)
            case .ocean: return Color(red: 0.20, green: 0.57, blue: 0.76)
            case .violet: return Color(red: 0.55, green: 0.40, blue: 0.78)
            case .rose: return Color(red: 0.78, green: 0.35, blue: 0.52)
            case .amber: return Color(red: 0.78, green: 0.52, blue: 0.23)
            }
        }
    }

    private let automaticServices: Bool

    init(startAutomatically: Bool = true, storage: AppStorage = .shared, profiles: ProfileService = ProfileService()) {
        self.storage = storage
        self.profiles = profiles
        automaticServices = startAutomatically
        guard startAutomatically else { return }
        installAppLockLifecycleObservers()
        Task { await load() }
    }

    func load() async {
        let result = await storage.load()
        let retainedStore = result.recoveryCandidate?.envelope.store
        // Installation changes also flag legacy stores. Preserve data when optional recovery is off.
        store = retainedStore ?? result.store
        PremiumEntitlementService.shared.configure(isUnlocked: store.premiumUnlocked || retainedStore?.premiumUnlocked == true)
        if PremiumEntitlementService.shared.isUnlocked() { store.premiumUnlocked = true }
        applyRuntimeBranding()
        applyAppIconPlacement()
        if PremiumEntitlementService.shared.isUnlocked() {
            recoveryCandidate = (retainedStore?.recoveryEnabled == true || store.recoveryEnabled) ? result.recoveryCandidate : nil
            recoverySnapshots = (try? await storage.availableSnapshots()) ?? []
        } else {
            recoveryCandidate = nil
            recoverySnapshots = []
        }
        if recoveryCandidate != nil {
            store = result.store
            store.premiumUnlocked = true
            if let retainedStore { store.appLock = retainedStore.appLock }
        }
        applySelectedIcon()
        let policy = retainedStore?.appLock ?? store.appLock
        isLocked = policy.enabled && policy.requireOnLaunch
        isLoaded = true
        await startAfterUnlock()
    }

    /// Resolve the lock policy before inventory, agent and repository work can start.
    private func startAfterUnlock() async {
        guard canRevealData, needsStartup else { return }
        needsStartup = false
        await refreshInventory()
        guard canRevealData else { needsStartup = true; return }
        await refreshAgent()
        guard canRevealData else { needsStartup = true; return }
        if recoveryCandidate == nil && store.assignments.isEmpty && !store.onboarding.dismissed {
            showingOnboarding = true
        }
        await ensureRepositoriesLoaded()
    }

    private func finishUnlock() {
        isLocked = false
        failedUnlockAttempts = 0
        errorMessage = nil
        Task { await startAfterUnlock() }
    }

    func refreshInventory() async {
        isScanning = true
        defer { isScanning = false }
        let result = await inventory.scan(accountPaths: store.profiles.map(\.privateKeyPath))
        guard canRevealData else { return }
        keys = result.keys.map { discovered in
            var key = discovered
            key.ownership = discovered.fingerprint.flatMap { store.keyOwnership[$0] } ?? .systemManaged
            return key
        }
        hosts = result.hosts
        statusMessage = "Found \(keys.count) keys and \(hosts.count) hosts"
        updateOnboardingProgress()
        async let health = KeyHealthService.inspect(keys: keys, rotationDates: store.keyRotationDates)
        async let trustRecords = trust.inspect(hosts: hosts)
        keyHealth = await health
        hostTrust = await trustRecords
    }

    func dismissOnboarding() { store.onboarding.dismissed = true; showingOnboarding = false; schedulePersist() }
    func restartOnboarding() { store.onboarding.dismissed = false; store.onboarding.lastActiveStep = firstIncompleteOnboardingStep; showingOnboarding = true; schedulePersist() }

    var firstIncompleteOnboardingStep: OnboardingStep {
        if keys.isEmpty { return .key }; if hosts.isEmpty { return .host }; if store.profiles.isEmpty { return .profile }; if store.assignments.isEmpty { return .repository }; return .repository
    }

    private func updateOnboardingProgress() {
        store.onboarding.completedSteps.insert(.welcome); store.onboarding.completedSteps.insert(.discover)
        if !keys.isEmpty { store.onboarding.completedSteps.insert(.key) }
        if !hosts.isEmpty { store.onboarding.completedSteps.insert(.host) }
        if !store.profiles.isEmpty { store.onboarding.completedSteps.insert(.profile) }
        if !store.assignments.isEmpty { store.onboarding.completedSteps.insert(.repository) }
        store.onboarding.lastActiveStep = firstIncompleteOnboardingStep
    }

    func persist() async {
        guard recoveryCandidate == nil else { return }
        do { try await storage.save(store) }
        catch { errorMessage = error.localizedDescription }
    }

    func schedulePersist() {
        persistenceTask?.cancel()
        persistenceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            await self.persist()
        }
    }

    @discardableResult
    func requirePremium(_ feature: PremiumFeature) -> Bool {
        do { try PremiumEntitlementService.shared.requirePremium(feature); return true }
        catch { premiumFeatureRequest = feature; return false }
    }

    func requestPremiumUnlock(for feature: PremiumFeature) {
        guard !store.premiumUnlocked else { return }
        premiumFeatureRequest = feature
    }

    @discardableResult
    func unlockPremium(withCode code: String) -> Bool {
        do {
            try PremiumEntitlementService.shared.unlock(withCode: code)
            store.premiumUnlocked = true
            premiumFeatureRequest = nil
            applyRuntimeBranding()
            schedulePersist()
            showConfirmation("SwitchSSH+ Premium unlocked permanently")
            return true
        } catch { return false }
    }

    func setRecoveryEnabled(_ enabled: Bool) async {
        if enabled {
            guard requirePremium(.recovery) else { return }
            store.recoveryEnabled = true
            do {
                try await storage.enableRecovery(store)
                recoverySnapshots = (try? await storage.availableSnapshots()) ?? []
                showConfirmation("Recovery enabled and the first snapshot was created")
            } catch {
                store.recoveryEnabled = false
                errorMessage = error.localizedDescription
            }
        } else {
            guard requirePremium(.recovery) else { return }
            store.recoveryEnabled = false
            await persist()
            showConfirmation("Recovery disabled; existing snapshots were preserved")
        }
    }

    func configureAppLock(passcode: String) {
        guard requirePremium(.security) else { return }
        guard passcode.count >= 6 else { errorMessage = "Choose an app-lock passcode with at least 6 characters."; return }
        do { try SecurityService.savePasscode(passcode); store.appLock.enabled = true; schedulePersist(); showConfirmation("App Lock enabled") }
        catch { errorMessage = error.localizedDescription }
    }

    func disableAppLock(passcode: String) {
        guard requirePremium(.security) else { return }
        guard SecurityService.verifyPasscode(passcode) else { errorMessage = "The recovery passcode is incorrect."; return }
        inactivityLockTask?.cancel(); inactiveSince = nil
        do { try SecurityService.removePasscode(); store.appLock.enabled = false; isLocked = false; schedulePersist() }
        catch { errorMessage = error.localizedDescription }
    }

    func lockNow() {
        guard store.appLock.enabled, !isLocked else { return }
        biometricFocusGeneration += 1
        attemptedBiometricGeneration = nil
        isLocked = true
        repositoryScanTask?.cancel()
        cancelImport()
        connectionTestResult = nil
        profileDeletionCandidate = nil
        assignmentConfirmation = nil
        premiumFeatureRequest = nil
        showingOnboarding = false
        successMessage = nil
        errorMessage = nil
        NotificationCenter.default.post(name: .switchSSHDidLock, object: nil)
    }

    func requestAutomaticTouchID() async {
        guard automaticServices, NSApplication.shared.isActive, isLocked, attemptedBiometricGeneration != biometricFocusGeneration else { return }
        attemptedBiometricGeneration = biometricFocusGeneration
        await unlockWithTouchID()
    }

    func unlockWithTouchID() async {
        guard canAttemptUnlock else { errorMessage = "Too many attempts. Wait 30 seconds and try again."; return }
        guard !isBiometricAuthenticating else { return }
        isBiometricAuthenticating = true
        defer { isBiometricAuthenticating = false }
        switch await SecurityService.authenticate(reason: "Unlock \(displayName) and access SSH accounts") {
        case .success: finishUnlock()
        case .cancelled, .unavailable: break
        case .failed(let message): errorMessage = message
        }
    }

    func unlock(passcode: String) {
        guard canAttemptUnlock else { errorMessage = "Too many attempts. Wait 30 seconds and try again."; return }
        if SecurityService.verifyPasscode(passcode) { finishUnlock() }
        else { failedUnlockAttempts += 1; if failedUnlockAttempts >= 5 { lockoutUntil = Date().addingTimeInterval(30) }; errorMessage = "Incorrect recovery passcode." }
    }

    func sceneBecameInactive() {
        // The LocalAuthentication sheet temporarily resigns app focus. It is
        // part of the current unlock attempt, not a new user focus-loss event.
        guard !isBiometricAuthenticating else { return }
        guard applicationIsActive else { return }
        applicationIsActive = false
        inactiveSince = Date()
        repositoryScanTask?.cancel()
        scheduleInactivityLock()
    }

    func sceneBecameActive() {
        applicationIsActive = true
        // Becoming active while the system Touch ID sheet is completing must
        // not start a second authentication request.
        if isBiometricAuthenticating { return }
        inactivityLockTask?.cancel()
        inactivityLockTask = nil
        guard store.appLock.enabled else { inactiveSince = nil; return }
        if let since = inactiveSince,
           AppLockPolicy.focusLossIntervalExpired(store.appLock, elapsed: Date().timeIntervalSince(since)) {
            lockNow()
        }
        inactiveSince = nil
        if isLocked { Task { await requestAutomaticTouchID() } }
    }

    func macSessionLocked() {
        guard store.appLock.enabled, store.appLock.lockOnMacLock else { return }
        lockNow()
    }

    private func scheduleInactivityLock() {
        inactivityLockTask?.cancel()
        inactivityLockTask = nil
        guard store.appLock.enabled else { return }

        if AppLockPolicy.locksImmediatelyOnFocusLoss(store.appLock) {
            lockNow()
            return
        }
        guard let seconds = AppLockPolicy.delayedFocusLossInterval(store.appLock) else { return }

        inactivityLockTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) }
            catch { return }
            guard !Task.isCancelled, let self, !self.applicationIsActive else { return }
            self.lockNow()
            self.inactivityLockTask = nil
        }
    }

    private func installAppLockLifecycleObservers() {
        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.sceneBecameInactive() }
            .store(in: &lifecycleCancellables)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.sceneBecameActive() }
            .store(in: &lifecycleCancellables)

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.willSleepNotification] {
            workspaceCenter.publisher(for: name)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.macSessionLocked() }
                .store(in: &lifecycleCancellables)
        }

        // macOS posts this distributed notification immediately when the login
        // session is locked, before displays necessarily sleep.
        screenLockObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.macSessionLocked() }
        }
    }

    func refreshICloudStatus() async { iCloudStatus = await ICloudSyncService.shared.status().accountDescription }
    func syncNow() async {
        guard canRevealData, store.sync.enabled, !syncing, requirePremium(.sync) else { return }
        syncing = true
        defer { syncing = false }
        do {
            let local = CloudPreferences(store)
            let result = try await ICloudSyncService.shared.sync(local, lastSync: store.sync.lastSyncAt)
            guard canRevealData, store.sync.enabled else { return }
            result.apply(to: &store, original: local)
            store.sync.lastSyncAt = Date()
            store.sync.lastError = nil
            await persist()
            showConfirmation("Appearance and account labels synced")
        } catch {
            store.sync.lastError = error.localizedDescription
            if canRevealData { errorMessage = error.localizedDescription }
        }
    }

    private var canAttemptUnlock: Bool { if let until = lockoutUntil, Date() < until { return false }; if lockoutUntil != nil { lockoutUntil = nil; failedUnlockAttempts = 0 }; return true }

    func restoreRecoveryCandidate() async {
        guard requirePremium(.recovery) else { return }
        guard let candidate = recoveryCandidate else { return }
        do { store = try await storage.restore(candidate); store.premiumUnlocked = true; recoveryCandidate = nil; await persist(); await refreshInventory(); showConfirmation("Previous \(displayName) setup restored") }
        catch { errorMessage = error.localizedDescription }
    }

    func startFresh() async {
        guard requirePremium(.recovery) else { return }
        do { store = try await storage.startFresh(retaining: recoveryCandidate); store.premiumUnlocked = true; recoveryCandidate = nil; await persist(); recoverySnapshots = (try? await storage.availableSnapshots()) ?? []; await refreshInventory() }
        catch { errorMessage = error.localizedDescription }
    }

    func permanentlyDeleteManagedData() async {
        guard requirePremium(.recovery) else { return }
        do { store = try await storage.permanentlyDeleteManagedData(); store.premiumUnlocked = true; recoveryCandidate = nil; recoverySnapshots = []; await persist(); await refreshInventory(); showConfirmation("\(displayName) app data and generated profiles deleted") }
        catch { errorMessage = error.localizedDescription }
    }

    func restoreSnapshot(_ snapshot: RecoveryCandidate) async {
        guard requirePremium(.recovery) else { return }
        do { store = try await storage.restore(snapshot); store.premiumUnlocked = true; await persist(); await refreshInventory(); showConfirmation("Recovery snapshot restored") }
        catch { errorMessage = error.localizedDescription }
    }

    func addProfile(name: String, host: SSHHostRecord, key: SSHKeyRecord, gitIdentity: GitIdentitySettings? = nil, useKeychain: Bool = false) async {
        guard canRevealData else { return }
        let resolved = host.hostname == nil ? try? await resolvedHostname(host.alias) : nil
        guard canRevealData, let hostname = host.hostname ?? resolved else {
            errorMessage = "\(displayName) could not resolve the host name for \(host.alias)."; return
        }
        var profile = SSHProfile(id: UUID(), name: name, hostAlias: host.alias, hostname: hostname, user: host.user,
                                 port: host.port, proxyJump: nil, privateKeyPath: key.privatePath,
                                 knownHostsPaths: host.knownHostsPaths, useKeychain: useKeychain, gitIdentity: gitIdentity, createdAt: Date(), updatedAt: Date())
        do {
            _ = try await profiles.write(profile)
            profile.updatedAt = Date()
            store.profiles.append(profile)
            await persist()
            statusMessage = "Created account \(profile.name)"
        } catch { errorMessage = error.localizedDescription }
    }

    func renameProfile(_ profile: SSHProfile, to proposedName: String) async -> Bool {
        let newName = proposedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty else { errorMessage = "Enter an account name."; return false }
        guard profile.name.caseInsensitiveCompare(newName) != .orderedSame else { return true }
        guard !store.profiles.contains(where: { $0.id != profile.id && $0.name.caseInsensitiveCompare(newName) == .orderedSame }) else {
            errorMessage = "An account with that name already exists."; return false
        }
        guard let index = store.profiles.firstIndex(where: { $0.id == profile.id }) else { errorMessage = "The account no longer exists."; return false }
        let original = store.profiles[index]
        store.profiles[index].name = newName
        store.profiles[index].updatedAt = Date()
        do {
            _ = try await profiles.write(store.profiles[index])
            await persist()
            if !repositoryRecords.isEmpty { await scanRepositories() }
            showConfirmation("Account renamed to \(newName)")
            return true
        } catch {
            store.profiles[index] = original
            errorMessage = error.localizedDescription
            return false
        }
    }

    private var changingRepository = false

    func reviewAssignment(profile: SSHProfile, to path: String) async throws -> AssignmentReview {
        guard canRevealData, store.profiles.contains(profile) else { throw RepositoryChangeError.stale }
        try await repositories.checkAccountKey(profile)
        return try await repositories.review(repositoryPath: path, profile: profile, profileService: profiles, assignments: store.assignments)
    }

    /// Consume the exact review presented by the window, menu, setup or batch sheet.
    @discardableResult
    func applyReview(_ review: AssignmentReview, suggestion: ProfileSuggestion? = nil,
                     rescan: Bool = true, cloned: Bool = false) async -> Bool {
        guard canRevealData, recoveryCandidate == nil, !changingRepository, store.profiles.contains(review.profile),
              store.assignments.first(where: { $0.repositoryPath == review.repositoryPath }) == review.previous else {
            errorMessage = RepositoryChangeError.stale.localizedDescription
            return false
        }
        if let suggestion {
            guard suggestion.repositoryPath == review.repositoryPath, suggestion.profileID == review.profile.id,
                  profileSuggestions.contains(suggestion) else {
                errorMessage = "This suggestion has changed. Refresh and review the rule again."
                return false
            }
        }
        changingRepository = true
        errorMessage = nil
        defer { changingRepository = false }
        do {
            try await repositories.checkAccountKey(review.profile)
            guard canRevealData, store.profiles.contains(review.profile) else { throw RepositoryChangeError.stale }
            let binding = try await repositories.apply(review, profileService: profiles)
            let change = RepositoryChange(before: review.before, after: review.after, previous: review.previous, applied: binding)
            let action: AuditAction = cloned ? .clone : suggestion != nil ? .ruleApplied : review.hasDrift ? .repair : .assignment
            let summary = cloned ? "Cloned and verified local settings" : review.hasDrift ? "Reviewed and repaired local settings" : "Assigned account and verified local settings"
            try await commitChange(change, action: action, summary: summary)
            statusMessage = "Verified local settings for \((binding.repositoryPath as NSString).lastPathComponent)"
            if rescan { await scanRepositories() }
            return true
        } catch {
            recentOperationFailures += 1
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Persist only verified transitions. If storage fails, compensate using the same
    /// compare-before-write checks as Undo, keeping any unrelated model edits.
    private func commitChange(_ change: RepositoryChange, action: AuditAction, summary: String, undoing: Bool = false) async throws {
        guard let binding = change.applied ?? change.previous else { throw RepositoryChangeError.stale }
        let path = binding.repositoryPath
        let name = store.profiles.first { $0.id == binding.profileID }?.name
        let event = AuditEvent(action: action, summary: summary, repositoryName: (path as NSString).lastPathComponent,
                               profileName: name, rollbackAssignment: undoing ? nil : binding, rollbackChange: undoing ? nil : change)
        // A superseded event must never undo a newer change, even after another undo.
        let priorEvents = store.auditEvents.enumerated().compactMap { index, event in
            event.rollbackAssignment?.repositoryPath == path ? (index, event) : nil
        }
        for (index, _) in priorEvents {
            store.auditEvents[index].rollbackAssignment = nil
            store.auditEvents[index].rollbackChange = nil
        }
        store.assignments.removeAll { $0.repositoryPath == path }
        if let applied = change.applied { store.assignments.append(applied) }
        recordAudit(event)
        do {
            try await storage.save(store)
        } catch {
            try await repositories.undo(change)
            store.assignments.removeAll { $0.repositoryPath == path }
            if let previous = change.previous { store.assignments.append(previous) }
            store.auditEvents.removeAll { $0.id == event.id }
            for (_, old) in priorEvents {
                if let index = store.auditEvents.firstIndex(where: { $0.id == old.id }) { store.auditEvents[index] = old }
            }
            schedulePersist()
            throw error
        }
    }

    func unassign(_ assignment: RepositoryAssignment) async {
        guard canRevealData, !changingRepository, store.assignments.contains(assignment) else { return }
        changingRepository = true
        defer { changingRepository = false }
        do {
            let change = try await repositories.remove(assignment)
            try await commitChange(change, action: .unassignment, summary: "Restored original repository settings")
            statusMessage = "Original local Git settings restored"
            await scanRepositories()
        } catch { errorMessage = error.localizedDescription }
    }

    func testConnection(_ profile: SSHProfile) async {
        guard canRevealData, !isTestingConnection else { return }
        isTestingConnection = true
        defer { isTestingConnection = false }
        do {
            let config = try await profiles.write(profile)
            let result = await connectionTester.test(profile: profile, profileConfig: config)
            if canRevealData { connectionTestResult = result }
        } catch { errorMessage = error.localizedDescription }
    }

    func testConnection(_ assignment: RepositoryAssignment) async {
        guard canRevealData, !isTestingConnection else { return }
        isTestingConnection = true
        defer { isTestingConnection = false }
        guard let result = await verifyConnection(assignment) else { return }
        if canRevealData { connectionTestResult = result }
    }

    private func verifyConnection(_ assignment: RepositoryAssignment) async -> ConnectionTestResult? {
        guard canRevealData, store.assignments.contains(assignment) else { return nil }
        let profile = store.profiles.first { $0.id == assignment.profileID }
        let result = await connectionTester.test(assignment: assignment, profile: profile, profiles: profiles)
        return canRevealData ? result : nil
    }

    func requestProfileDeletion(_ profile: SSHProfile) { profileDeletionCandidate = ProfileDeletionCandidate(profile: profile, assignments: store.assignments.filter { $0.profileID == profile.id }) }

    func confirmProfileDeletion() async {
        guard canRevealData, !changingRepository, let candidate = profileDeletionCandidate,
              store.profiles.contains(candidate.profile),
              store.assignments.filter({ $0.profileID == candidate.profile.id }) == candidate.assignments else {
            errorMessage = "Account usage changed. Review the account again."
            return
        }
        changingRepository = true
        defer { changingRepository = false }
        do {
            try await repositories.restoreForProfileDeletion(candidate.assignments)
            try await profiles.delete(candidate.profile)
            store.assignments.removeAll { $0.profileID == candidate.profile.id }; store.profiles.removeAll { $0.id == candidate.profile.id }; store.sync.deletedProfileIDs.insert(candidate.profile.id)
            profileDeletionCandidate = nil; await persist(); showConfirmation("Account removed and repository settings restored")
        } catch { errorMessage = error.localizedDescription }
    }

    func applyPendingImport() async {
        guard let plan = importPlan else { return }
        do {
            let result = try await importer.apply(plan, existingProfiles: store.profiles, existingKeys: keys, hostManager: hostManager)
            for profile in result.profiles { _ = try await profiles.write(profile) }
            store.profiles.append(contentsOf: result.profiles)
            store.pendingAssignments.append(contentsOf: result.pendingAssignments)
            pendingImport = nil; importPlan = nil
            recordAudit(.init(action: .importArchive, summary: "Imported \(result.profiles.count) accounts", repositoryName: nil, profileName: nil, rollbackAssignment: nil))
            await persist()
            await refreshInventory()
            statusMessage = "Imported \(result.profiles.count) accounts; \(result.pendingAssignments.count) repository mappings await review"
        } catch { errorMessage = error.localizedDescription }
    }

    func prepareImport(_ manifest: ArchiveManifest) async { pendingImport = manifest; importPlan = await importer.plan(manifest, existingKeys: keys, existingHosts: hosts) }
    func setAllImportDecisions(_ decision: ImportConflictDecision) { guard var plan = importPlan else { return }; for conflict in plan.conflicts where decision == .skip || conflict.canReplace { plan.decisions[conflict.id] = decision }; importPlan = plan }
    func setImportDecision(_ conflict: ImportConflict, _ decision: ImportConflictDecision) { guard var plan = importPlan, decision == .skip || conflict.canReplace else { return }; plan.decisions[conflict.id] = decision; importPlan = plan }
    func cancelImport() { pendingImport = nil; importPlan = nil }

    func createKey(type: SSHKeyType, name: String, comment: String, passphrase: String) async {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedName.contains("/") else { errorMessage = "Choose a key name without a slash."; return }
        do {
            let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh", isDirectory: true)
            let fingerprints = Set(keys.compactMap(\.fingerprint))
            let url = try await keyGenerator.generate(type: type, name: trimmedName, directory: directory, comment: comment, passphrase: passphrase, existingFingerprints: fingerprints)
            statusMessage = "Created \(url.lastPathComponent)"
            await refreshInventory()
            if let generated = keys.first(where: { $0.privatePath == url.path }), let fingerprint = generated.fingerprint {
                store.keyOwnership[fingerprint] = .appManaged
                if let index = keys.firstIndex(where: { $0.id == generated.id }) { keys[index].ownership = .appManaged }
                await persist()
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func createHost(alias: String, hostname: String, user: String, port: Int?, key: SSHKeyRecord?) async {
        do {
            try await hostManager.add(alias: alias, hostname: hostname, user: user, port: port, identityFile: key?.privatePath)
            await refreshInventory()
            statusMessage = "Added SSH host \(alias)"
        } catch { errorMessage = error.localizedDescription }
    }

    func deleteKey(_ key: SSHKeyRecord) async {
        do {
            try await keyManagement.delete(key)
            if let fingerprint = key.fingerprint { store.keyOwnership.removeValue(forKey: fingerprint) }
            store.keyRotationDates.removeValue(forKey: key.privatePath)
            keyDeletionCandidate = nil
            await refreshInventory()
            await persist()
            showConfirmation("App Managed SSH key deleted")
        } catch { errorMessage = error.localizedDescription }
    }

    func rotateKey(_ key: SSHKeyRecord, type: SSHKeyType, comment: String, passphrase: String) async -> Bool {
        do {
            let oldFingerprint = key.fingerprint
            let url = try await keyManagement.rotate(key, type: type, comment: comment, passphrase: passphrase, existingFingerprints: Set(keys.compactMap(\.fingerprint)))
            if let oldFingerprint { store.keyOwnership.removeValue(forKey: oldFingerprint) }
            await refreshInventory()
            guard let rotated = keys.first(where: { $0.privatePath == url.path }), let fingerprint = rotated.fingerprint else {
                throw SSHKeyManagementError.missingFingerprint
            }
            store.keyOwnership[fingerprint] = .appManaged
            if let index = keys.firstIndex(where: { $0.id == rotated.id }) { keys[index].ownership = .appManaged }
            keyRotationCandidate = nil
            await persist()
            showConfirmation("SSH key rotated; update its public key on every remote service")
            return true
        } catch { errorMessage = error.localizedDescription; return false }
    }

    func renameHost(_ host: SSHHostRecord, to proposedAlias: String) async -> Bool {
        let newAlias = proposedAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newAlias.isEmpty else { errorMessage = "Enter an SSH Host alias."; return false }
        guard host.alias.caseInsensitiveCompare(newAlias) != .orderedSame else { return true }
        guard !hosts.contains(where: { $0.id != host.id && $0.alias.caseInsensitiveCompare(newAlias) == .orderedSame }) else {
            errorMessage = "That SSH Host alias already exists."; return false
        }

        let originalProfiles = store.profiles.filter { $0.hostAlias.caseInsensitiveCompare(host.alias) == .orderedSame }
        var renamedProfiles = originalProfiles
        for index in renamedProfiles.indices {
            if !renamedProfiles[index].legacyHostAliases.contains(where: { $0.caseInsensitiveCompare(host.alias) == .orderedSame }) {
                renamedProfiles[index].legacyHostAliases.append(host.alias)
            }
            renamedProfiles[index].hostAlias = newAlias
            renamedProfiles[index].updatedAt = Date()
        }

        do {
            try await hostManager.rename(host, to: newAlias)
            do {
                for profile in renamedProfiles { _ = try await profiles.write(profile) }
            } catch {
                var renamedHost = host; renamedHost.alias = newAlias
                try? await hostManager.rename(renamedHost, to: host.alias)
                for profile in originalProfiles { _ = try? await profiles.write(profile) }
                throw error
            }
            for profile in renamedProfiles {
                if let index = store.profiles.firstIndex(where: { $0.id == profile.id }) { store.profiles[index] = profile }
            }
            for index in store.profileRules.indices where store.profileRules[index].remoteHostname?.caseInsensitiveCompare(host.alias) == .orderedSame {
                store.profileRules[index].remoteHostname = newAlias
            }
            await persist()
            await refreshInventory()
            if !store.repositoryRoots.isEmpty { await scanRepositories() }
            showConfirmation("SSH Host renamed to \(newAlias)")
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func addRepositoryRoot(_ path: String) async {
        let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        guard !store.repositoryRoots.contains(where: { URL(fileURLWithPath: $0.path).standardizedFileURL.path == normalized }) else { errorMessage = "This repository root is already registered."; return }
        if let parent = store.repositoryRoots.first(where: { normalized.hasPrefix(URL(fileURLWithPath: $0.path).standardizedFileURL.path + "/") }) {
            errorMessage = "This folder is already covered by the registered root \(parent.path)."; return
        }
        store.repositoryRoots.append(RepositoryRoot(path: normalized)); schedulePersist(); await scanRepositories()
    }

    func removeRepositoryRoot(_ root: RepositoryRoot) async {
        store.repositoryRoots.removeAll { $0.id == root.id }; schedulePersist(); await scanRepositories()
    }

    func scanRepositories() async {
        repositoryScanTask?.cancel()
        let roots = store.repositoryRoots
        guard canRevealData else { return }
        let generation = UUID()
        scanGeneration = generation
        guard !roots.isEmpty || !store.assignments.isEmpty else {
            repositoryRecords = []; profileSuggestions = []; isScanningRepositories = false; return
        }
        isScanningRepositories = true; activeOperationCount += 1
        let started = Date()
        let task = Task { [weak self] in
            guard let self else { return }
            let records = await intelligence.scan(roots: roots, assignments: store.assignments, profiles: store.profiles)
            guard !Task.isCancelled else { return }
            let suggestions = await intelligence.suggestions(records: records, rules: store.profileRules)
            guard !Task.isCancelled, canRevealData, generation == scanGeneration else { return }
            repositoryRecords = records
            profileSuggestions = suggestions
        }
        repositoryScanTask = task
        await task.value
        activeOperationCount = max(0, activeOperationCount - 1)
        guard generation == scanGeneration else { return }
        repositoryScanTask = nil
        lastRepositoryScanDuration = Date().timeIntervalSince(started)
        isScanningRepositories = false
    }

    func ensureRepositoriesLoaded() async {
        guard canRevealData, !store.repositoryRoots.isEmpty || !store.assignments.isEmpty else { return }
        if let repositoryScanTask { await repositoryScanTask.value; return }
        if repositoryRecords.isEmpty { await scanRepositories() }
    }

    func saveRule(_ rule: ProfileRule) async {
        store.profileRules.removeAll { $0.id == rule.id }; store.profileRules.append(rule); schedulePersist()
        profileSuggestions = await intelligence.suggestions(records: repositoryRecords, rules: store.profileRules)
    }

    func deleteRule(_ rule: ProfileRule) async {
        store.profileRules.removeAll { $0.id == rule.id }; schedulePersist()
        profileSuggestions = await intelligence.suggestions(records: repositoryRecords, rules: store.profileRules)
    }

    func testAllAssignments() async {
        guard canRevealData, !isTestingConnection else { return }
        isTestingConnection = true; activeOperationCount += 1
        defer { isTestingConnection = false; activeOperationCount = max(0, activeOperationCount - 1) }
        var succeeded = 0
        var lastFailure: ConnectionTestResult?
        for assignment in store.assignments {
            guard let result = await verifyConnection(assignment) else { return }
            if result.status == .success { succeeded += 1 } else { lastFailure = result }
        }
        if let lastFailure { connectionTestResult = lastFailure; recentOperationFailures += 1 }
        else { showConfirmation("Verified access for \(succeeded) repositor\(succeeded == 1 ? "y" : "ies")") }
    }

    func removeStaleMappings(reviewedIDs: Set<UUID>? = nil) async {
        guard canRevealData else { return }
        let stale = store.assignments.filter { (reviewedIDs?.contains($0.id) ?? true) && !FileManager.default.fileExists(atPath: $0.repositoryPath) }
        for assignment in stale {
            let profileName = store.profiles.first { $0.id == assignment.profileID }?.name
            recordAudit(.init(action: .unassignment, summary: "Removed stale mapping for a missing repository", repositoryName: URL(fileURLWithPath: assignment.repositoryPath).lastPathComponent, profileName: profileName, rollbackAssignment: nil))
        }
        store.assignments.removeAll { assignment in stale.contains { $0.id == assignment.id } }
        await persist(); await scanRepositories()
        showConfirmation("Removed \(stale.count) stale mapping\(stale.count == 1 ? "" : "s")")
    }

    func cloneRepository(remote: String, destination: String, profileID: UUID, convertHTTPS: Bool) async {
        guard canRevealData, let profile = store.profiles.first(where: { $0.id == profileID }) else {
            errorMessage = "Choose a valid account."
            return
        }
        let effectiveRemote = convertHTTPS ? (await cloner.normalizedSSHURL(remote) ?? remote) : remote
        guard canRevealData, !store.assignments.contains(where: { $0.repositoryPath == destination }) else {
            errorMessage = "Choose an unused destination."
            return
        }
        activeOperationCount += 1
        errorMessage = nil
        defer { activeOperationCount = max(0, activeOperationCount - 1) }
        var cloned = false
        do {
            try await repositories.checkAccountKey(profile)
            guard canRevealData, store.profiles.contains(profile) else { throw RepositoryChangeError.stale }
            let path = try await cloner.clone(remote: effectiveRemote, destination: destination, profile: profile, profileService: profiles)
            cloned = true
            let review = try await reviewAssignment(profile: profile, to: path)
            guard review.previous == nil, review.before.isEmpty else { throw RepositoryChangeError.stale }
            if await applyReview(review, cloned: true) {
                showConfirmation("Cloned and verified local settings")
            } else {
                errorMessage = "The clone remains on disk. Review its local settings before using it."
            }
        } catch {
            recentOperationFailures += 1
            errorMessage = cloned ? "The clone remains on disk. Review the account in Repositories." : error.localizedDescription
        }
    }

    func updateProfileIdentity(profileID: UUID, identity: GitIdentitySettings?, useKeychain: Bool) async {
        guard let index = store.profiles.firstIndex(where: { $0.id == profileID }) else { return }
        store.profiles[index].gitIdentity = identity; store.profiles[index].useKeychain = useKeychain; store.profiles[index].updatedAt = Date()
        do { _ = try await profiles.write(store.profiles[index]); await persist(); showConfirmation("Account identity settings saved") }
        catch { errorMessage = error.localizedDescription }
    }

    func refreshAgent() async {
        guard automaticServices, canRevealData else { return }
        let snapshot = await agent.snapshot()
        guard canRevealData else { return }
        agentStatus = snapshot.status
        agentIdentities = snapshot.identities
        // Keep known expiry times through an outage; the keys may still be loaded.
        guard snapshot.status == .available else { return }
        let loaded = Set(snapshot.identities.map(\.fingerprint))
        agentKeyExpirations = agentKeyExpirations.filter { loaded.contains($0.key) && $0.value > Date() }
    }

    /// Loads one key into the system agent. Throws so a sheet can show the error in place.
    func loadKey(_ key: SSHKeyRecord, lifetime: AgentKeyLifetime, useKeychain: Bool, passphrase: String = "") async throws {
        let isProtected = await keyManagement.isPassphraseProtected(key)
        do { try await agent.load(keyPath: key.privatePath, lifetime: lifetime, useKeychain: useKeychain, passphrase: passphrase, isPassphraseProtected: isProtected) }
        catch { await refreshAgent(); throw error }
        if let fingerprint = key.fingerprint { agentKeyExpirations[fingerprint] = lifetime.seconds.map { Date().addingTimeInterval(TimeInterval($0)) } }
        let name = URL(fileURLWithPath: key.privatePath).lastPathComponent
        recordAudit(.init(action: .agentAdd, summary: "Loaded \(name) into SSH agent (\(lifetime.title.lowercased()))", repositoryName: nil, profileName: agentProfileNames(for: key), rollbackAssignment: nil))
        await refreshAgent(); await persist()
        showConfirmation("\(name) loaded")
    }

    /// Removes one key from the agent. The key file and account assignments are unchanged.
    func unloadKey(_ key: SSHKeyRecord) async throws {
        guard let fingerprint = key.fingerprint else { throw SSHKeyManagementError.missingFingerprint }
        do { try await agent.unload(keyPath: key.privatePath, fingerprint: fingerprint) }
        catch { await refreshAgent(); throw error }
        let name = URL(fileURLWithPath: key.privatePath).lastPathComponent
        recordAudit(.init(action: .agentRemove, summary: "Unloaded \(name) from SSH agent", repositoryName: nil, profileName: agentProfileNames(for: key), rollbackAssignment: nil))
        await refreshAgent(); await persist()
        showConfirmation("\(name) unloaded")
    }

    /// Saves how SSH treats this profile's key. The generated configuration is written first,
    /// so a failed write leaves the stored preference unchanged.
    func updateKeyPreferences(profileID: UUID, autoLoad: Bool, useKeychain: Bool) async throws {
        guard var profile = store.profiles.first(where: { $0.id == profileID }) else { return }
        profile.autoLoad = autoLoad; profile.useKeychain = useKeychain; profile.updatedAt = Date()
        _ = try await profiles.write(profile)
        guard let index = store.profiles.firstIndex(where: { $0.id == profileID }) else { return }
        store.profiles[index].autoLoad = autoLoad; store.profiles[index].useKeychain = useKeychain; store.profiles[index].updatedAt = profile.updatedAt
        await persist()
    }

    func addProfileToAgent(_ profile: SSHProfile) async {
        guard let key = agentKey(for: profile) else { errorMessage = SSHKeyManagementError.missingKey.localizedDescription; return }
        do { try await loadKey(key, lifetime: .session, useKeychain: profile.useKeychain) }
        catch { recentOperationFailures += 1; errorMessage = error.localizedDescription }
    }

    func removeProfileFromAgent(_ profile: SSHProfile) async {
        guard let key = agentKey(for: profile) else { errorMessage = SSHKeyManagementError.missingKey.localizedDescription; return }
        do { try await unloadKey(key) }
        catch { recentOperationFailures += 1; errorMessage = error.localizedDescription }
    }

    private func agentKey(for profile: SSHProfile) -> SSHKeyRecord? { keys.first { KeyInventory.isLinked(profile, to: $0) } }

    private func agentProfileNames(for key: SSHKeyRecord) -> String? {
        let names = store.profiles.filter { KeyInventory.isLinked($0, to: key) }.map(\.name)
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    func setRotationDate(_ date: Date?, for key: SSHKeyRecord) async {
        store.keyRotationDates[key.privatePath] = date; if date == nil { store.keyRotationDates.removeValue(forKey: key.privatePath) }
        keyHealth = await KeyHealthService.inspect(keys: keys, rotationDates: store.keyRotationDates); schedulePersist()
    }

    func removeTrustRecord(_ record: HostTrustRecord) async {
        do { try await trust.remove(record); recordAudit(.init(action: .trustRemoval, summary: "Removed obsolete known-host entry after creating a backup", repositoryName: nil, profileName: record.host, rollbackAssignment: nil)); hostTrust = await trust.inspect(hosts: hosts); await persist() }
        catch { recentOperationFailures += 1; errorMessage = error.localizedDescription }
    }

    func canUndo(_ event: AuditEvent) -> Bool {
        guard canRevealData, let change = event.rollbackChange,
              let path = (change.applied ?? change.previous)?.repositoryPath,
              store.assignments.first(where: { $0.repositoryPath == path }) == change.applied else { return false }
        if let previous = change.previous, !store.profiles.contains(where: { $0.id == previous.profileID }) { return false }
        return store.auditEvents.contains { $0.id == event.id && $0.rollbackChange == change }
    }

    func rollbackAuditEvent(_ event: AuditEvent) async {
        guard !changingRepository, canUndo(event), let change = event.rollbackChange else {
            errorMessage = "This change is no longer current. Refresh the repository first."
            return
        }
        changingRepository = true
        defer { changingRepository = false }
        do {
            try await repositories.undo(change)
            let reverse = RepositoryChange(before: change.after, after: change.before,
                                           previous: change.applied, applied: change.previous)
            try await commitChange(reverse, action: change.previous == nil ? .unassignment : .assignment,
                                   summary: "Undid the latest repository change", undoing: true)
            await scanRepositories()
            showConfirmation("Previous local settings restored")
        } catch { errorMessage = error.localizedDescription }
    }

    private func recordAudit(_ event: AuditEvent) {
        store.auditEvents.insert(event, at: 0)
        if store.auditEvents.count > 250 { store.auditEvents.removeLast(store.auditEvents.count - 250) }
    }

    func applySelectedIcon() {
        guard appliedIconChoice != store.appIcon || menuBarIconImage == nil else { return }
        guard let image = selectedIconImage else {
            // A missing optional icon must not block launch. Retain the bundle
            // icon and let the user choose another icon from Appearance.
            appliedIconChoice = store.appIcon
            menuBarIconImage = NSApplication.shared.applicationIconImage
            return
        }
        NSApplication.shared.applicationIconImage = image
        let menuImage = (image.copy() as? NSImage) ?? image
        menuImage.size = NSSize(width: 18, height: 18)
        menuImage.isTemplate = false
        appliedIconChoice = store.appIcon
        menuBarIconImage = menuImage
    }

    func applyAppIconPlacement() {
        isMenuBarInserted = store.appIconPlacement.showsMenuBar
        let policy: NSApplication.ActivationPolicy = store.appIconPlacement.showsDock ? .regular : .accessory
        NSApplication.shared.setActivationPolicy(policy)
    }

    func applyRuntimeBranding() {
        let name = displayName
        NSApplication.shared.mainMenu?.items.first?.title = name
        for window in NSApplication.shared.windows {
            window.title = window.title.localizedCaseInsensitiveContains("settings") ? "\(name) Settings" : name
        }
    }

    var selectedIconImage: NSImage? {
        if let cached = iconImageCache[store.appIcon] { return cached }
        guard let url = AppResourceLocator.url(forResource: store.appIcon.resourceName, withExtension: "png") else { return nil }
        guard let image = NSImage(contentsOf: url) else { return nil }
        iconImageCache[store.appIcon] = image
        return image
    }

    func showConfirmation(_ message: String) {
        successMessage = message
        Task {
            try? await Task.sleep(for: .seconds(3))
            if self.successMessage == message { self.successMessage = nil }
        }
    }

    private func resolvedHostname(_ alias: String) async throws -> String {
        let result = try await ProcessRunner.runAsync("/usr/bin/ssh", arguments: ["-G", "--", alias], timeout: 6)
        guard result.status == 0,
              let line = result.stdout.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("hostname ") }) else { throw ArchiveError.malformed }
        return line.dropFirst("hostname ".count).trimmingCharacters(in: .whitespaces)
    }
}

struct AssignmentConfirmation: Identifiable {
    let id = UUID()
    let profileName: String
    let repositoryPath: String
    let verifiedCommand: String
    let appliedGitConfiguration: [String: String]
    let previousGitConfiguration: [String: String]

    var verificationPrompt: String {
        "cd \(shellQuoted(repositoryPath)) && printf 'PWD: '; pwd; git config --local --show-origin --get core.sshCommand"
    }

    private func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

struct ProfileDeletionCandidate: Identifiable { let id = UUID(); let profile: SSHProfile; let assignments: [RepositoryAssignment] }

extension Notification.Name { static let switchSSHDidLock = Notification.Name("SwitchSSHDidLock") }
