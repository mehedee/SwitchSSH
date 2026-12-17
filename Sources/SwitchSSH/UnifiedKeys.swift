import AppKit
import SwiftUI

// MARK: - Inventory

/// What SwitchSSH can truthfully say about one identity in the system agent.
enum KeyAgentState: Equatable {
    case checking, unavailable, loaded, notLoaded, unverifiable

    var title: String {
        switch self {
        case .checking: "Checking…"
        case .unavailable: "Unavailable"
        case .loaded: "Loaded"
        case .notLoaded: "Not loaded"
        case .unverifiable: "Can’t verify"
        }
    }
    var symbol: String {
        switch self {
        case .checking: "ellipsis.circle"
        case .unavailable: "exclamationmark.triangle.fill"
        case .loaded: "checkmark.circle.fill"
        case .notLoaded: "circle"
        case .unverifiable: "questionmark.circle"
        }
    }
    var tint: Color {
        switch self {
        case .loaded: .green
        case .unavailable: .orange
        case .checking, .notLoaded, .unverifiable: .secondary
        }
    }
}

enum KeyInventoryFilter: String, CaseIterable, Identifiable {
    case all = "All", loaded = "Loaded", attention = "Needs attention"
    var id: Self { self }
}

/// A key file on this Mac, or an identity that exists only in the agent.
struct KeyInventoryItem: Identifiable, Equatable {
    enum Source: Equatable {
        case file(SSHKeyRecord)
        case agentOnly(AgentIdentity)
    }

    let source: Source
    let state: KeyAgentState
    let health: KeyHealth?

    /// Key records get a new UUID on every scan, so selection follows the path or fingerprint.
    var id: String {
        switch source {
        case .file(let key): "file:" + key.privatePath
        case .agentOnly(let identity): "agent:" + identity.fingerprint
        }
    }
    var key: SSHKeyRecord? { if case .file(let key) = source { key } else { nil } }
    var fingerprint: String? {
        switch source {
        case .file(let key): key.fingerprint
        case .agentOnly(let identity): identity.fingerprint
        }
    }
    var name: String {
        switch source {
        case .file(let key): URL(fileURLWithPath: key.privatePath).lastPathComponent
        case .agentOnly(let identity): identity.comment.isEmpty || identity.comment == "no comment" ? "Unnamed identity" : identity.comment
        }
    }
    var algorithm: String {
        switch source {
        case .file(let key): KeyInventory.algorithmTitle(key.algorithm)
        case .agentOnly(let identity): KeyInventory.algorithmTitle(identity.algorithm)
        }
    }
    var origin: String { key.map { $0.ownership == .appManaged ? "App managed" : "System managed" } ?? "Agent only" }
    var needsAttention: Bool { health?.issues.isEmpty == false }
}

enum KeyInventory {
    /// Combines key files with agent identities by fingerprint. Unmatched identities are listed last.
    static func items(keys: [SSHKeyRecord], health: [KeyHealth], identities: [AgentIdentity], status: SSHAgentStatus) -> [KeyInventoryItem] {
        let loaded = Set(identities.map(\.fingerprint))
        let local = Set(keys.compactMap(\.fingerprint))
        let files = keys.map { key in
            KeyInventoryItem(source: .file(key), state: state(of: key, loaded: loaded, status: status), health: health.first { $0.privatePath == key.privatePath })
        }
        guard status == .available else { return files }
        return files + identities.filter { !local.contains($0.fingerprint) }.map { KeyInventoryItem(source: .agentOnly($0), state: .loaded, health: nil) }
    }

    private static func state(of key: SSHKeyRecord, loaded: Set<String>, status: SSHAgentStatus) -> KeyAgentState {
        switch status {
        case .checking: return .checking
        case .unavailable: return .unavailable
        case .available:
            guard let fingerprint = key.fingerprint else { return .unverifiable }
            return loaded.contains(fingerprint) ? .loaded : .notLoaded
        }
    }

    static func filter(_ items: [KeyInventoryItem], by filter: KeyInventoryFilter) -> [KeyInventoryItem] {
        switch filter {
        case .all: items
        case .loaded: items.filter { $0.state == .loaded }
        case .attention: items.filter(\.needsAttention)
        }
    }

    static func isLinked(_ profile: SSHProfile, to key: SSHKeyRecord) -> Bool { normalized(profile.privateKeyPath) == normalized(key.privatePath) }

