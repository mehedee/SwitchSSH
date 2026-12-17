import SwiftUI
import AppKit

struct KeyRotationView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let key: SSHKeyRecord
    @State private var keyType: SSHKeyType = .ed25519
    @State private var comment = ""
    @State private var passphrase = ""
    @State private var confirmation = ""
    @State private var rotating = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Rotate App Managed Key", systemImage: "arrow.triangle.2.circlepath.key.fill").font(.title2.bold())
            Text("Rotating this key will generate a new key pair. Existing public keys configured on Git hosting providers and remote servers must be updated.").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            Text(key.privatePath).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
            Picker("New key type", selection: $keyType) { ForEach(SSHKeyType.allCases) { Text($0.title).tag($0) } }
            TextField("Comment (optional)", text: $comment)
            SecureField("New passphrase (optional)", text: $passphrase)
            SecureField("Confirm passphrase", text: $confirmation)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Generate New Key Pair", role: .destructive) {
                    guard passphrase == confirmation else { model.errorMessage = "The passphrases do not match."; return }
                    rotating = true
                    Task { if await model.rotateKey(key, type: keyType, comment: comment, passphrase: passphrase) { dismiss() }; rotating = false }
                }.disabled(rotating).buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 520)
        .onReceive(NotificationCenter.default.publisher(for: .switchSSHDidLock)) { _ in passphrase = ""; confirmation = "" }
    }
}

struct KeyCreatorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = "id_ed25519_switchssh"
    @State private var comment = ""
    @State private var passphrase = ""
    @State private var confirmation = ""
    @State private var keyType: SSHKeyType = .ed25519
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Generate SSH Key").font(.title2.bold())
            Text("The key is created in ~/.ssh using Apple’s ssh-keygen. Your passphrase is never stored or passed as a command-line argument.").font(.caption).foregroundStyle(.secondary)
            Picker("Key type", selection: $keyType) { ForEach(SSHKeyType.allCases) { Text($0.title).tag($0) } }
            Text(keyType.detail).font(.caption).foregroundStyle(.secondary)
            TextField("Key filename", text: $name)
            TextField("Comment (optional)", text: $comment)
            SecureField("Passphrase (optional)", text: $passphrase)
            SecureField("Confirm passphrase", text: $confirmation)
            HStack { Spacer(); Button("Cancel") { dismiss() }; Button("Generate") {
                guard passphrase == confirmation else { model.errorMessage = "The passphrases do not match."; return }
                Task { await model.createKey(type: keyType, name: name, comment: comment, passphrase: passphrase); dismiss() }
            }.buttonStyle(.borderedProminent).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        }.padding(24).frame(width: 460)
            .onChange(of: keyType) { name = $0.suggestedFilename }
        .onReceive(NotificationCenter.default.publisher(for: .switchSSHDidLock)) { _ in passphrase = ""; confirmation = "" }
    }
}

struct KeyHealthEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let key: SSHKeyRecord
    @State private var usesRotationDate: Bool
    @State private var rotationDate: Date

    init(key: SSHKeyRecord) {
        self.key = key
        _usesRotationDate = State(initialValue: false)
        _rotationDate = State(initialValue: Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date())
    }

    var body: some View {
        let health = model.keyHealth.first { $0.privatePath == key.privatePath }
        VStack(alignment: .leading, spacing: 16) {
            HStack { Label("Key Health", systemImage: "heart.text.square.fill").font(.title2.bold()); Spacer(); Button("Done") { dismiss() } }
            Text(key.privatePath).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            GlassCard(title: health?.issues.isEmpty == true ? "Healthy" : "Attention", symbol: health?.issues.isEmpty == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill") {
                LabeledContent("Permissions", value: health?.permissions ?? "Unknown")
                LabeledContent("Public/private pair", value: health?.publicKeyPresent == true ? "Available" : "Missing")
                LabeledContent("Fingerprint duplicate", value: health?.duplicateFingerprint == true ? "Detected" : "No")
                if let modified = health?.modifiedAt { LabeledContent("Modified", value: modified.formatted(date: .abbreviated, time: .omitted)) }
                ForEach(health?.issues ?? [], id: \.self) { Label($0, systemImage: "exclamationmark.triangle") }
            }
            Toggle("Set a rotation reminder", isOn: $usesRotationDate)
            if usesRotationDate { DatePicker("Rotation date", selection: $rotationDate, displayedComponents: .date) }
            HStack { Spacer(); Button("Save") { Task { await model.setRotationDate(usesRotationDate ? rotationDate : nil, for: key); dismiss() } }.buttonStyle(.borderedProminent) }
        }
        .padding(24).frame(width: 540)
        .onAppear { if let date = model.store.keyRotationDates[key.privatePath] { usesRotationDate = true; rotationDate = date } }
    }
}

struct HostListView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingCreator = false
    @State private var showingTrust = false
    @State private var renamingHost: SSHHostRecord?
    var body: some View {
        PageShell(title: "Hosts", subtitle: "Aliases and connection destinations from ~/.ssh/config", symbol: "network") {
            HStack { SectionHelpButton(section: .hosts); Button { showingTrust = true } label: { Label("Trust", systemImage: "checkmark.shield") }; Button { showingCreator = true } label: { Label("Add host", systemImage: "plus") }; RefreshButton() }
        } content: {
            ScrollView { LazyVStack(spacing: 12) { ForEach(model.hosts) { host in HostCardRow(host: host) { renamingHost = host } } }.padding(.vertical, 2) }
            .overlay { if model.hosts.isEmpty { JourneyEmptyState(title: model.keys.isEmpty ? "Create a key first" : "Add your first SSH Host", symbol: "network.slash", message: model.keys.isEmpty ? "A Host alias connects a provider or server to an identity. Complete the Keys step first." : "Choose a provider preset and create a unique alias without manually editing ~/.ssh/config.", actionTitle: "Add SSH Host") { showingCreator = true } } }
        }
        .sheet(isPresented: $showingCreator) { HostCreatorView().environmentObject(model) }
        .sheet(isPresented: $showingTrust) { HostTrustView().environmentObject(model) }
        .sheet(item: $renamingHost) { HostAliasRenameView(host: $0).environmentObject(model) }
    }
}

struct HostCardRow: View {
    let host: SSHHostRecord
    let rename: () -> Void
    var body: some View {
        HoverSurface {
            HStack(spacing: 18) {
                CardField(label: "Name / Alias", value: host.alias).frame(width: 150)
                CardField(label: "Hostname", value: host.hostname ?? "Unresolved", monospaced: true).frame(width: 180)
                CardField(label: "User", value: host.user ?? "Default").frame(width: 100)
                CardField(label: "Port", value: host.port.map(String.init) ?? "22").frame(width: 66)
                CardField(label: "Config URL", value: host.sourcePath, monospaced: true)
                Button("Rename", action: rename).frame(width: 76, alignment: .trailing)
            }
        }
    }
}

struct HostAliasRenameView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let host: SSHHostRecord
    @State private var alias: String
    init(host: SSHHostRecord) { self.host = host; _alias = State(initialValue: host.alias) }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Rename SSH Host", systemImage: "network").font(.title2.bold())
            Text("\(model.displayName) updates the exact Host directive, linked accounts, generated profile files, and matching account rules. Existing assigned repository remotes keep working through a compatibility alias.").foregroundStyle(.secondary)
            TextField("SSH Host alias", text: $alias)
            Text(host.sourcePath).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
            HStack { Spacer(); Button("Cancel") { dismiss() }; Button("Rename") { Task { if await model.renameHost(host, to: alias) { dismiss() } } }.buttonStyle(.borderedProminent).disabled(alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        }.padding(24).frame(width: 520)
    }
}

