import Foundation

enum AppearancePreference: String, CaseIterable, Codable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
}

enum AppIconChoice: String, CaseIterable, Codable, Identifiable {
    case terminalKey, sshTunnel, agentOrbit, repositoryBridge, coffeeTerminal
    case phpTerminal, nodeTerminal, reactTerminal, pythonTerminal, goTerminal
    var id: String { rawValue }
    var title: String { switch self {
        case .terminalKey: "Terminal Key"; case .sshTunnel: "SSH Tunnel"; case .coffeeTerminal: "Coffee Terminal"
        case .agentOrbit: "Agent Orbit"; case .repositoryBridge: "Repository Bridge"; case .phpTerminal: "PHP Terminal"
        case .nodeTerminal: "Node Terminal"; case .reactTerminal: "React Terminal"; case .pythonTerminal: "Python Terminal"; case .goTerminal: "Go Terminal"
    } }
    var detail: String { switch self {
        case .terminalKey: "Prompt and key"; case .sshTunnel: "Secure endpoints"; case .coffeeTerminal: "Coffee-fueled shell"
        case .agentOrbit: "Agent socket"; case .repositoryBridge: "Git to terminal"; case .phpTerminal: "Violet brackets"
        case .nodeTerminal: "Node hexagon"; case .reactTerminal: "Cyan orbit"; case .pythonTerminal: "Blue and gold"; case .goTerminal: "Fast secure shell"
    } }
    var resourceName: String { "Icon" + rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        if let choice = Self(rawValue: value) { self = choice }
        else { self = .terminalKey }
    }

    func encode(to encoder: Encoder) throws { var container = encoder.singleValueContainer(); try container.encode(rawValue) }
}

enum AppIconPlacement: String, CaseIterable, Codable, Identifiable {
    case dock, menuBar, both

    var id: String { rawValue }
    var title: String {
        switch self {
        case .dock: "Dock"
        case .menuBar: "Menu Bar"
        case .both: "Dock & Menu Bar"
        }
    }
    var symbol: String {
        switch self {
        case .dock: "dock.rectangle"
        case .menuBar: "menubar.rectangle"
        case .both: "macwindow.on.rectangle"
        }
    }
    var showsDock: Bool { self != .menuBar }
    var showsMenuBar: Bool { self != .dock }
}

enum AccentProfile: String, CaseIterable, Codable, Identifiable {
    case teal, glass, forest, ocean, violet, rose, amber
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String { switch self { case .teal: "drop.fill"; case .glass: "sparkles"; case .forest: "leaf.fill"; case .ocean: "water.waves"; case .violet: "circle.fill"; case .rose: "heart.fill"; case .amber: "sun.max.fill" } }
}