    static func repositoryNames(for profiles: [SSHProfile], assignments: [RepositoryAssignment]) -> [String] {
        let ids = Set(profiles.map(\.id))
        return assignments.filter { ids.contains($0.profileID) }.map { URL(fileURLWithPath: $0.repositoryPath).lastPathComponent }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func algorithmTitle(_ value: String?) -> String {
        let name = (value ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "()"))
        return name.isEmpty ? "SSH key" : name.replacingOccurrences(of: "ED25519", with: "Ed25519")
    }

    private static func normalized(_ path: String) -> String {
        URL(fileURLWithPath: NSString(string: path).expandingTildeInPath).resolvingSymlinksInPath().standardizedFileURL.path
    }
}

// MARK: - Page

private enum KeySheet: Identifiable {
    case generate, agent
    case load(SSHKeyRecord), settings(SSHKeyRecord), health(SSHKeyRecord), rotate(SSHKeyRecord), delete(SSHKeyRecord)

    var id: String {
        switch self {
        case .generate: "generate"
        case .agent: "agent"
        case .load(let key): "load:" + key.privatePath
        case .settings(let key): "settings:" + key.privatePath
        case .health(let key): "health:" + key.privatePath
        case .rotate(let key): "rotate:" + key.privatePath
        case .delete(let key): "delete:" + key.privatePath
        }
    }
}

/// Key files and the identities loaded in the system agent, in one list with an inspector.
struct UnifiedKeysView: View {
    @EnvironmentObject private var model: AppModel
    @State private var filter = KeyInventoryFilter.all
    @State private var selection: String?
    @State private var sheet: KeySheet?
    @State private var unloading: SSHKeyRecord?
    @State private var isRefreshing = false
    @State private var isUnloading = false

    private var items: [KeyInventoryItem] {
        KeyInventory.items(keys: model.keys, health: model.keyHealth, identities: model.agentIdentities, status: model.agentStatus)
    }
    private var nextExpiration: Date? { model.agentKeyExpirations.values.min() }

    var body: some View {
        GeometryReader { geometry in layout(isWide: geometry.size.width >= 640) }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { Task { await refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        .disabled(isRefreshing || model.isScanning).help("Check key files and the SSH agent again")
                    Button { sheet = .generate } label: { Label("Generate Key", systemImage: "plus") }.help("Create a new SSH key")
                }
            }
            .sheet(item: $sheet) { sheetContent($0).environmentObject(model) }
            .confirmationDialog("Unload \(unloading.map(fileName) ?? "key")?", isPresented: Binding(get: { unloading != nil }, set: { if !$0 { unloading = nil } }), presenting: unloading) { key in
                Button("Unload") { unload(key) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Other apps using this agent may ask for the passphrase again. The key file and account assignments stay in place.")
            }
            .task { await model.refreshAgent() }
            .task(id: nextExpiration) { await refreshAfterExpiration() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await model.refreshAgent() } }
            .onReceive(NotificationCenter.default.publisher(for: .switchSSHDidLock)) { _ in sheet = nil; unloading = nil }
    }