struct HostCreatorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var alias = ""
    @State private var hostname = ""
    @State private var user = "git"
    @State private var port = "22"
    @State private var keyID: UUID?
    @State private var preset: HostPreset = .github
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add SSH Host").font(.title2.bold())
            Text("Choose a popular service to prefill connection details, then edit anything you need. \(model.displayName) appends a new entry and never modifies existing hosts.").font(.caption).foregroundStyle(.secondary)
            TextField("Alias, e.g. github-work", text: $alias)
            Picker("Service preset", selection: $preset) { ForEach(HostPreset.allCases) { Text($0.rawValue).tag($0) } }
            TextField("Hostname, e.g. github.com", text: $hostname)
            TextField("User (optional)", text: $user)
            TextField("Port (optional)", text: $port)
            Picker("Identity key (optional)", selection: $keyID) { Text("Use when account is assigned").tag(UUID?.none); ForEach(model.keys) { Text(URL(fileURLWithPath: $0.privatePath).lastPathComponent).tag(Optional($0.id)) } }
            HStack { Spacer(); Button("Cancel") { dismiss() }; Button("Add Host") {
                let key = model.keys.first { $0.id == keyID }
                let parsedPort = Int(port.trimmingCharacters(in: .whitespacesAndNewlines))
                Task { await model.createHost(alias: alias, hostname: hostname, user: user, port: parsedPort, key: key); dismiss() }
            }.buttonStyle(.borderedProminent).disabled(alias.trimmingCharacters(in: .whitespaces).isEmpty || hostname.trimmingCharacters(in: .whitespaces).isEmpty) }
        }.padding(24).frame(width: 460)
            .onAppear { applyPreset(preset) }
            .onChange(of: preset) { applyPreset($0) }
    }

    private func applyPreset(_ selected: HostPreset) {
        guard selected != .custom else { hostname = ""; user = ""; port = ""; return }
        hostname = selected.hostname; user = selected.user; port = selected.port
        if alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { alias = selected.suggestedAlias }
    }
}

struct ProfileListView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingCreator = false
    @State private var identityProfile: SSHProfile?
    @State private var renamingProfile: SSHProfile?
    var body: some View {
        PageShell(title: "Accounts", subtitle: "Manage SSH keys and Git authors for your accounts", symbol: "person.text.rectangle") {
            HStack { SectionHelpButton(section: .profiles); Button { showingCreator = true } label: { Label("Add Account", systemImage: "plus") } }
        } content: {
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(model.store.profiles) { profile in
                        ProfileCardRow(profile: profile, testing: model.isTestingConnection, rename: { renamingProfile = profile }, editIdentity: { identityProfile = profile }, test: { Task { await model.testConnection(profile) } }, delete: { model.requestProfileDeletion(profile) })
                    }
                }.padding(.vertical, 2)
            }
            .overlay { if model.store.profiles.isEmpty { JourneyEmptyState(title: "Add your first account", symbol: "person.text.rectangle", message: "Connect an SSH key to your Git host.", actionTitle: "Add Account") { showingCreator = true } } }
        }
        .sheet(isPresented: $showingCreator) { AccountEditor().environmentObject(model) }
        .sheet(item: $renamingProfile) { ProfileRenameView(profile: $0).environmentObject(model) }
        .sheet(item: $identityProfile) { ProfileIdentityEditor(profile: $0).environmentObject(model) }
        .sheet(item: $model.profileDeletionCandidate) { candidate in ProfileDeletionReview(candidate: candidate).environmentObject(model) }
        .sheet(item: $model.connectionTestResult) { ConnectionTestResultView(result: $0).environmentObject(model) }
    }
}

struct ProfileCardRow: View {
    let profile: SSHProfile
    let testing: Bool
    let rename: () -> Void
    let editIdentity: () -> Void
    let test: () -> Void
    let delete: () -> Void
    var body: some View {
        HoverSurface {
            HStack(spacing: 22) {
                VStack(alignment: .leading, spacing: 5) {
                    CardField(label: "Account", value: profile.name)
                    Label(profile.hostAlias, systemImage: "network").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 5) {
                    CardField(label: "Identity", value: URL(fileURLWithPath: profile.privateKeyPath).lastPathComponent, monospaced: true)
                    if let identity = profile.gitIdentity { Text([identity.name, identity.email].compactMap { $0 }.joined(separator: " • ")).foregroundStyle(.secondary).lineLimit(1) }
                    else { Text("No repository Git identity configured").foregroundStyle(.secondary).lineLimit(1) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 10) {
                    Button("Rename", action: rename)
                    Button("Identity", action: editIdentity)
                    Button(action: test) { Label("Test", systemImage: "bolt.horizontal.circle") }.disabled(testing)
                    Button("Delete", role: .destructive, action: delete)
                }.frame(width: 320, alignment: .trailing)
            }
        }
    }
}

struct ProfileRenameView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let profile: SSHProfile
    @State private var name: String
    init(profile: SSHProfile) { self.profile = profile; _name = State(initialValue: profile.name) }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Rename Account", systemImage: "person.text.rectangle").font(.title2.bold())
            Text("Assignments and rules reference the account’s stable identifier, so the new name appears throughout \(model.displayName) without changing repository configuration.").foregroundStyle(.secondary)
            TextField("Account name", text: $name)
            HStack { Spacer(); Button("Cancel") { dismiss() }; Button("Rename") { Task { if await model.renameProfile(profile, to: name) { dismiss() } } }.buttonStyle(.borderedProminent).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        }.padding(24).frame(width: 480)
    }
}

struct ProfileDeletionReview: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let candidate: ProfileDeletionCandidate
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Delete \(candidate.profile.name)?", systemImage: "trash.fill").font(.title2.bold()).foregroundStyle(.red)
            Text(candidate.assignments.isEmpty ? "This account has no repository assignments." : "\(model.displayName) will restore the previous Git SSH setting for every repository before deleting the generated profile configuration.").foregroundStyle(.secondary)
            if !candidate.assignments.isEmpty { GlassCard(title: "Repositories to restore", symbol: "folder.fill") { ForEach(candidate.assignments) { Text($0.repositoryPath).font(.system(.caption, design: .monospaced)).textSelection(.enabled) } } }
            Text("If a repository is missing or its SSH setting changed outside \(model.displayName), deletion stops and the account remains intact.").font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Cancel") { model.profileDeletionCandidate = nil; dismiss() }; Button("Restore Repositories and Delete", role: .destructive) { Task { await model.confirmProfileDeletion(); if model.profileDeletionCandidate == nil { dismiss() } } } }
        }.padding(26).frame(minWidth: 620)
    }
}

struct ConnectionTestResultView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let result: ConnectionTestResult
    private var color: Color { switch result.status { case .success: .green; case .attention: .orange; case .failure: .red } }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label(result.status.rawValue, systemImage: result.status.symbol).font(.title2.bold()).foregroundStyle(color)
            Text(result.title).font(.headline)
            Text(result.summary).foregroundStyle(.secondary)
            GroupBox("Verified terminal command") { Text(result.command).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
            if !result.output.isEmpty { GroupBox("Safe command output") { ScrollView { Text(result.output).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 180).padding(8) } }
            HStack { Button("Copy Command") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(result.command, forType: .string) }; Spacer(); Button("Done") { model.connectionTestResult = nil; dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(26).frame(minWidth: 620)
    }
}