enum AppTheme: String, CaseIterable, Codable, Identifiable {
    case native, graphite, midnight, forest, ocean, amethyst, sand
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum WindowMaterialStyle: String, CaseIterable, Codable, Identifiable {
    case native, tintedGlass, clearGlass, solid
    var id: String { rawValue }
    var title: String { switch self { case .native: "Native"; case .tintedGlass: "Tinted Glass"; case .clearGlass: "Clear Glass"; case .solid: "Solid" } }
}

enum AmbientAnimationStyle: String, CaseIterable, Codable, Identifiable {
    case orbitRings, auroraWave, matrixDrift
    var id: String { rawValue }
    var title: String { switch self { case .orbitRings: "Orbit Rings"; case .auroraWave: "Aurora Wave"; case .matrixDrift: "Matrix Drift" } }
    var symbol: String { switch self { case .orbitRings: "circle.dotted.circle"; case .auroraWave: "water.waves"; case .matrixDrift: "textformat.123" } }
}

enum SSHKeyType: String, CaseIterable, Codable, Identifiable {
    case ed25519, rsa4096, ecdsa256, ecdsa384, ecdsa521
    var id: String { rawValue }
    var title: String { switch self { case .ed25519: "Ed25519"; case .rsa4096: "RSA 4096"; case .ecdsa256: "ECDSA P-256"; case .ecdsa384: "ECDSA P-384"; case .ecdsa521: "ECDSA P-521" } }
    var detail: String { switch self { case .ed25519: "Recommended: compact, modern, and broadly supported."; case .rsa4096: "Compatibility choice for older services and policies."; case .ecdsa256: "Compact NIST P-256 key."; case .ecdsa384: "Stronger NIST P-384 key."; case .ecdsa521: "Largest supported NIST curve." } }
    var suggestedFilename: String { switch self { case .ed25519: "id_ed25519_switchssh"; case .rsa4096: "id_rsa_switchssh"; case .ecdsa256: "id_ecdsa256_switchssh"; case .ecdsa384: "id_ecdsa384_switchssh"; case .ecdsa521: "id_ecdsa521_switchssh" } }
    var arguments: [String] { switch self { case .ed25519: ["-t", "ed25519", "-a", "100"]; case .rsa4096: ["-t", "rsa", "-b", "4096", "-o", "-a", "100"]; case .ecdsa256: ["-t", "ecdsa", "-b", "256"]; case .ecdsa384: ["-t", "ecdsa", "-b", "384"]; case .ecdsa521: ["-t", "ecdsa", "-b", "521"] } }
}

enum OnboardingStep: String, CaseIterable, Codable, Identifiable {
    case welcome, discover, key, host, profile, repository
    var id: String { rawValue }
}

struct OnboardingState: Codable, Hashable {
    var completedSteps: Set<OnboardingStep> = []
    var dismissed = false
    var lastActiveStep: OnboardingStep = .welcome
    var projectPath: String?
    var accountID: UUID?
}

enum LockInterval: Int, CaseIterable, Codable, Identifiable {
    case focusLost = 0, oneMinute = 60, fiveMinutes = 300, fifteenMinutes = 900, thirtyMinutes = 1800, never = -1
    var id: Int { rawValue }
    var title: String { switch self { case .focusLost: "Focus Lost"; case .oneMinute: "1 minute"; case .fiveMinutes: "5 minutes"; case .fifteenMinutes: "15 minutes"; case .thirtyMinutes: "30 minutes"; case .never: "Never" } }
    var seconds: TimeInterval? { rawValue < 0 ? nil : TimeInterval(rawValue) }
}

struct AppLockSettings: Codable, Hashable {
    var enabled = false
    var requireOnLaunch = true
    // Retained only for decoding stores created before the focus-loss trigger
    // became part of LockInterval. New settings encode this as false.
    var lockOnForeground = false
    var lockOnMacLock = true
    var inactivity: LockInterval = .fiveMinutes

    enum CodingKeys: String, CodingKey { case enabled, requireOnLaunch, lockOnForeground, lockOnMacLock, inactivity }
    init() {}
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        requireOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .requireOnLaunch) ?? true
        lockOnMacLock = try container.decodeIfPresent(Bool.self, forKey: .lockOnMacLock) ?? true
        let legacyFocusLoss = try container.decodeIfPresent(Bool.self, forKey: .lockOnForeground) ?? false
        inactivity = try container.decodeIfPresent(LockInterval.self, forKey: .inactivity) ?? .fiveMinutes
        if legacyFocusLoss { inactivity = .focusLost }
        lockOnForeground = false
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(requireOnLaunch, forKey: .requireOnLaunch)
        try container.encode(false, forKey: .lockOnForeground)
        try container.encode(lockOnMacLock, forKey: .lockOnMacLock)
        try container.encode(inactivity, forKey: .inactivity)
    }
}

enum AppLockPolicy {
    static func locksImmediatelyOnFocusLoss(_ settings: AppLockSettings) -> Bool {
        settings.enabled && settings.inactivity == .focusLost
    }

    static func delayedFocusLossInterval(_ settings: AppLockSettings) -> TimeInterval? {
        guard settings.enabled, settings.inactivity != .focusLost else { return nil }
        return settings.inactivity.seconds
    }