    @ViewBuilder private func layout(isWide: Bool) -> some View {
        let visible = KeyInventory.filter(items, by: filter)
        let chosen = visible.first { $0.id == selection }
        if isWide {
            let current = chosen ?? visible.first
            HStack(spacing: 0) {
                browser(visible, current: current).frame(width: 300)
                Divider()
                if let current { inspector(current, showsBack: false) } else { Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
        } else if let chosen {
            inspector(chosen, showsBack: true)
        } else {
            browser(visible, current: nil)
        }
    }

    private func browser(_ visible: [KeyInventoryItem], current: KeyInventoryItem?) -> some View {
        let files = visible.filter { $0.key != nil }
        let agentOnly = visible.filter { $0.key == nil }
        return VStack(spacing: 0) {
            Picker("Show keys", selection: $filter) { ForEach(KeyInventoryFilter.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().padding(12)
            List(selection: Binding(get: { current?.id }, set: { selection = $0 })) {
                if !files.isEmpty { Section("On this Mac") { ForEach(files) { row($0).tag($0.id) } } }
                if !agentOnly.isEmpty { Section("Other identities in the agent") { ForEach(agentOnly) { row($0).tag($0.id) } } }
            }
            .listStyle(.inset).scrollContentBackground(.hidden)
            .overlay { if visible.isEmpty { emptyState } }
            Divider()
            agentFooter
        }
    }

    private func row(_ item: KeyInventoryItem) -> some View {
        let profiles = linkedProfiles(item)
        return HStack(spacing: 10) {
            Image(systemName: item.key == nil ? "terminal" : "key.fill").foregroundStyle(item.key == nil ? Color.secondary : model.accentColor).frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(profiles.first.map { profiles.count > 1 ? "\($0.name) + \(profiles.count - 1)" : $0.name } ?? item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(profiles.isEmpty ? item.algorithm : "\(item.name) · \(item.algorithm)").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if item.needsAttention { Label("Check key", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange) }
            }
            Spacer(minLength: 6)
            KeyStateLabel(state: item.state).font(.caption)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var emptyState: some View {
        VStack(spacing: 10) {
            if case .unavailable = model.agentStatus, filter == .loaded {
                Text("Agent unavailable").font(.headline)
                Text("Loaded keys can’t be checked.").font(.caption).foregroundStyle(.secondary)
                Button("Retry") { Task { await refresh() } }
            } else if items.isEmpty {
                Image(systemName: "key").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(model.isScanning ? "Looking for keys…" : "No SSH keys found").font(.headline)
                if !model.isScanning { Button("Generate Key…") { sheet = .generate }.buttonStyle(.borderedProminent) }
            } else {
                Text(filter == .loaded ? "No keys are loaded" : "No keys need attention").font(.headline)
                Button("Show All Keys") { filter = .all }
            }
        }.multilineTextAlignment(.center).padding()
    }

    private var agentFooter: some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal").foregroundStyle(.secondary).accessibilityHidden(true)
            switch model.agentStatus {
            case .checking: Text("Checking SSH Agent…")
            case .available: Text("SSH Agent · \(model.agentIdentities.count) loaded")
            case .unavailable: Text("Agent unavailable").foregroundStyle(.orange)
            }
            Spacer()
            Button("Details") { sheet = .agent }.buttonStyle(.link).accessibilityLabel("SSH Agent details")
        }.font(.caption).padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func inspector(_ item: KeyInventoryItem, showsBack: Bool) -> some View {
        ScrollView {
            VStack(spacing: 18) {
                if showsBack {
                    Button { selection = nil } label: { Label("All Keys", systemImage: "chevron.left") }
                        .buttonStyle(.link).keyboardShortcut(.cancelAction).frame(maxWidth: .infinity, alignment: .leading)
                }
                KeyInspectorHeader(item: item)
                agentAccess(item)
                facts(item)
                if let key = item.key { fileActions(key, item: item) } else {
                    Label("Loaded outside SwitchSSH. Manage this identity in the app that added it.", systemImage: "info.circle")
                        .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(24).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }.id(item.id)
    }

    private func agentAccess(_ item: KeyInventoryItem) -> some View {
        GroupBox {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SSH Agent").fontWeight(.semibold)
                    KeyStateLabel(state: item.state)
                    if item.state == .loaded, let expiry = item.fingerprint.flatMap({ model.agentKeyExpirations[$0] }) {
                        Text("Until \(expiry.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                    }
                }.accessibilityElement(children: .combine)
                Spacer()
                if item.state == .unavailable { Button("Retry") { Task { await refresh() } }.disabled(isRefreshing) }
                else if let key = item.key {
                    if item.state == .loaded { Button("Unload…") { unloading = key }.disabled(isUnloading) }
                    else if item.state == .notLoaded { Button("Load…") { sheet = .load(key) } }
                }
            }.padding(8)
        }
    }

    private func facts(_ item: KeyInventoryItem) -> some View {
        let profiles = linkedProfiles(item)
        let repositories = KeyInventory.repositoryNames(for: profiles, assignments: model.store.assignments)
        return GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                if let key = item.key {
                    KeyFact(title: profiles.count > 1 ? "Accounts" : "Account", value: profiles.isEmpty ? "Unassigned" : profiles.map(\.name).joined(separator: ", "))
                    KeyFact(title: "Used by", value: repositories.isEmpty ? "No repositories" : "\(repositories.count) \(repositories.count == 1 ? "repository" : "repositories")", detail: repositories.joined(separator: ", "))
                    KeyFact(title: "File", value: NSString(string: key.privatePath).abbreviatingWithTildeInPath, monospaced: true)
                }
                KeyFact(title: "Fingerprint", value: item.fingerprint ?? "Unavailable", monospaced: true)
            }.padding(8)
        }
    }

    private func fileActions(_ key: SSHKeyRecord, item: KeyInventoryItem) -> some View {
        let publicKeyMissing = item.health?.publicKeyPresent == false
        return VStack(spacing: 10) {
            if item.needsAttention {
                Button { sheet = .health(key) } label: { Text("Review Key Health…").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                if !publicKeyMissing { Button { copyPublicKey(key) } label: { Label("Copy Public Key", systemImage: "doc.on.doc").frame(maxWidth: .infinity) } }
            } else {
                Button { copyPublicKey(key) } label: { Label("Copy Public Key", systemImage: "doc.on.doc").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
            }
            Button { sheet = .settings(key) } label: { Text("Key Settings…").frame(maxWidth: .infinity) }
            if !item.needsAttention { Button("Health & Rotation…") { sheet = .health(key) }.buttonStyle(.link) }
        }.controlSize(.large)
    }

    @ViewBuilder private func sheetContent(_ route: KeySheet) -> some View {
        switch route {
        case .generate: KeyCreatorView()
        case .agent: AgentDetailsSheet(fileCount: model.keys.count)
        case .load(let key): LoadKeySheet(key: key, linkedProfiles: linkedProfiles(key))
        case .settings(let key): KeySettingsSheet(key: key, rotate: { sheet = .rotate(key) }, delete: { sheet = .delete(key) })
        case .health(let key): KeyHealthEditor(key: key)
        case .rotate(let key): KeyRotationView(key: key)
        case .delete(let key): DeleteKeySheet(key: key)
        }
    }

    private func linkedProfiles(_ item: KeyInventoryItem) -> [SSHProfile] { item.key.map(linkedProfiles) ?? [] }
    private func linkedProfiles(_ key: SSHKeyRecord) -> [SSHProfile] { model.store.profiles.filter { KeyInventory.isLinked($0, to: key) } }

    private func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        await model.refreshInventory()
        await model.refreshAgent()
    }

    private func refreshAfterExpiration() async {
        guard let nextExpiration else { return }
        do { try await Task.sleep(for: .seconds(max(0, nextExpiration.timeIntervalSinceNow) + 1)) } catch { return }
        await model.refreshAgent()
    }

    private func unload(_ key: SSHKeyRecord) {
        isUnloading = true
        Task {
            do { try await model.unloadKey(key) } catch { model.errorMessage = error.localizedDescription }
            isUnloading = false
        }
    }

    private func copyPublicKey(_ key: SSHKeyRecord) {
        Task {
            do {
                // Validate first: a failed check must leave the clipboard untouched.
                let line = try await model.keyManagement.validatedPublicKey(for: key)
                guard model.canRevealData else { return }
                NSPasteboard.general.clearContents()
                guard NSPasteboard.general.setString(line, forType: .string) else { throw SSHKeyManagementError.operationFailed("The public key could not be copied.") }
                model.showConfirmation("Public key copied")
            } catch { model.errorMessage = error.localizedDescription }
        }
    }
}

// MARK: - Shared pieces

private func fileName(_ key: SSHKeyRecord) -> String { URL(fileURLWithPath: key.privatePath).lastPathComponent }

private struct KeyStateLabel: View {
    let state: KeyAgentState
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: state.symbol).foregroundStyle(state.tint).accessibilityHidden(true)
            Text(state.title).foregroundStyle(state == .loaded ? .primary : .secondary)
        }.fixedSize()
    }
}

private struct KeyInspectorHeader: View {
    @EnvironmentObject private var model: AppModel
    let item: KeyInventoryItem
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: item.key == nil ? "terminal" : "key.fill").font(.system(size: 30, weight: .medium)).foregroundStyle(model.accentColor)
                .frame(width: 68, height: 68).background(model.accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 17)).accessibilityHidden(true)
            Text(item.name).font(.title2.bold()).multilineTextAlignment(.center).textSelection(.enabled).accessibilityAddTraits(.isHeader)
            Text("\(item.algorithm) · \(item.origin)").foregroundStyle(.secondary)
            if item.key != nil { health }
        }
    }

    @ViewBuilder private var health: some View {
        if let health = item.health {
            if health.issues.isEmpty { Label("Healthy key pair", systemImage: "checkmark.shield").foregroundStyle(.green) }
            ForEach(health.issues, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
        } else {
            Label("Checking key health…", systemImage: "ellipsis.circle").foregroundStyle(.secondary)
        }
    }
}