struct PremiumLockedView: View {
    @EnvironmentObject private var model: AppModel
    let feature: PremiumFeature
    var body: some View {
        GlassCard(title: "\(feature.rawValue) — Premium", symbol: "crown.fill") {
            Label("Premium feature locked", systemImage: "lock.fill").font(.title3.bold()).foregroundStyle(.orange)
            Text("Unlock Sync, Security and Recovery permanently. Existing preferences remain unchanged until you explicitly update them.").foregroundStyle(.secondary)
            HStack { Spacer(); Button("Unlock Premium") { model.requestPremiumUnlock(for: feature) }.buttonStyle(.borderedProminent) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PremiumUnlockView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let feature: PremiumFeature
    @State private var code = ""
    @State private var validationError: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack { Image(systemName: "crown.fill").font(.system(size: 34)).foregroundStyle(.yellow); VStack(alignment: .leading) { Text("Unlock Premium").font(.title2.bold()); Text("Unlock Sync, Security and Recovery permanently.").foregroundStyle(.secondary) } }
            SecureField("Activation Code", text: $code).textContentType(.password)
            if let validationError { Label(validationError, systemImage: "xmark.circle.fill").font(.caption).foregroundStyle(.red) }
            Text("The activation code is case sensitive and checked exactly. It is never stored or logged.").font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Cancel") { dismiss() }; Button("Unlock") { if model.unlockPremium(withCode: code) { code = ""; dismiss() } else { validationError = "The activation code is incorrect." } }.buttonStyle(.borderedProminent).disabled(code.isEmpty) }
        }.padding(26).frame(width: 480)
    }
}

struct SyncSettingsTab: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmingEnable = false
    private var entitled: Bool { ICloudSyncService.hasEntitlement }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            GlassCard(title: "iCloud Configuration Sync", symbol: "icloud.fill") {
                Text("Sync appearance and account labels for matching account IDs through your private iCloud database. Private keys, passphrases, local paths, Keychain data, and raw remotes are excluded.").foregroundStyle(.secondary)
                SettingsPreferenceRow(title: "Availability") { Text(model.iCloudStatus).foregroundStyle(entitled ? Color.primary : Color.orange) }
                SettingsPreferenceRow(title: "iCloud Sync") { Toggle("iCloud Sync", isOn: Binding(get: { model.store.sync.enabled }, set: { value in if value { confirmingEnable = true } else { model.store.sync.enabled = false; model.schedulePersist() } })).labelsHidden().toggleStyle(.switch).disabled(!entitled) }
                SettingsPreferenceRow(title: "Last sync") { Text(model.store.sync.lastSyncAt?.formatted(date: .abbreviated, time: .shortened) ?? "Never") }
                if let error = model.store.sync.lastError { Text(error).font(.caption).foregroundStyle(.orange) }
                HStack { Spacer(); Button("Refresh Status") { Task { await model.refreshICloudStatus() } }; Button("Sync Now") { Task { await model.syncNow() } }.buttonStyle(.borderedProminent).disabled(!entitled || !model.store.sync.enabled || model.isLocked) }
            }
            GlassCard(title: "Important", symbol: "exclamationmark.triangle.fill") { Text(entitled ? "Accounts on other Macs keep their own keys, hosts, Git authors and repository assignments." : "This development build is unsigned and has no CloudKit entitlement. Install a signed Developer ID build with the iCloud container entitlement to enable synchronization.").foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog("Enable iCloud Sync?", isPresented: $confirmingEnable) {
            Button("Sync Configuration Metadata") { model.store.sync.enabled = true; model.schedulePersist(); Task { await model.syncNow() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("SSH-related metadata will be stored in your private iCloud account. Private keys, passphrases, local paths, and Keychain secrets will not be uploaded.") }
        .task { await model.refreshICloudStatus() }
    }
}

struct SecuritySettingsTab: View {
    @EnvironmentObject private var model: AppModel
    @State private var passcode = ""
    @State private var confirmation = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            GlassCard(title: "App Lock", symbol: "lock.shield.fill") {
                Text(SecurityService.biometricAvailability()).foregroundStyle(.secondary)
                if !model.store.appLock.enabled {
                    SettingsPreferenceRow(title: "Recovery passcode", detail: "At least 6 characters; stored only as a salted verifier in Keychain.") { SecureField("Passcode", text: $passcode).frame(width: 260) }
                    SettingsPreferenceRow(title: "Confirm passcode") { SecureField("Confirm", text: $confirmation).frame(width: 260) }
                    HStack { Spacer(); Button("Enable App Lock") { guard passcode == confirmation else { model.errorMessage = "Passcodes do not match."; return }; model.configureAppLock(passcode: passcode); passcode = ""; confirmation = "" }.buttonStyle(.borderedProminent) }
                } else {
                    SettingsPreferenceRow(title: "Require on launch") { Toggle("Require on launch", isOn: $model.store.appLock.requireOnLaunch).labelsHidden().toggleStyle(.switch) }
                    SettingsPreferenceRow(title: "Lock when Mac locks", detail: "Locks on screen lock, sleep, or user-session switching.") { Toggle("Lock when Mac locks", isOn: $model.store.appLock.lockOnMacLock).labelsHidden().toggleStyle(.switch) }
                    SettingsPreferenceRow(title: "Automatic lock", detail: "Focus Lost locks when you switch away; timed options lock only after that delay.") { Picker("Automatic lock", selection: $model.store.appLock.inactivity) { ForEach(LockInterval.allCases) { Text($0.title).tag($0) } }.labelsHidden().frame(width: 180) }
                    Divider()
                    SettingsPreferenceRow(title: "Recovery passcode", detail: "Enter it to disable App Lock.") { SecureField("Passcode", text: $passcode).frame(width: 260) }
                    HStack { Button("Disable App Lock", role: .destructive) { model.disableAppLock(passcode: passcode); passcode = "" }; Spacer(); Button("Lock Now") { model.lockNow() }.buttonStyle(.borderedProminent) }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsPreferenceRow<Control: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder let control: Control
    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 3) { Text(title); if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }
                .frame(width: 210, alignment: .leading)
            Spacer(minLength: 24)
            control.frame(minWidth: 280, maxWidth: 440, alignment: .trailing)
        }
        .frame(maxWidth: .infinity, minHeight: 30)
    }
}

struct AppearanceTile: View {
    let appearance: AppearancePreference; let selected: Bool; let action: () -> Void
    private var title: String { switch appearance { case .system: "System"; case .light: "Light"; case .dark: "Dark" } }
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                AppearanceMiniature(appearance: appearance).frame(height: 72).overlay(RoundedRectangle(cornerRadius: 11).stroke(selected ? Color.accentColor : .primary.opacity(0.12), lineWidth: selected ? 3 : 1))
                Text(title).font(.caption.weight(selected ? .semibold : .regular))
            }
        }.buttonStyle(.plain).accessibilityLabel("Use \(title) appearance")
    }
}

struct AppearanceMiniature: View {
    let appearance: AppearancePreference
    var body: some View {
        GeometryReader { proxy in
            let dark = appearance == .dark
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(dark ? Color(red: 0.07, green: 0.09, blue: 0.13) : Color(red: 0.91, green: 0.93, blue: 0.96))
                if appearance == .system { HStack(spacing: 0) { Color(red: 0.93, green: 0.94, blue: 0.97); Color(red: 0.07, green: 0.09, blue: 0.13) }.clipShape(RoundedRectangle(cornerRadius: 10)) }
                VStack(spacing: 5) {
                    HStack(spacing: 3) { Circle().fill(.red).frame(width: 5); Circle().fill(.yellow).frame(width: 5); Circle().fill(.green).frame(width: 5); Spacer() }.padding(.horizontal, 7).frame(height: 15).background((dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)))
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 3).fill(appearance == .system ? Color.blue.opacity(0.55) : Color.blue.opacity(0.30)).frame(width: proxy.size.width * 0.25)
                        VStack(spacing: 4) { Capsule().fill(Color.blue).frame(height: 7); RoundedRectangle(cornerRadius: 3).fill(dark ? Color.white.opacity(0.14) : Color.white).frame(height: 22) }
                    }.padding([.horizontal, .bottom], 6)
                }
            }
        }.clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct AccentSwatches: View {
    @EnvironmentObject private var model: AppModel
    private let presets: [(AccentProfile, Color)] = [(.teal, .teal), (.ocean, .blue), (.violet, .purple), (.rose, .pink), (.amber, .orange), (.forest, Color(red: 0.35, green: 0.58, blue: 0.43)), (.glass, .indigo)]
    var body: some View {
        HStack(spacing: 10) {
            Button { model.store.accentSelection = .theme } label: { Image(systemName: "sparkles").frame(width: 28, height: 28).background(.regularMaterial, in: Circle()).overlay(Circle().stroke(isTheme ? Color.accentColor : .clear, lineWidth: 3)) }.buttonStyle(.plain).help("Use theme accent")
            ForEach(presets, id: \.0) { preset, color in Button { model.store.accentSelection = .preset(preset) } label: { Circle().fill(color).frame(width: 28, height: 28).overlay(Circle().stroke(isPreset(preset) ? Color.primary : .clear, lineWidth: 3)) }.buttonStyle(.plain).help(preset.title) }
            ColorPicker("Custom accent", selection: Binding(get: { customColor }, set: { model.store.accentSelection = .custom(CodableRGBAColor($0)) }), supportsOpacity: false).labelsHidden().frame(width: 30)
        }
    }
    private var isTheme: Bool { if case .theme = model.store.accentSelection { return true }; return false }
    private func isPreset(_ value: AccentProfile) -> Bool { if case .preset(let preset) = model.store.accentSelection { return preset == value }; return false }
    private var customColor: Color { if case .custom(let color) = model.store.accentSelection { return color.color }; return model.accentColor }
}