    static func focusLossIntervalExpired(_ settings: AppLockSettings, elapsed: TimeInterval) -> Bool {
        guard settings.enabled else { return false }
        if locksImmediatelyOnFocusLoss(settings) { return true }
        guard let seconds = delayedFocusLossInterval(settings) else { return false }
        return elapsed >= seconds
    }
}

struct SyncSettings: Codable, Hashable {
    var enabled = false
    var lastSyncAt: Date?
    var lastError: String?
    var deletedProfileIDs: Set<UUID> = []
    var publicFingerprints: [String] = []
    enum CodingKeys: String, CodingKey { case enabled, lastSyncAt, lastError, deletedProfileIDs, publicFingerprints }
    init() {}
    init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: CodingKeys.self); enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false; lastSyncAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncAt); lastError = try c.decodeIfPresent(String.self, forKey: .lastError); deletedProfileIDs = try c.decodeIfPresent(Set<UUID>.self, forKey: .deletedProfileIDs) ?? []; publicFingerprints = try c.decodeIfPresent([String].self, forKey: .publicFingerprints) ?? [] }
}

struct CodableRGBAColor: Codable, Hashable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double = 1
}

enum AccentSelection: Codable, Hashable {
    case theme
    case preset(AccentProfile)
    case custom(CodableRGBAColor)

    private enum CodingKeys: String, CodingKey { case kind, preset, custom }
    private enum Kind: String, Codable { case theme, preset, custom }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decodeIfPresent(Kind.self, forKey: .kind) ?? .theme {
        case .theme: self = .theme
        case .preset: self = .preset(try container.decodeIfPresent(AccentProfile.self, forKey: .preset) ?? .teal)
        case .custom: self = .custom(try container.decode(CodableRGBAColor.self, forKey: .custom))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .theme: try container.encode(Kind.theme, forKey: .kind)
        case .preset(let preset): try container.encode(Kind.preset, forKey: .kind); try container.encode(preset, forKey: .preset)
        case .custom(let color): try container.encode(Kind.custom, forKey: .kind); try container.encode(color, forKey: .custom)
        }
    }
}

enum HostPreset: String, CaseIterable, Identifiable {
    case github = "GitHub", gitlab = "GitLab.com", bitbucket = "Bitbucket", azure = "Azure DevOps", sourcehut = "SourceHut", codeberg = "Codeberg", custom = "Custom"
    var id: String { rawValue }
    var hostname: String { switch self { case .github: "github.com"; case .gitlab: "gitlab.com"; case .bitbucket: "bitbucket.org"; case .azure: "ssh.dev.azure.com"; case .sourcehut: "git.sr.ht"; case .codeberg: "codeberg.org"; case .custom: "" } }
    var user: String { self == .custom ? "" : "git" }
    var port: String { self == .custom ? "" : "22" }
    var suggestedAlias: String { switch self { case .github: "github"; case .gitlab: "gitlab"; case .bitbucket: "bitbucket"; case .azure: "azure-devops"; case .sourcehut: "sourcehut"; case .codeberg: "codeberg"; case .custom: "" } }
}

struct SSHKeyRecord: Identifiable, Codable, Hashable {
    let id: UUID
    var privatePath: String
    var publicPath: String?
    var fingerprint: String?
    var algorithm: String?
    var comment: String?
    var isEncrypted: Bool
    var isUsable: Bool
    var ownership: SSHKeyOwnership = .systemManaged