private struct KeyFact: View {
    let title: String
    let value: String
    var detail = ""
    var monospaced = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(.secondary).frame(width: 88, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(monospaced ? .callout.monospaced() : .body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(3).help(detail) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.accessibilityElement(children: .combine)
    }
}

private struct InlineError: View {
    let message: String?
    var body: some View {
        if let message { Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
    }
}

// MARK: - Sheets

private struct AgentDetailsSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let fileCount: Int
    @State private var isChecking = false

    private var unavailableReason: String? { if case .unavailable(let reason) = model.agentStatus { reason } else { nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(unavailableReason == nil ? (model.agentStatus == .available ? "SSH Agent is available" : "Checking SSH Agent…") : "SSH Agent unavailable").font(.title2.bold())
            Text(unavailableReason == nil
                 ? "Other apps that share this agent can use loaded identities. Unloading a key leaves its file on disk."
                 : "SwitchSSH cannot reach the agent. Key files are still listed, but loaded identities can’t be checked.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    KeyFact(title: "Key files", value: "\(fileCount)")
                    KeyFact(title: "Loaded", value: model.agentStatus == .available ? "\(model.agentIdentities.count)" : "Unknown")
                    if let unavailableReason { KeyFact(title: "Details", value: unavailableReason) }
                }.padding(8)
            }
            HStack {
                Button("Check Again") { isChecking = true; Task { await model.refreshAgent(); isChecking = false } }.disabled(isChecking)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 440)
    }
}

private struct LoadKeySheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let key: SSHKeyRecord
    @State private var lifetime = AgentKeyLifetime.fifteenMinutes
    @State private var useKeychain: Bool
    @State private var passphrase = ""
    /// `nil` until checked, and when the file format is not recognized.
    @State private var isProtected: Bool?
    @State private var isLoading = false
    @State private var failure: String?