struct ExportOptionsTab: View {
    @EnvironmentObject private var model: AppModel
    @State private var password = ""
    @State private var confirmation = ""
    @State private var includePrivateKeys = false
    var body: some View {
        GlassCard(title: "Encrypted Export", symbol: "square.and.arrow.up") {
            Text("Create a portable .switchssh archive. Every export requires a password; private keys stay excluded unless you explicitly include them.").foregroundStyle(.secondary)
            SettingsPreferenceRow(title: "Password") { SecureField("New export password", text: $password).frame(width: 320) }
            SettingsPreferenceRow(title: "Confirm password") { SecureField("Confirm export password", text: $confirmation).frame(width: 320) }
            SettingsPreferenceRow(title: "Private keys", detail: "Include only when moving to a trusted Mac.") { Toggle("Include private keys", isOn: $includePrivateKeys).labelsHidden().toggleStyle(.switch) }
            HStack { Spacer(); Button("Export .switchssh…") { exportArchive() }.buttonStyle(.borderedProminent).disabled(password.isEmpty || confirmation.isEmpty) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onReceive(NotificationCenter.default.publisher(for: .switchSSHDidLock)) { _ in password = ""; confirmation = "" }
    }
    private func exportArchive() {
        let panel = NSSavePanel(); panel.allowedContentTypes = [.init(filenameExtension: "switchssh")!]; panel.nameFieldStringValue = "\(BrandingService.displayName) Backup.switchssh"
        guard panel.runModal() == .OK, model.canRevealData, let url = panel.url else { return }
        do {
            let profiles = model.store.profiles
            var publicKeys = [String: Data](), privateKeys = [String: Data](), knownHosts = [String: Data]()
            for profile in profiles {
                let pub = profile.privateKeyPath + ".pub"; if let data = try? Data(contentsOf: URL(fileURLWithPath: pub)) { publicKeys[pub] = data }
                if includePrivateKeys, let data = try? Data(contentsOf: URL(fileURLWithPath: profile.privateKeyPath)) { privateKeys[profile.privateKeyPath] = data }
                for path in profile.knownHostsPaths where knownHosts[path] == nil { if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) { knownHosts[path] = data } }
            }
            let manifest = ArchiveManifest(createdAt: Date(), profiles: profiles, assignments: model.store.assignments, publicKeys: publicKeys, knownHosts: knownHosts, privateKeys: privateKeys, hosts: model.hosts)
            try EncryptedArchiveService.export(manifest: manifest, password: password, confirmation: confirmation).write(to: url, options: [.atomic])
            model.showConfirmation("Encrypted export created")
        } catch { model.errorMessage = error.localizedDescription }
    }
}

struct ImportOptionsTab: View {
    @EnvironmentObject private var model: AppModel
    @State private var password = ""
    var body: some View {
        GlassCard(title: "Encrypted Import", symbol: "square.and.arrow.down") {
            Text("Select a password-protected .switchssh archive. \(model.displayName) validates it before any accounts or keys are changed.").foregroundStyle(.secondary)
            SettingsPreferenceRow(title: "Archive password") { SecureField("Archive password", text: $password).frame(width: 320) }
            HStack { Spacer(); Button("Choose .switchssh archive…") { importArchive() }.buttonStyle(.borderedProminent).disabled(password.isEmpty) }
            if let pending = model.pendingImport {
                LabeledContent("Verified archive", value: "\(pending.profiles.count) accounts • \(pending.privateKeys.count) private keys • \(pending.assignments.count) mappings")
                if let plan = model.importPlan, !plan.conflicts.isEmpty {
                    GlassCard(title: "Resolve \(plan.conflicts.count) conflicts", symbol: "exclamationmark.triangle.fill") {
                        ForEach(plan.conflicts) { conflict in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack { Label(conflict.title, systemImage: conflict.kind == .key ? "key.fill" : "network"); Spacer(); Picker("Decision", selection: Binding(get: { plan.decisions[conflict.id] ?? .skip }, set: { model.setImportDecision(conflict, $0) })) { Text("Skip").tag(ImportConflictDecision.skip); Text("Replace").tag(ImportConflictDecision.replace) }.labelsHidden().frame(width: 120).disabled(!conflict.canReplace) }
                                Text("Local: \(conflict.localSummary)").font(.caption).foregroundStyle(.secondary)
                                Text("Import: \(conflict.importedSummary)").font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical, 4)
                        }
                        HStack { Button("Skip All") { model.setAllImportDecisions(.skip) }; Button("Replace All Where Safe") { model.setAllImportDecisions(.replace) } }
                    }
                }
                HStack { Button("Cancel Import", role: .cancel) { model.cancelImport() }; Button("Apply Reviewed Import") { Task { await model.applyPendingImport() } }.buttonStyle(.borderedProminent) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onReceive(NotificationCenter.default.publisher(for: .switchSSHDidLock)) { _ in password = ""; model.cancelImport() }
    }
    private func importArchive() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.init(filenameExtension: "switchssh")!]; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, model.canRevealData, let url = panel.url else { return }
        do { let manifest = try EncryptedArchiveService.import(Data(contentsOf: url), password: password); Task { await model.prepareImport(manifest) }; model.showConfirmation("Archive verified and ready for conflict review") }
        catch { model.errorMessage = error.localizedDescription }
    }
}

struct SettingsHelpTab: View {
    @State private var expandedSection: String? = "Appearance"
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            GlassCard(title: "Settings reference", symbol: "slider.horizontal.3") {
                Text("Choose a section to understand every option, its safety boundary, and when to use it. For setup workflows and troubleshooting, open the complete Apple Help Book.").foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button { HelpBookService.open(.settingsOverview) } label: { Label("Open \(BrandingService.displayName) Help", systemImage: "questionmark.circle") }
                        .buttonStyle(.borderedProminent)
                }
            }
            ForEach(SettingsHelpSection.all) { section in
                SettingsHelpAccordionRow(section: section, isExpanded: expandedSection == section.id) {
                    withAnimation(.easeInOut(duration: 0.2)) { expandedSection = expandedSection == section.id ? nil : section.id }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsHelpSection: Identifiable {
    let id: String
    let symbol: String
    let summary: String
    let options: [(name: String, detail: String)]

    static let all: [SettingsHelpSection] = [
        .init(id: "Appearance", symbol: "paintbrush.fill", summary: "Control how SwitchSSH looks, moves, scales, and where it remains available.", options: [
            ("Appearance", "Auto follows the current macOS appearance; Light and Dark keep a fixed interface."),
            ("Liquid Glass", "Solid removes translucency. Tinted Glass adds restrained blur and palette tint. Clear Glass is the most transparent option."),
            ("Glass strength", "Adjusts the tint in Tinted Glass. Reduce Transparency takes priority."),
            ("Font size", "Scales application text from 9 to 18 pt while preserving the hierarchy between titles, labels, details, and code."),
            ("Ambient animation", "Turns the decorative background motion on or off. Reduce Motion in macOS disables it regardless of this setting."),
            ("Animation style", "Choose Orbit Rings, Aurora Wave, or Matrix Drift. Decorative motion pauses while inactive."),
            ("Palette", "Changes the coordinated surfaces, cards, selections, and semantic colors throughout the app."),
            ("Accent", "Use the theme accent, choose a preset swatch, or select a custom color with the macOS color picker."),
            ("General → Show SwitchSSH in", "Keep SwitchSSH in the Dock, menu bar, or both. Use Open SwitchSSH in the menu bar to return to the main window."),
            ("Application icon", "Changes the running app, Dock, and full-color menu-bar icon. The packaged app retains its signed Finder icon.")
        ]),
        .init(id: "Export", symbol: "square.and.arrow.up", summary: "Create a portable, password-encrypted .switchssh archive that you store yourself.", options: [
            ("Password", "Encrypts the archive. SwitchSSH does not store it, so keep it separately from the archive."),
            ("Confirm password", "Prevents exporting an archive with a mistyped password."),
            ("Private keys", "Off by default. Enable only when moving to a trusted Mac; normal backups include accounts, mappings, public keys, Hosts, and known-hosts data without private keys."),
            ("Export .switchssh", "Choose where the encrypted archive is saved. Temporary password fields are cleared when App Lock activates.")
        ]),
        .init(id: "Import", symbol: "square.and.arrow.down", summary: "Decrypt and review an archive before SwitchSSH changes local configuration.", options: [
            ("Archive password", "Decrypts and verifies the selected archive; it is never persisted and is cleared when the app locks."),
            ("Choose archive", "Runs a non-mutating review before importing accounts, keys, Hosts, or repository mappings."),
            ("Skip", "Keep the matching local key or Host and map imported accounts to it."),
            ("Replace", "Use the imported item only where replacement is safe. Keys go to the managed import directory; unrelated ~/.ssh keys are not overwritten."),
            ("Bulk decisions", "Skip All applies the local choice everywhere. Replace All Where Safe leaves unsafe replacements skipped."),
            ("Apply or Cancel", "Apply Reviewed Import commits the reviewed plan. Cancel Import performs no import writes. Unavailable repository paths remain pending.")
        ]),
        .init(id: "Sync", symbol: "icloud.fill", summary: "Optionally synchronize non-secret configuration metadata through your private iCloud database.", options: [
            ("Premium access", "Visible while locked. Selecting Sync opens the exact, case-sensitive lifetime activation dialog; submitted text is never stored."),
            ("Availability", "Shows whether the current signed build, entitlement, and iCloud account can use CloudKit."),
            ("iCloud Sync", "Syncs appearance and labels for matching accounts after confirmation."),
            ("Privacy boundary", "Private keys, passphrases, Keychain records, agent sockets, raw remotes, and usable repository paths are never synchronized."),
            ("Last sync", "Shows the most recent successful synchronization time and any current error."),
            ("Refresh Status", "Rechecks account and entitlement availability without applying configuration."),
            ("Sync Now", "Syncs account labels by ID. Keys and repository assignments stay on this Mac.")
        ]),
        .init(id: "Security", symbol: "lock.shield.fill", summary: "Protect visible SSH metadata with Touch ID and a local recovery passcode.", options: [
            ("Premium access", "Activation exposes Security without enabling App Lock or changing existing Security preferences."),
            ("Recovery passcode", "A salted verifier is stored in Keychain; the raw passcode is never saved. At least six characters are required."),
            ("Touch ID", "When available, macOS handles biometric authentication. SwitchSSH never receives fingerprint data."),
            ("Require on launch", "Starts SwitchSSH behind the lock screen."),
            ("Lock when Mac locks", "Locks on the macOS lock screen, display or system sleep, and user-session switching."),
            ("Automatic lock", "Choose Focus Lost, 1, 5, 15, or 30 minutes after SwitchSSH loses focus, or Never. Automatic Touch ID runs once per lock; use Try Touch ID Again after cancelling."),
            ("Lock Now", "Immediately hides keys, accounts, repositories, diagnostics, and transient passwords."),
            ("Disable App Lock", "Requires the recovery passcode before removing lock protection.")
        ]),
        .init(id: "Recovery", symbol: "clock.arrow.circlepath", summary: "Restore versioned local snapshots or safely remove only SwitchSSH-managed state.", options: [
            ("Premium access", "Activation exposes Recovery but leaves Automatic Recovery off until you explicitly enable it."),
            ("Automatic Recovery", "Enabling creates one snapshot immediately and continues the normal save-snapshot workflow. Disabling stops future snapshots and preserves existing ones."),
            ("Application data", "Settings and snapshots live under ~/Library/Application Support/SwitchSSH."),
            ("Generated profiles", "Deterministic SSH profile files live under ~/.ssh/switchssh."),
            ("Recovery snapshots", "Restore a previously valid local store, including account and assignment metadata."),
            ("Delete managed data", "Deletes SwitchSSH settings, snapshots, and generated profiles only. SSH keys, known_hosts, and shared ~/.ssh/config entries are preserved.")
        ]),
        .init(id: "Help and About", symbol: "questionmark.circle.fill", summary: "Choose the right source of guidance and verify the installed application version.", options: [
            ("Settings Help", "This tab explains every Settings control and its privacy or safety implications."),
            ("Help Center", "The main app’s interactive guide teaches keys, Hosts, accounts, repositories, agent management, trust, and troubleshooting."),
            ("Apple Help", "SwitchSSH Help opens the complete searchable manual in macOS Help Viewer. The ? button opens the topic for the active Settings tab."),
            ("About", "Displays the installed marketing version, build, compatibility, product description, and local-first privacy statement.")
        ])
    ]
}

struct SettingsHelpAccordionRow: View {
    let section: SettingsHelpSection
    let isExpanded: Bool
    let toggle: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    Image(systemName: section.symbol).foregroundStyle(.tint).frame(width: 28)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(section.id).font(.headline)
                        Text(BrandingService.text(section.summary)).font(.caption).foregroundStyle(.secondary).lineLimit(isExpanded ? nil : 2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary).rotationEffect(.degrees(isExpanded ? 90 : 0))
                }.padding(16).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if isExpanded {
                Divider().padding(.horizontal, 16)
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(section.options.enumerated()), id: \.offset) { _, option in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(option.name).font(.subheadline.weight(.semibold))
                            Text(BrandingService.text(option.detail)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.padding(16).transition(.opacity)
            }
        }
        .background(.regularMaterial.opacity(0.76), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(isExpanded ? Color.accentColor.opacity(0.38) : .primary.opacity(0.09), lineWidth: isExpanded ? 1.5 : 1))
        .clipped()
    }
}

struct SettingsAboutTab: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            GlassCard(title: "\(model.displayName) \(AppMetadata.displayVersion)", symbol: "terminal.fill") { Text(AppMetadata.summary.replacingOccurrences(of: "SwitchSSH", with: model.displayName)).foregroundStyle(.secondary) }
            GlassCard(title: "Privacy by design", symbol: "lock.shield.fill") { Text("Private keys stay on your Mac. Optional archives are password encrypted and stored wherever you choose. Existing ~/.ssh files are only changed when you explicitly add a Host.").foregroundStyle(.secondary) }
            GlassCard(title: "Compatibility", symbol: "cpu") { Text("Native ARM64 build for macOS 13 and later. Uses Apple’s system ssh, ssh-keygen, ssh-add, and git tools.").foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct RecoverySettingsTab: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmingDelete = false
    @State private var restoreCandidate: RecoveryCandidate?
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            GlassCard(title: "Local Recovery", symbol: "clock.arrow.circlepath") {
                SettingsPreferenceRow(title: "Automatic Recovery", detail: "Off by default. Enabling immediately creates one snapshot; disabling preserves existing snapshots.") { Toggle("Automatic Recovery", isOn: Binding(get: { model.store.recoveryEnabled }, set: { value in Task { await model.setRecoveryEnabled(value) } })).labelsHidden().toggleStyle(.switch) }
                Text("\(model.displayName) keeps versioned snapshots in your private Application Support folder only while Automatic Recovery is enabled. Removing the app does not remove these files.").foregroundStyle(.secondary)
                SettingsPreferenceRow(title: "Application data") { Text("~/Library/Application Support/SwitchSSH").font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
                SettingsPreferenceRow(title: "Generated profiles") { Text("~/.ssh/switchssh").font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
            }
            GlassCard(title: "Recovery Snapshots", symbol: "externaldrive.fill.badge.timemachine") {
                if model.recoverySnapshots.isEmpty { Text("No recovery snapshots are available yet.").foregroundStyle(.secondary) }
                ForEach(model.recoverySnapshots) { snapshot in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) { Text(snapshot.envelope.metadata.lastSavedAt.formatted(date: .abbreviated, time: .shortened)).font(.headline); Text("\(snapshot.envelope.store.profiles.count) accounts • \(snapshot.envelope.store.assignments.count) assignments").font(.caption).foregroundStyle(.secondary) }
                        Spacer(); Button("Review Restore…") { restoreCandidate = snapshot }
                    }.padding(.vertical, 4)
                }
            }
            GlassCard(title: "Delete Managed Data", symbol: "trash.fill") {
                Text("Deletes \(model.displayName) settings, snapshots, and ~/.ssh/switchssh. It never deletes SSH keys, known_hosts, or ~/.ssh/config.").foregroundStyle(.secondary)
                Button("Delete managed data…", role: .destructive) { confirmingDelete = true }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
        .alert("Restore local settings?", isPresented: Binding(get: { restoreCandidate != nil }, set: { if !$0 { restoreCandidate = nil } }), presenting: restoreCandidate) { candidate in
            Button("Cancel", role: .cancel) {}
            Button("Restore", role: .destructive) { Task { await model.restoreSnapshot(candidate) } }
        } message: { candidate in
            Text("Replace managed settings with the snapshot from \(candidate.envelope.metadata.lastSavedAt.formatted()) containing \(candidate.envelope.store.profiles.count) accounts. Repository files remain unchanged.")
        }
        .confirmationDialog("Delete \(model.displayName) managed data permanently?", isPresented: $confirmingDelete) {
            Button("Delete Application Support and ~/.ssh/switchssh", role: .destructive) { Task { await model.permanentlyDeleteManagedData() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("SSH keys, known_hosts, and ~/.ssh/config will be preserved.") }
    }
}

struct RecoveryReviewView: View {
    @EnvironmentObject private var model: AppModel
    let candidate: RecoveryCandidate
    @State private var confirmingDelete = false
    @State private var restoreCandidate: RecoveryCandidate?
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("Previous \(model.displayName) Setup Found", systemImage: "clock.arrow.circlepath").font(.title2.bold())
            Text("Review the retained local setup before continuing. Nothing has been restored or deleted yet.").foregroundStyle(.secondary)
            GlassCard(title: "Saved setup", symbol: "externaldrive.fill") {
                LabeledContent("Last saved", value: candidate.envelope.metadata.lastSavedAt.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Accounts", value: "\(candidate.envelope.store.profiles.count)")
                LabeledContent("Repository assignments", value: "\(candidate.envelope.store.assignments.count)")
                LabeledContent("Theme", value: candidate.envelope.store.theme.title)
                LabeledContent("Missing key paths", value: "\(candidate.missingKeyPaths.count)")
                LabeledContent("Missing repositories", value: "\(candidate.missingRepositoryPaths.count)")
            }
            HStack { Button("Delete Permanently…", role: .destructive) { confirmingDelete = true }; Spacer(); Button("Start Fresh") { Task { await model.startFresh() } }; Button("Restore Previous Setup") { Task { await model.restoreRecoveryCandidate() } }.buttonStyle(.borderedProminent) }
        }.padding(28).frame(minWidth: 640, idealWidth: 700)
        .interactiveDismissDisabled()
        .confirmationDialog("Delete retained \(model.displayName) data?", isPresented: $confirmingDelete) {
            Button("Delete Application Support and ~/.ssh/switchssh", role: .destructive) { Task { await model.permanentlyDeleteManagedData() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("SSH keys, known_hosts, and ~/.ssh/config will remain untouched.") }
    }
}

struct AssignmentConfirmationView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let confirmation: AssignmentConfirmation
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 38)).foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 3) { Text("Account Assigned").font(.title2.bold()); Text("Git’s repository-local SSH configuration was updated and verified.").foregroundStyle(.secondary) }
            }
            GlassCard(title: "Verified Assignment", symbol: "checkmark.shield.fill") {
                LabeledContent("Account", value: confirmation.profileName)
                LabeledContent("Repository", value: URL(fileURLWithPath: confirmation.repositoryPath).lastPathComponent)
                Text(confirmation.repositoryPath).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                Divider()
                Text("\(model.displayName) wrote core.sshCommand with `git config --local`, then read the same value back from this repository and required an exact match before showing this confirmation.").font(.caption).foregroundStyle(.secondary)
                Text(confirmation.verifiedCommand).font(.system(.caption, design: .monospaced)).textSelection(.enabled).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(.black.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                if !confirmation.appliedGitConfiguration.isEmpty {
                    Divider()
                    Text("Git identity values applied and verified").font(.headline)
                    ForEach(confirmation.appliedGitConfiguration.keys.sorted(), id: \.self) { key in
                        LabeledContent(key, value: confirmation.appliedGitConfiguration[key] ?? "")
                        Text("Previous: \(confirmation.previousGitConfiguration[key] ?? "Not set")").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            GlassCard(title: "Verify From Terminal", symbol: "terminal.fill") {
                Text("Run this command. It changes to the project directory, prints the current working directory, and shows the repository-local source and SSH command.").font(.caption).foregroundStyle(.secondary)
                Text("$ \(confirmation.verificationPrompt)").font(.system(.caption, design: .monospaced)).textSelection(.enabled).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                HStack { Spacer(); Button { copyVerificationCommand() } label: { Label("Copy Terminal Command", systemImage: "doc.on.doc") }; Button("Done") { dismiss() }.buttonStyle(.borderedProminent) }
            }
        }.padding(28).frame(minWidth: 680, idealWidth: 740)
    }
    private func copyVerificationCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(confirmation.verificationPrompt, forType: .string)
        model.showConfirmation("Verification command copied")
    }
}