    enum CodingKeys: String, CodingKey { case id, privatePath, publicPath, fingerprint, algorithm, comment, isEncrypted, isUsable, ownership }
    init(id: UUID, privatePath: String, publicPath: String?, fingerprint: String?, algorithm: String?, comment: String?, isEncrypted: Bool, isUsable: Bool, ownership: SSHKeyOwnership = .systemManaged) {
        self.id = id; self.privatePath = privatePath; self.publicPath = publicPath; self.fingerprint = fingerprint; self.algorithm = algorithm; self.comment = comment; self.isEncrypted = isEncrypted; self.isUsable = isUsable; self.ownership = ownership
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        privatePath = try container.decode(String.self, forKey: .privatePath)
        publicPath = try container.decodeIfPresent(String.self, forKey: .publicPath)
        fingerprint = try container.decodeIfPresent(String.self, forKey: .fingerprint)
        algorithm = try container.decodeIfPresent(String.self, forKey: .algorithm)
        comment = try container.decodeIfPresent(String.self, forKey: .comment)
        isEncrypted = try container.decodeIfPresent(Bool.self, forKey: .isEncrypted) ?? false
        isUsable = try container.decodeIfPresent(Bool.self, forKey: .isUsable) ?? true
        ownership = try container.decodeIfPresent(SSHKeyOwnership.self, forKey: .ownership) ?? .systemManaged
    }
}

struct SSHHostRecord: Identifiable, Codable, Hashable {
    let id: UUID
    var alias: String
    var sourcePath: String
    var hostname: String?
    var user: String?
    var port: Int?
    var identityPaths: [String]
    var knownHostsPaths: [String]
}

struct SSHProfile: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var hostAlias: String
    var legacyHostAliases: [String]
    var hostname: String
    var user: String?
    var port: Int?
    var proxyJump: String?
    var privateKeyPath: String
    var knownHostsPaths: [String]
    var useKeychain: Bool
    /// Adds the key to the agent when SSH first uses it. `nil` marks a profile saved
    /// before this setting existed, which keeps following `useKeychain`.
    var autoLoad: Bool?
    var gitIdentity: GitIdentitySettings?
    var createdAt: Date
    var updatedAt: Date

    var loadsOnFirstUse: Bool { autoLoad ?? useKeychain }

    enum CodingKeys: String, CodingKey { case id, name, hostAlias, legacyHostAliases, hostname, user, port, proxyJump, privateKeyPath, knownHostsPaths, useKeychain, autoLoad, gitIdentity, createdAt, updatedAt }
    init(id: UUID, name: String, hostAlias: String, legacyHostAliases: [String] = [], hostname: String, user: String? = nil, port: Int? = nil, proxyJump: String? = nil, privateKeyPath: String, knownHostsPaths: [String], useKeychain: Bool, autoLoad: Bool? = nil, gitIdentity: GitIdentitySettings? = nil, createdAt: Date, updatedAt: Date) {
        self.id = id; self.name = name; self.hostAlias = hostAlias; self.legacyHostAliases = legacyHostAliases; self.hostname = hostname; self.user = user; self.port = port; self.proxyJump = proxyJump; self.privateKeyPath = privateKeyPath; self.knownHostsPaths = knownHostsPaths; self.useKeychain = useKeychain; self.autoLoad = autoLoad; self.gitIdentity = gitIdentity; self.createdAt = createdAt; self.updatedAt = updatedAt
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); name = try c.decode(String.self, forKey: .name); hostAlias = try c.decode(String.self, forKey: .hostAlias); legacyHostAliases = try c.decodeIfPresent([String].self, forKey: .legacyHostAliases) ?? []; hostname = try c.decode(String.self, forKey: .hostname)
        user = try c.decodeIfPresent(String.self, forKey: .user); port = try c.decodeIfPresent(Int.self, forKey: .port); proxyJump = try c.decodeIfPresent(String.self, forKey: .proxyJump); privateKeyPath = try c.decode(String.self, forKey: .privateKeyPath)
        knownHostsPaths = try c.decodeIfPresent([String].self, forKey: .knownHostsPaths) ?? []; useKeychain = try c.decodeIfPresent(Bool.self, forKey: .useKeychain) ?? false; autoLoad = try c.decodeIfPresent(Bool.self, forKey: .autoLoad); gitIdentity = try c.decodeIfPresent(GitIdentitySettings.self, forKey: .gitIdentity)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(); updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }
}