    init(key: SSHKeyRecord, linkedProfiles: [SSHProfile]) {
        self.key = key
        _useKeychain = State(initialValue: linkedProfiles.contains(where: \.useKeychain))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Load \(fileName(key))?").font(.title2.bold())
            Text("Other apps that share this agent can also use the key while it is loaded.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker("Keep loaded for", selection: $lifetime) { ForEach(AgentKeyLifetime.allCases) { Text($0.title).tag($0) } }
            if isProtected != false {
                SecureField("Passphrase", text: $passphrase)
                Toggle("Use macOS Keychain", isOn: $useKeychain)
                Text(useKeychain ? "Leave the passphrase blank to use the one saved in Keychain. A new passphrase is saved there." : "The passphrase is used once and is not saved.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Label("This key has no passphrase.", systemImage: "lock.open").foregroundStyle(.secondary)
            }
            InlineError(message: failure)
            HStack {
                if isLoading { ProgressView().controlSize(.small).accessibilityLabel("Loading key") }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).disabled(isLoading)
                Button("Load Key", action: load).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(isLoading || (isProtected == true && passphrase.isEmpty && !useKeychain))
            }
        }
        .padding(24).frame(width: 440)
        .interactiveDismissDisabled(isLoading)
        .task { isProtected = await model.keyManagement.isPassphraseProtected(key) }
        .onReceive(NotificationCenter.default.publisher(for: .switchSSHDidLock)) { _ in passphrase = "" }
        .onDisappear { passphrase = "" }
    }

    private func load() {
        isLoading = true; failure = nil
        let secret = passphrase
        passphrase = ""
        Task {
            do { try await model.loadKey(key, lifetime: lifetime, useKeychain: useKeychain && isProtected != false, passphrase: secret); dismiss() }
            catch { failure = error.localizedDescription }
            isLoading = false
        }
    }
}