struct IconChoiceCard: View {
    let choice: AppIconChoice; let isSelected: Bool; let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                IconPreview(choice: choice).frame(width: 80, height: 80)
                Text(choice.title).font(.caption.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                Text(choice.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity).padding(8).background(isSelected ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(isSelected ? Color.accentColor : .primary.opacity(0.08), lineWidth: isSelected ? 2 : 1))
        }.buttonStyle(.plain).accessibilityLabel("Use \(choice.title) icon")
    }
}

struct IconPreview: View {
    let choice: AppIconChoice
    var body: some View {
        Group {
            if let url = AppResourceLocator.url(forResource: choice.resourceName, withExtension: "png"), let image = NSImage(contentsOf: url) { Image(nsImage: image).resizable().scaledToFill() }
            else { Image(systemName: "terminal.fill").resizable().scaledToFit().padding() }
        }
    }
}

struct DiagnosticsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var snapshot: DiagnosticSnapshot?
    @State private var scanning = false
    var body: some View {
        PageShell(title: "Diagnostics", subtitle: "Verify macOS, OpenSSH, Git, and managed paths", symbol: "stethoscope") {
            HStack { SectionHelpButton(section: .diagnostics); Button { copyReport() } label: { Label("Copy Report", systemImage: "doc.on.doc") }.disabled(snapshot == nil); RefreshButton(action: refreshDiagnostics, isBusy: scanning) }
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    GlassCard(title: "Runtime Operations", symbol: "gauge.with.dots.needle.67percent") {
                        LabeledContent("Active operations", value: "\(model.activeOperationCount)")
                        LabeledContent("Last repository scan", value: model.lastRepositoryScanDuration.map { "\($0.formatted(.number.precision(.fractionLength(2)))) seconds" } ?? "Not run")
                        LabeledContent("Recent operation failures", value: "\(model.recentOperationFailures)")
                        Text("These counters stay on this Mac and are never telemetry.").font(.caption).foregroundStyle(.secondary)
                    }
                    if let snapshot {
                        DiagnosticGroup(title: "System Information", symbol: "desktopcomputer", items: snapshot.system)
                        DiagnosticGroup(title: "Toolchain", symbol: "terminal.fill", items: snapshot.tools)
                        DiagnosticGroup(title: "SSH Environment", symbol: "checkmark.shield.fill", items: snapshot.environment)
                    } else { ProgressView("Collecting local diagnostics…").frame(maxWidth: .infinity, minHeight: 260) }
                }
            }.scrollContentBackground(.hidden)
        }.task { await scan() }
    }
    private func refreshDiagnostics() { Task { await scan() } }
    private func scan() async { scanning = true; snapshot = await DiagnosticsService.scan(store: model.store, keyCount: model.keys.count, hostCount: model.hosts.count); scanning = false }
    private func copyReport() { guard let report = snapshot?.redactedReport else { return }; NSPasteboard.general.clearContents(); NSPasteboard.general.setString(report, forType: .string); model.showConfirmation("Redacted diagnostic report copied") }
}