struct RepositoryAssignment: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var repositoryPath: String
    var normalizedRemotes: [String]
    var profileID: UUID
    var previousSSHCommand: String?
    var assignedCommand: String
    var previousGitConfiguration: [String: String]?
    var appliedGitConfiguration: [String: String]?
    var createdAt: Date

    enum CodingKeys: String, CodingKey { case id, repositoryPath, normalizedRemotes, profileID, previousSSHCommand, assignedCommand, previousGitConfiguration, appliedGitConfiguration, createdAt }
    init(id: UUID, repositoryPath: String, normalizedRemotes: [String], profileID: UUID, previousSSHCommand: String?, assignedCommand: String, previousGitConfiguration: [String: String]? = nil, appliedGitConfiguration: [String: String]? = nil, createdAt: Date) {
        self.id = id; self.repositoryPath = repositoryPath; self.normalizedRemotes = normalizedRemotes; self.profileID = profileID; self.previousSSHCommand = previousSSHCommand; self.assignedCommand = assignedCommand; self.previousGitConfiguration = previousGitConfiguration; self.appliedGitConfiguration = appliedGitConfiguration; self.createdAt = createdAt
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); repositoryPath = try c.decode(String.self, forKey: .repositoryPath); normalizedRemotes = try c.decodeIfPresent([String].self, forKey: .normalizedRemotes) ?? []; profileID = try c.decode(UUID.self, forKey: .profileID)
        previousSSHCommand = try c.decodeIfPresent(String.self, forKey: .previousSSHCommand); assignedCommand = try c.decode(String.self, forKey: .assignedCommand); previousGitConfiguration = try c.decodeIfPresent([String: String].self, forKey: .previousGitConfiguration); appliedGitConfiguration = try c.decodeIfPresent([String: String].self, forKey: .appliedGitConfiguration); createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

struct GitIdentitySettings: Codable, Hashable, Sendable {
    var name: String?
    var email: String?
    var signingKeyPath: String?
    var signCommits = false
}

struct RepositoryRoot: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var path: String
    var excludedDirectoryNames: [String] = [".build", "Pods", "node_modules", "vendor"]
    var enabled = true
    var addedAt: Date = Date()
}

enum RepositoryHealth: String, Codable, CaseIterable, Sendable {
    case healthy, unassigned, drifted, wrongAlias, missingProfile, missingKey, httpsRemote, unavailable
    var title: String { switch self { case .healthy: "Healthy"; case .unassigned: "Unassigned"; case .drifted: "Configuration drift"; case .wrongAlias: "Remote alias mismatch"; case .missingProfile: "Missing account"; case .missingKey: "Missing key"; case .httpsRemote: "HTTPS remote"; case .unavailable: "Unavailable" } }
}

struct RepositoryRecord: Identifiable, Hashable, Sendable {
    var id: String { path }
    var path: String
    var remotes: [String]
    var primaryRemote: String?
    var remoteHost: String?
    var remoteOwner: String?
    var gitUserName: String?
    var gitUserEmail: String?
    var currentSSHCommand: String?
    var assignedProfileID: UUID?
    var health: RepositoryHealth
    var healthDetail: String
    var validatedAt: Date
}

struct ProfileRule: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var name: String
    var profileID: UUID
    var rootPathPrefix: String?
    var remoteHostname: String?
    var remoteOwner: String?
    var repositoryNamePattern: String?
    var priority: Int = 100
    var enabled = true
}

struct ProfileSuggestion: Identifiable, Hashable, Sendable {
    var id: String { "\(repositoryPath)|\(ruleID.uuidString)" }
    var repositoryPath: String
    var profileID: UUID
    var ruleID: UUID
    var ruleName: String
    var reason: String
}