private struct KeySettingsSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let key: SSHKeyRecord
    let rotate: () -> Void
    let delete: () -> Void
    @State private var savingProfile: UUID?
    @State private var failure: String?

    private var linkedProfiles: [SSHProfile] { model.store.profiles.filter { KeyInventory.isLinked($0, to: key) } }
    private var isLoaded: Bool { key.fingerprint.map { fingerprint in model.agentIdentities.contains { $0.fingerprint == fingerprint } } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(fileName(key)).font(.title2.bold())
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    KeyFact(title: "Managed by", value: key.ownership == .appManaged ? "SwitchSSH" : "System")
                    KeyFact(title: "Fingerprint", value: key.fingerprint ?? "Unavailable", monospaced: true)
                }.padding(8)
            }
            if linkedProfiles.isEmpty {
                Text("Assign this key to an account to choose how SSH loads it.").foregroundStyle(.secondary)
            } else {
                ScrollView { VStack(spacing: 12) { ForEach(linkedProfiles, content: preferences) } }.frame(maxHeight: 280).fixedSize(horizontal: false, vertical: linkedProfiles.count < 3)
                Text("Applies when SSH connects through a repository assigned to the account.").font(.caption).foregroundStyle(.secondary)
            }
            InlineError(message: failure)
            if key.ownership == .appManaged {
                if isLoaded { Text("Unload this key before rotating it, so the agent does not keep the old one.").font(.caption).foregroundStyle(.secondary) }
            } else {
                Text("SwitchSSH does not rotate or delete system-managed key files.").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if key.ownership == .appManaged {
                    Button("Delete Key…", role: .destructive, action: delete)
                    Button("Rotate Key…", action: rotate).disabled(isLoaded)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 480)
    }

    private func preferences(_ profile: SSHProfile) -> some View {
        GroupBox(profile.name) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Load on first use", isOn: Binding(get: { profile.loadsOnFirstUse }, set: { save(profile, autoLoad: $0, useKeychain: profile.useKeychain) }))
                Toggle("Use macOS Keychain", isOn: Binding(get: { profile.useKeychain }, set: { save(profile, autoLoad: profile.loadsOnFirstUse, useKeychain: $0) }))
            }
            .accessibilityHint("For account \(profile.name)")
            .frame(maxWidth: .infinity, alignment: .leading).padding(8).disabled(savingProfile != nil)
        }
    }

    private func save(_ profile: SSHProfile, autoLoad: Bool, useKeychain: Bool) {
        savingProfile = profile.id; failure = nil
        Task {
            do { try await model.updateKeyPreferences(profileID: profile.id, autoLoad: autoLoad, useKeychain: useKeychain) }
            catch { failure = error.localizedDescription }
            savingProfile = nil
        }
    }
}

private struct DeleteKeySheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let key: SSHKeyRecord
    @State private var acknowledged = false
    @State private var isDeleting = false
    @State private var failure: String?

    var body: some View {
        let profiles = model.store.profiles.filter { KeyInventory.isLinked($0, to: key) }
        let repositories = KeyInventory.repositoryNames(for: profiles, assignments: model.store.assignments)
        VStack(alignment: .leading, spacing: 16) {
            Text("Delete \(fileName(key))?").font(.title2.bold())
            Text("This permanently deletes the private and public key files. Services that trust this key will stop accepting this Mac. To remove it only from the agent, unload it instead.")
                .fixedSize(horizontal: false, vertical: true)
            if !profiles.isEmpty {
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        KeyFact(title: "Accounts", value: profiles.map(\.name).joined(separator: ", "))
                        KeyFact(title: "Repositories", value: repositories.isEmpty ? "None" : "\(repositories.count)", detail: repositories.joined(separator: ", "))
                    }.padding(8)
                }
            }
            if model.agentStatus != .available { Text("The agent can’t be checked. If this key is loaded, it stays usable until the agent stops.").font(.caption).foregroundStyle(.orange) }
            Toggle(profiles.isEmpty ? "I understand this can’t be undone" : "I understand these accounts will lose access", isOn: $acknowledged)
            InlineError(message: failure)
            HStack {
                Spacer()
                Button("Delete Key", role: .destructive, action: delete).disabled(!acknowledged || isDeleting)
                Button("Keep Key") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(isDeleting)
            }
        }.padding(24).frame(width: 460).interactiveDismissDisabled(isDeleting)
            .onExitCommand { if !isDeleting { dismiss() } }
    }

    private func delete() {
        isDeleting = true; failure = nil
        Task {
            defer { isDeleting = false }
            await model.refreshAgent()
            if let fingerprint = key.fingerprint, model.agentIdentities.contains(where: { $0.fingerprint == fingerprint }) {
                // Unloading needs the key file, so it has to happen first.
                do { try await model.unloadKey(key) } catch { failure = error.localizedDescription; return }
            }
            await model.deleteKey(key)
            guard let message = model.errorMessage else { dismiss(); return }
            failure = message
            model.errorMessage = nil
        }
    }
}