struct DiagnosticGroup: View {
    let title: String; let symbol: String; let items: [DiagnosticItem]
    var body: some View { GlassCard(title: title, symbol: symbol) { ForEach(items) { item in HStack(alignment: .firstTextBaseline) { Label(item.label, systemImage: statusSymbol(item.status)).frame(maxWidth: .infinity, alignment: .leading); Text(item.value).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).multilineTextAlignment(.trailing).textSelection(.enabled) }.foregroundStyle(statusColor(item.status)); if item.id != items.last?.id { Divider() } } } }
    private func statusSymbol(_ status: DiagnosticStatus) -> String { switch status { case .available: "checkmark.circle.fill"; case .attention: "exclamationmark.triangle.fill"; case .unavailable: "xmark.octagon.fill" } }
    private func statusColor(_ status: DiagnosticStatus) -> Color { switch status { case .available: .green; case .attention: .orange; case .unavailable: .red } }
}

struct RefreshButton: View {
    var action: (() -> Void)? = nil
    var isBusy: Bool? = nil
    @EnvironmentObject private var model: AppModel
    @State private var rotation = 0.0
    var body: some View {
        let busy = isBusy ?? model.isScanning
        Button { withAnimation(.linear(duration: 0.62)) { rotation += 360 }; if let action { action() } else { Task { await model.refreshInventory() } } } label: { HStack(spacing: 6) { Image(systemName: "arrow.clockwise").rotationEffect(.degrees(rotation)); Text("Refresh") } }.disabled(busy).accessibilityLabel(busy ? "Refreshing" : "Refresh")
    }
}