enum AuditAction: String, Codable { case assignment, repair, unassignment, clone, agentAdd, agentRemove, importArchive, trustRemoval, ruleApplied }
struct AuditEvent: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var date: Date = Date()
    var action: AuditAction
    var summary: String
    var repositoryName: String?
    var profileName: String?
    var rollbackAssignment: RepositoryAssignment?
    // Older events lack a reviewed snapshot and cannot safely reverse a later assignment.
    var rollbackChange: RepositoryChange?
}

struct RepositoryChange: Codable, Hashable, Sendable {
    var before: [String: String]
    var after: [String: String]
    var previous: RepositoryAssignment?
    var applied: RepositoryAssignment?
}

struct AgentIdentity: Identifiable, Hashable, Sendable {
    var id: String { fingerprint }
    var bits: String
    var fingerprint: String
    var comment: String
    var algorithm: String
}

struct KeyHealth: Identifiable, Hashable, Sendable {
    var id: String { privatePath }
    var privatePath: String
    var permissions: String
    var publicKeyPresent: Bool
    var duplicateFingerprint: Bool
    var modifiedAt: Date?
    var rotationDate: Date?
    var issues: [String]
}

struct HostTrustRecord: Identifiable, Hashable, Sendable {
    var id: String { "\(host)|\(filePath)|\(fingerprint)" }
    var host: String
    var filePath: String
    var fingerprint: String
    var keyType: String
    var line: String
}

struct SwitchSSHStore: Codable {
    var schemaVersion = 6
    var appearance: AppearancePreference = .system
    var appIcon: AppIconChoice = .terminalKey
    var appIconPlacement: AppIconPlacement = .both
    var theme: AppTheme = .native
    var materialStyle: WindowMaterialStyle = .native
    var accentSelection: AccentSelection = .theme
    var accent: AccentProfile = .ocean
    var ambientMotionEnabled = false
    var ambientAnimation: AmbientAnimationStyle = .orbitRings
    var glassIntensity: Double = 0.12
    var fontSize: Double = 13
    var profiles: [SSHProfile] = []
    var assignments: [RepositoryAssignment] = []
    var pendingAssignments: [RepositoryAssignment] = []
    var onboarding = OnboardingState()
    var appLock = AppLockSettings()
    var sync = SyncSettings()
    var repositoryRoots: [RepositoryRoot] = []
    var profileRules: [ProfileRule] = []
    var auditEvents: [AuditEvent] = []
    var keyRotationDates: [String: Date] = [:]
    var premiumUnlocked = false
    var recoveryEnabled = false
    var keyOwnership: [String: SSHKeyOwnership] = [:]