struct SectionHelpButton: View {
    let section: SwitchSSHSection
    @State private var showingHelp = false
    var body: some View { Button { showingHelp = true } label: { Label("Help", systemImage: "questionmark.circle") }.sheet(isPresented: $showingHelp) { SectionHelpView(section: section) } }
}

struct SectionHelpView: View {
    let section: SwitchSSHSection
    @Environment(\.dismiss) private var dismiss
    private var guide: (String, String, [String], String) {
        switch section {
        case .keys: ("Keys", "Keys prove your identity to an SSH server.", ["Use Generate key for a new Ed25519 identity.", "Choose a memorable filename and optional passphrase.", "Use the fingerprint to verify the correct key."], "id_ed25519_work")
        case .hosts: ("Hosts", "Hosts store where and how SSH connects.", ["Click Add Host.", "Enter an alias such as github-work and the hostname github.com.", "Optionally select a key; SwitchSSH safely writes the entry to ~/.ssh/config."], "Host github-work → HostName github.com → User git")
        case .profiles: ("Accounts", "An account pairs one host with an SSH key.", ["Choose Add Account.", "Enter a host or alias and select a key.", "Optionally set the Git author and signing key."], "github.com + id_ed25519_work")
        case .repositories: ("Repositories", "Choose which account Git uses in this project.", ["Open a project or scan a folder.", "Pick the account and review the changes.", "Apply & Verify checks local settings. Test Connection contacts the remote."], "~/Code/app → Work")
        case .rules: ("Rules", "Suggest accounts using repository details.", ["Match an owner, host or folder.", "Review each suggestion before applying."], "Owner → account")
        case .activity: ("Activity", "Review the local, redacted SwitchSSH audit trail.", ["Assignments, repairs, agent changes, imports, and trust removals are recorded.", "Use Undo when a verified previous Git configuration remains available.", "Private-key contents and passphrases are never recorded."], "Verified change → local audit → rollback")
        case .diagnostics: ("Diagnostics", "Check the local tools SwitchSSH relies on.", ["Confirm system SSH and Git paths.", "Use Refresh in SSH Keys after changing ~/.ssh.", "Review the status line before retrying an operation."], "System SSH: /usr/bin/ssh")
        case .help: ("Help", "Open Guided Setup to connect a repository.", ["Choose a local repository.", "Select or add an account.", "Review and verify the changes."], "Repository → Account → Review")
        }
    }
    var body: some View {
        let item = guide
        VStack(alignment: .leading, spacing: 18) {
            HStack { Label(item.0, systemImage: section.symbol).font(.title2.bold()); Spacer(); Button("Done") { dismiss() } }
            Text(BrandingService.text(item.1)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) { ForEach(Array(item.2.enumerated()), id: \.offset) { index, step in Label("\(index + 1). \(BrandingService.text(step))", systemImage: "checkmark.circle.fill").foregroundStyle(index == 0 ? .mint : .primary) } }
            GlassCard(title: "Mini demo", symbol: "play.rectangle.fill") { Text(item.3).font(.system(.body, design: .monospaced)).textSelection(.enabled) }
        }.padding(24).frame(width: 500)
    }
}

struct HelpCenterView: View {
    @State private var expandedTopic: String?
    private let topics = HelpTopic.all
    var body: some View {
        PageShell(title: "Help Center", subtitle: "Learn SSH safely, one concept at a time", symbol: "questionmark.circle.fill") { EmptyView() } content: {
            ScrollView { VStack(alignment: .leading, spacing: 12) {
                GlassCard(title: "How to use this guide", symbol: "hand.tap.fill") { Text("Click anywhere on a topic card to open it. Opening a different topic automatically closes the current one. Commands are examples you can inspect and copy; \(BrandingService.displayName) never runs a Help command automatically.").foregroundStyle(.secondary) }
                ForEach(topics) { topic in
                    HelpAccordionRow(topic: topic, isExpanded: expandedTopic == topic.id) {
                        withAnimation(.easeInOut(duration: 0.20)) { expandedTopic = expandedTopic == topic.id ? nil : topic.id }
                    }
                }
            } }.scrollContentBackground(.hidden)
        }
    }
}