    enum CodingKeys: String, CodingKey { case schemaVersion, appearance, appIcon, appIconPlacement, theme, materialStyle, accentSelection, accent, ambientMotionEnabled, ambientAnimation, glassIntensity, fontSize, profiles, assignments, pendingAssignments, onboarding, appLock, sync, repositoryRoots, profileRules, auditEvents, keyRotationDates, premiumUnlocked, recoveryEnabled, keyOwnership }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        appearance = try container.decodeIfPresent(AppearancePreference.self, forKey: .appearance) ?? .system
        appIcon = try container.decodeIfPresent(AppIconChoice.self, forKey: .appIcon) ?? .terminalKey
        appIconPlacement = try container.decodeIfPresent(AppIconPlacement.self, forKey: .appIconPlacement) ?? .both
        accent = try container.decodeIfPresent(AccentProfile.self, forKey: .accent) ?? .teal
        theme = try container.decodeIfPresent(AppTheme.self, forKey: .theme) ?? Self.theme(for: accent)
        materialStyle = try container.decodeIfPresent(WindowMaterialStyle.self, forKey: .materialStyle) ?? .native
        accentSelection = try container.decodeIfPresent(AccentSelection.self, forKey: .accentSelection) ?? .preset(accent)
        ambientMotionEnabled = try container.decodeIfPresent(Bool.self, forKey: .ambientMotionEnabled) ?? false
        ambientAnimation = try container.decodeIfPresent(AmbientAnimationStyle.self, forKey: .ambientAnimation) ?? .orbitRings
        glassIntensity = try container.decodeIfPresent(Double.self, forKey: .glassIntensity) ?? 0.12
        fontSize = max(9, min(18, try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? 13))
        profiles = try container.decodeIfPresent([SSHProfile].self, forKey: .profiles) ?? []
        assignments = try container.decodeIfPresent([RepositoryAssignment].self, forKey: .assignments) ?? []
        pendingAssignments = try container.decodeIfPresent([RepositoryAssignment].self, forKey: .pendingAssignments) ?? []
        onboarding = try container.decodeIfPresent(OnboardingState.self, forKey: .onboarding) ?? OnboardingState()
        appLock = try container.decodeIfPresent(AppLockSettings.self, forKey: .appLock) ?? AppLockSettings()
        sync = try container.decodeIfPresent(SyncSettings.self, forKey: .sync) ?? SyncSettings()
        repositoryRoots = try container.decodeIfPresent([RepositoryRoot].self, forKey: .repositoryRoots) ?? []
        profileRules = try container.decodeIfPresent([ProfileRule].self, forKey: .profileRules) ?? []
        auditEvents = try container.decodeIfPresent([AuditEvent].self, forKey: .auditEvents) ?? []
        keyRotationDates = try container.decodeIfPresent([String: Date].self, forKey: .keyRotationDates) ?? [:]
        premiumUnlocked = try container.decodeIfPresent(Bool.self, forKey: .premiumUnlocked) ?? false
        recoveryEnabled = try container.decodeIfPresent(Bool.self, forKey: .recoveryEnabled) ?? false
        keyOwnership = try container.decodeIfPresent([String: SSHKeyOwnership].self, forKey: .keyOwnership) ?? [:]
        schemaVersion = 6
    }

    private static func theme(for accent: AccentProfile) -> AppTheme {
        switch accent { case .forest: .forest; case .ocean: .ocean; case .glass, .violet: .amethyst; case .amber: .sand; default: .native }
    }
}

struct ExportSelection: Codable {
    var profileIDs: Set<UUID>
    var includePublicKeys: Bool
    var includeKnownHosts: Bool
    var privateKeyPaths: Set<String>
}

struct ArchiveManifest: Codable {
    static let currentVersion = 2
    var version: Int = currentVersion
    var createdAt: Date
    var profiles: [SSHProfile]
    var assignments: [RepositoryAssignment]
    var publicKeys: [String: Data]
    var knownHosts: [String: Data]
    var privateKeys: [String: Data]
    var hosts: [SSHHostRecord] = []

    enum CodingKeys: String, CodingKey { case version, createdAt, profiles, assignments, publicKeys, knownHosts, privateKeys, hosts }
    init(version: Int = currentVersion, createdAt: Date, profiles: [SSHProfile], assignments: [RepositoryAssignment], publicKeys: [String: Data], knownHosts: [String: Data], privateKeys: [String: Data], hosts: [SSHHostRecord] = []) {
        self.version = version; self.createdAt = createdAt; self.profiles = profiles; self.assignments = assignments; self.publicKeys = publicKeys; self.knownHosts = knownHosts; self.privateKeys = privateKeys; self.hosts = hosts
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1; createdAt = try c.decode(Date.self, forKey: .createdAt)
        profiles = try c.decode([SSHProfile].self, forKey: .profiles); assignments = try c.decode([RepositoryAssignment].self, forKey: .assignments)
        publicKeys = try c.decodeIfPresent([String: Data].self, forKey: .publicKeys) ?? [:]; knownHosts = try c.decodeIfPresent([String: Data].self, forKey: .knownHosts) ?? [:]
        privateKeys = try c.decodeIfPresent([String: Data].self, forKey: .privateKeys) ?? [:]; hosts = try c.decodeIfPresent([SSHHostRecord].self, forKey: .hosts) ?? []
    }
}