struct HelpTopic: Identifiable {
    let id: String; let title: String; let symbol: String; let overview: String; let steps: [String]; let command: String?
    static let all: [HelpTopic] = [
        HelpTopic(id: "concepts", title: "Understand keys, hosts, accounts, and repositories", symbol: "link.circle.fill", overview: "These four objects form one chain. A private key proves your identity; a Host alias describes a destination; an account binds that alias to one exact key; and a repository assignment tells Git to use that account.", steps: ["Keep private keys secret. Only the matching .pub file should be uploaded to GitHub, GitLab, or another server.", "Use a memorable Host alias such as github-work instead of changing the real provider hostname.", "Create one account for each account or purpose so SSH never guesses between identities.", "Assign the account to the folder containing .git. The setting remains active when SwitchSSH is closed."], command: nil),
        HelpTopic(id: "key", title: "Create and register an Ed25519 key", symbol: "key.fill", overview: "Ed25519 is the recommended modern default for most Git providers. SwitchSSH calls Apple’s ssh-keygen locally and never stores the passphrase.", steps: ["Open SSH Keys and select Generate Key.", "Choose a descriptive filename such as id_ed25519_github_work; do not include a slash.", "Add an optional comment and a strong passphrase for important accounts.", "After generation, copy the contents of the .pub file—not the private file—to your provider’s SSH key settings.", "Refresh SSH Keys and compare the displayed fingerprint with the fingerprint reported by the provider."], command: "ssh-keygen -lf ~/.ssh/id_ed25519_github_work.pub"),
        HelpTopic(id: "host", title: "Add a provider preset or custom SSH host", symbol: "network", overview: "A Host entry gives a connection a stable alias. SwitchSSH appends a new block to ~/.ssh/config without replacing your existing host entries.", steps: ["Open Hosts and choose Add Host.", "Select GitHub, GitLab, Bitbucket, Azure DevOps, SourceHut, Codeberg, or Custom.", "Enter a unique alias such as github-work. Provider hostname, user, and port are prefilled but remain editable.", "Optionally select an identity key now; the later account still enforces the final key choice.", "Save, refresh, and confirm the alias resolves to the expected hostname."], command: "ssh -G github-work | head"),
        HelpTopic(id: "accounts", title: "Use personal and work accounts together", symbol: "person.2.fill", overview: "Each account can use a different key on the same Git host.", steps: ["Open Accounts and choose Add Account.", "Name the account and enter a hostname or existing SSH alias.", "Choose a key or generate one. Register its public key with your provider.", "Repeat for the second account, then choose the correct account for each repository."], command: nil),
        HelpTopic(id: "assign", title: "Connect a repository", symbol: "folder.fill", overview: "Guided Setup connects one repository without editing your global Git settings.", steps: ["Choose a local repository and an account.", "Check the SSH key, Git author and signing changes before choosing Apply & Verify.", "Use Test Connection to check remote access.", "To change accounts later, press ⌘K in Repositories or use the menu bar.", "Undo in Activity returns to the previous selection. Unassign restores the original local settings."], command: "git config --local --show-origin --get core.sshCommand"),
        HelpTopic(id: "discover", title: "Discover and diagnose project folders", symbol: "folder.badge.questionmark", overview: "Repository Roots let SwitchSSH inspect many Git projects without searching your whole Mac. Scans use a small worker pool, skip dependency/build folders and symlinks, and stop when superseded.", steps: ["Open Repositories and choose Scan a Folder.", "Select a folder such as ~/Projects rather than your entire home directory.", "Review each project’s remote, provider/owner, Git author, assigned account, and health message.", "Use Repair only for a verified SwitchSSH assignment whose core.sshCommand drifted.", "Review HTTPS and alias warnings before changing a remote; SwitchSSH never rewrites it silently."], command: "git remote -v"),
        HelpTopic(id: "rules", title: "Create safe account suggestion rules", symbol: "arrow.triangle.branch", overview: "Rules recommend an account from a repository path, remote hostname, owner, or name pattern. They do not modify Git until you review and confirm the suggestion.", steps: ["Open Repositories → Rules and choose New Rule.", "Select the target account and add at least one condition.", "Use a higher priority for more specific organization or path rules.", "If equal-priority rules disagree, SwitchSSH intentionally makes no suggestion.", "Read the displayed match reason, then apply one suggestion or confirm the batch action."], command: nil),
        HelpTopic(id: "clone", title: "Clone a repository with the correct account", symbol: "square.and.arrow.down", overview: "Clone with Account runs Git with the selected generated SSH configuration, then stores and verifies the same identity in the new repository.", steps: ["Open Repositories and choose Clone.", "Paste an SSH URL, or paste HTTPS and review the proposed SSH conversion.", "Choose the account and destination folder.", "Confirm the identity and start cloning.", "If cloning fails, inspect the partial folder; SwitchSSH does not hide or silently delete it."], command: nil),
        HelpTopic(id: "identity", title: "Pair access identity with Git author and signing", symbol: "signature", overview: "An account can optionally carry repository-local Git author values and SSH commit signing. SwitchSSH previews, applies, verifies, and later restores these values together with SSH access.", steps: ["Open Accounts and choose Identity.", "Enter the author name and email that belong to that account.", "Optionally select the public SSH signing key and enable commit signing.", "Assign the account to a repository and verify user.name, user.email, and core.sshCommand.", "Unassigning or deleting the account restores the repository’s previous local values transactionally."], command: "git config --local --list --show-origin"),
        HelpTopic(id: "agent", title: "Use SSH Keys and the agent", symbol: "key.radiowaves.forward.fill", overview: "The key file holds your identity. The SSH agent temporarily keeps a key available for signing.", steps: ["Open SSH Keys and select a key to see its agent status.", "Load it for the time you need. Unload removes the identity from the agent and leaves the file in place.", "Use Key Settings for automatic loading and Keychain options.", "Use Health & Rotation to inspect the key or set a reminder."], command: "ssh-add -l"),
        HelpTopic(id: "trust", title: "Review known-host trust safely", symbol: "checkmark.shield.fill", overview: "Known-host fingerprints identify servers, not your account. A changed server key can indicate a legitimate rotation or an attack, so SwitchSSH never accepts it automatically.", steps: ["Open Hosts → Trust.", "Compare the displayed host and fingerprint with the provider’s published fingerprint through a trusted source.", "Remove only a specific obsolete entry you understand.", "SwitchSSH creates a timestamped backup before removal.", "Reconnect manually and verify the replacement fingerprint before accepting it."], command: "ssh-keygen -F github.com"),
        HelpTopic(id: "denied", title: "Fix Permission denied (publickey)", symbol: "exclamationmark.triangle.fill", overview: "This error means the server did not accept any offered identity. Work from the account outward instead of generating another key immediately.", steps: ["Confirm the account references an existing private key and the correct Host alias.", "Confirm the matching public key is registered with the intended provider account.", "Check that the repository remote uses your alias, such as github-work, rather than github.com.", "Run the SSH test below. Many Git providers report successful authentication even though shell access is disabled.", "Open Diagnostics and resolve missing key paths, unsafe permissions, or changed Git assignments."], command: "ssh -vT git@github-work"),
        HelpTopic(id: "backup", title: "Create an encrypted backup and import it safely", symbol: "lock.shield.fill", overview: "A .switchssh archive is encrypted with your password. Accounts, mappings, public keys, and known-hosts data can be moved without using cloud backup.", steps: ["Open Settings → Data & Sync → Export and choose a strong archive password.", "Leave private keys excluded for routine configuration backups.", "Include private keys only when moving to a trusted Mac and store the archive separately from its password.", "On import, enter the archive password and review the verified item counts before applying.", "Repository mappings whose folders are unavailable remain pending rather than silently changing another project."], command: nil),
        HelpTopic(id: "recovery", title: "Recover settings after reinstalling SwitchSSH", symbol: "clock.arrow.circlepath", overview: "Deleting SwitchSSH.app normally leaves its protected Application Support data intact. A later installation checks that retained setup before onboarding.", steps: ["At the recovery review, inspect the save date, account count, assignments, and missing paths.", "Choose Restore Previous Setup to load the retained configuration.", "Choose Start Fresh to archive the old setup as a recoverable snapshot while leaving SSH files untouched.", "Permanent Delete removes SwitchSSH Application Support and ~/.ssh/switchssh only after confirmation.", "Private keys, known_hosts, and shared ~/.ssh/config entries are never removed by recovery cleanup."], command: nil),
        HelpTopic(id: "diagnostics", title: "Read Diagnostics and share a safe report", symbol: "stethoscope", overview: "Diagnostics checks the local tools and paths SwitchSSH depends on without reading private-key contents or passphrases.", steps: ["Available means the check passed; Attention means the setup may still work but should be reviewed; Unavailable means a required item is missing.", "Refresh after changing ~/.ssh, Git configuration, or repository locations.", "Review OpenSSH, Git, agent socket, directory permissions, missing paths, and assignment drift.", "Copy Diagnostic Report when asking for help. The report is redacted and excludes private key contents and remote secrets."], command: nil)
    ]
}

struct HelpAccordionRow: View {
    let topic: HelpTopic; let isExpanded: Bool; let toggle: () -> Void
    @EnvironmentObject private var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 13) {
                    Image(systemName: topic.symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(model.accentColor).frame(width: 32)
                    Text(BrandingService.text(topic.title)).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary).rotationEffect(.degrees(isExpanded ? 90 : 0))
                }.padding(18).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if isExpanded {
                Divider().padding(.horizontal, 18)
                VStack(alignment: .leading, spacing: 14) {
                    Text(BrandingService.text(topic.overview)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(topic.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 11) {
                            Text("\(index + 1)").font(.caption.bold()).foregroundStyle(.white).frame(width: 23, height: 23).background(model.accentColor, in: Circle())
                            Text(BrandingService.text(step)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let command = topic.command { CopyableCommand(command) }
                }.padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 18)
                    .clipped()
                    .transition(.asymmetric(insertion: .opacity.animation(.easeIn(duration: 0.12).delay(0.06)), removal: .opacity.animation(.easeOut(duration: 0.08))))
            }
        }
        .clipped()
        .background(.regularMaterial.opacity(0.78), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(isExpanded ? model.accentColor.opacity(0.36) : .primary.opacity(0.09), lineWidth: isExpanded ? 1.5 : 1))
    }
}

struct CopyableCommand: View {
    let command: String
    init(_ command: String) { self.command = command }
    var body: some View { HStack { Text(command).font(.system(.caption, design: .monospaced)).textSelection(.enabled); Spacer(); Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(command, forType: .string) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.plain).help("Copy command") }.padding(10).background(.black.opacity(0.10), in: RoundedRectangle(cornerRadius: 8)) }
}

struct HelpStep: View {
    let number: Int; let title: String; let detail: String
    var body: some View { HStack(alignment: .top, spacing: 12) { Text("\(number)").font(.headline.weight(.bold)).foregroundStyle(.white).frame(width: 26, height: 26).background(.tint, in: Circle()); VStack(alignment: .leading, spacing: 3) { Text(title).font(.headline); Text(detail).foregroundStyle(.secondary) } }.padding(.vertical, 4) }
}

struct EmptyState: View {
    let title: String; let symbol: String; let message: String
    var body: some View { VStack(spacing: 10) { Image(systemName: symbol).font(.system(size: 32)).foregroundStyle(.secondary); Text(title).font(.headline); Text(message).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center) }.padding(32) }
}

struct JourneyEmptyState: View {
    let title: String; let symbol: String; let message: String; let actionTitle: String; let action: () -> Void
    var body: some View { VStack(spacing: 12) { Image(systemName: symbol).font(.system(size: 38)).foregroundStyle(.tint); Text(title).font(.title2.bold()); Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 440); Button(actionTitle, action: action).buttonStyle(.borderedProminent) }.padding(34).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20)) }
}
