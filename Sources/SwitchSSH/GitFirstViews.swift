import SwiftUI
import AppKit

struct RepositoryRootsPanel: View {
    @EnvironmentObject private var model: AppModel
    let roots: [RepositoryRoot]
    let repositoryCount: Int
    let scanDuration: TimeInterval?
    let addRoot: () -> Void
    let removeRoot: (RepositoryRoot) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Project Folders", systemImage: "externaldrive.fill.badge.checkmark").font(.headline)
                Spacer()
                Button(action: addRoot) { Label("Add Folder", systemImage: "plus") }
            }
            Text("\(BrandingService.displayName) searches only these folders and safely skips hidden, dependency, and build directories.").font(.caption).foregroundStyle(.secondary)
            ForEach(roots) { root in
                HStack(spacing: 12) {
                    Image(systemName: "folder.fill").foregroundStyle(model.accentColor)
                    Text(root.path).font(.system(.caption, design: .monospaced)).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Label("Included", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.secondary)
                    Button("Remove", role: .destructive) { removeRoot(root) }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 11))
            }
            if let scanDuration { Label("Last scan: \(repositoryCount) repositories in \(scanDuration.formatted(.number.precision(.fractionLength(2)))) seconds", systemImage: "clock.arrow.circlepath").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(18)
        .background(LinearGradient(colors: [model.accentColor.opacity(0.17), model.accentColor.opacity(0.055), .primary.opacity(0.025)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).stroke(model.accentColor.opacity(0.32), lineWidth: 1.2))
    }
}

struct CloneRepositoryView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var remote = ""
    @State private var destination = ""
    @State private var profileID: UUID?
    @State private var convertHTTPS = true
    @State private var cloning = false
    @State private var failure: String?
    private var preview: String? {
        guard let url = URL(string: remote), let host = url.host, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")); return path.isEmpty ? nil : "git@\(host):\(path.hasSuffix(".git") ? path : path + ".git")"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Clone with Account", systemImage: "square.and.arrow.down").font(.title2.bold())
            TextField("SSH or HTTPS repository URL", text: $remote)
            Picker("Account", selection: $profileID) { Text("Choose an account").tag(UUID?.none); ForEach(model.store.profiles) { Text($0.name).tag(Optional($0.id)) } }
            if let profile = model.store.profiles.first(where: { $0.id == profileID }) {
                GlassCard(title: "Identity Preview", symbol: "person.crop.circle.badge.checkmark") {
                    LabeledContent("SSH host", value: profile.hostAlias)
                    LabeledContent("Private key", value: URL(fileURLWithPath: profile.privateKeyPath).lastPathComponent)
                    if let name = profile.gitIdentity?.name { LabeledContent("Git author", value: name) }
                    if let email = profile.gitIdentity?.email { LabeledContent("Git email", value: email) }
                    if profile.gitIdentity?.signCommits == true { Label("SSH commit signing enabled", systemImage: "signature") }
                }
            }
            HStack { TextField("Destination folder", text: $destination); Button("Choose…") { chooseDestination() } }
            if let preview {
                Toggle("Convert HTTPS URL to SSH", isOn: $convertHTTPS)
                if convertHTTPS {
                    Text(preview).font(.caption.monospaced()).textSelection(.enabled)
                        .lineLimit(2).truncationMode(.middle)
                } else {
                    Label("This account needs an SSH URL. Enable conversion or enter the SSH URL.",
                          systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                }
            }
            if let failure {
                Text(failure).font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            HStack {
                if cloning { ProgressView().controlSize(.small); Text("Cloning and verifying local settings…") }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Clone", action: clone)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(remote.nilIfBlank == nil || destination.nilIfBlank == nil ||
                              profileID == nil || (preview != nil && !convertHTTPS))
            }
        }
        .disabled(cloning || !model.canRevealData).interactiveDismissDisabled(cloning)
        .padding(26).frame(width: 610)
    }

    private func clone() {
        guard !cloning, model.canRevealData, let profileID else { return }
        cloning = true
        failure = nil
        Task {
            await model.cloneRepository(remote: remote, destination: destination,
                                        profileID: profileID, convertHTTPS: convertHTTPS)
            cloning = false
            guard model.canRevealData else { return }
            if let message = model.errorMessage {
                failure = message
                model.errorMessage = nil
            } else {
                dismiss()
            }
        }
    }

    private func chooseDestination() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.prompt = "Choose Parent Folder"
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let raw = remote.split(separator: "/").last.map(String.init)?.replacingOccurrences(of: ".git", with: "") ?? "repository"
        destination = parent.appendingPathComponent(raw).path
    }
}

struct RuleEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var profileID: UUID?
    @State private var root = ""
    @State private var host = ""
    @State private var owner = ""
    @State private var pattern = ""
    @State private var priority = 100
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("New Account Rule", systemImage: "arrow.triangle.branch").font(.title2.bold())
            TextField("Rule name", text: $name)
            Picker("Suggested account", selection: $profileID) { Text("Choose an account").tag(UUID?.none); ForEach(model.store.profiles) { Text($0.name).tag(Optional($0.id)) } }
            TextField("Repository root path prefix (optional)", text: $root)
            TextField("Remote hostname, e.g. github.com (optional)", text: $host)
            TextField("Remote organization/owner (optional)", text: $owner)
            TextField("Repository pattern, e.g. work-* (optional)", text: $pattern)
            Stepper("Priority: \(priority)", value: $priority, in: 0...1_000, step: 10)
            Text("At least one matching condition is required. Equal-priority rules targeting different accounts produce no suggestion.").font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Cancel") { dismiss() }; Button("Save Rule") { guard let profileID else { return }; let rule = ProfileRule(name: name, profileID: profileID, rootPathPrefix: root.nilIfBlank, remoteHostname: host.nilIfBlank, remoteOwner: owner.nilIfBlank, repositoryNamePattern: pattern.nilIfBlank, priority: priority); Task { await model.saveRule(rule); dismiss() } }.buttonStyle(.borderedProminent).disabled(name.isEmpty || profileID == nil || [root, host, owner, pattern].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) }
        }.padding(26).frame(width: 600)
    }
}

struct AuditActivityView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        PageShell(title: "Activity", subtitle: "A local, redacted history of configuration changes", symbol: "clock.arrow.circlepath") { EmptyView() } content: {
            List(model.store.auditEvents) { event in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: symbol(event.action)).foregroundStyle(model.accentColor).frame(width: 24)
                    VStack(alignment: .leading, spacing: 4) { Text(event.summary).font(.headline); HStack { if let repo = event.repositoryName { Text(repo) }; if let profile = event.profileName { Text("• \(profile)") } }.font(.caption).foregroundStyle(.secondary); Text(event.date.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.tertiary) }
                    Spacer(); if model.canUndo(event) { Button("Undo") { Task { await model.rollbackAuditEvent(event) } } }
                }.padding(.vertical, 5)
            }.listStyle(.inset).scrollContentBackground(.hidden).background(.regularMaterial.opacity(0.45), in: RoundedRectangle(cornerRadius: 18)).overlay { if model.store.auditEvents.isEmpty { EmptyState(title: "No activity yet", symbol: "clock", message: "Verified assignments, repairs, agent actions, imports, and trust changes appear here.") } }
        }
    }
    private func symbol(_ action: AuditAction) -> String { switch action { case .assignment, .ruleApplied: "folder.badge.gearshape"; case .repair: "wrench.and.screwdriver.fill"; case .unassignment: "arrow.uturn.backward"; case .clone: "square.and.arrow.down"; case .agentAdd: "plus.circle"; case .agentRemove: "minus.circle"; case .importArchive: "archivebox"; case .trustRemoval: "shield.slash" } }
}

struct ProfileIdentityEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let profile: SSHProfile
    @State private var name: String
    @State private var email: String
    @State private var signingKey: String
    @State private var signCommits: Bool
    @State private var useKeychain: Bool
    init(profile: SSHProfile) {
        self.profile = profile
        _name = State(initialValue: profile.gitIdentity?.name ?? "")
        _email = State(initialValue: profile.gitIdentity?.email ?? "")
        _signingKey = State(initialValue: profile.gitIdentity?.signingKeyPath ?? "")
        _signCommits = State(initialValue: profile.gitIdentity?.signCommits ?? false)
        _useKeychain = State(initialValue: profile.useKeychain)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Git Identity", systemImage: "signature").font(.title2.bold())
            Text("These values are applied repository-locally with the SSH account and restored when the assignment is removed.").font(.caption).foregroundStyle(.secondary)
            TextField("Git author name (optional)", text: $name)
            TextField("Git author email (optional)", text: $email)
            TextField("SSH signing public key path (optional)", text: $signingKey)
            Toggle("Sign commits with SSH", isOn: $signCommits)
                .onChange(of: signCommits) { enabled in
                    if enabled, signingKey.nilIfBlank == nil { signingKey = profile.privateKeyPath + ".pub" }
                }
            Toggle("Use macOS Keychain when loading this key", isOn: $useKeychain)
            HStack { Spacer(); Button("Cancel") { dismiss() }; Button("Save") { let identity = [name, email, signingKey].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } && !signCommits ? nil : GitIdentitySettings(name: name.nilIfBlank, email: email.nilIfBlank, signingKeyPath: signingKey.nilIfBlank, signCommits: signCommits); Task { await model.updateProfileIdentity(profileID: profile.id, identity: identity, useKeychain: useKeychain); dismiss() } }.buttonStyle(.borderedProminent) }
        }.padding(26).frame(width: 560)
    }
}

struct HostTrustView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var pendingRemoval: HostTrustRecord?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Label("Known Host Trust", systemImage: "checkmark.shield.fill").font(.title2.bold()); Spacer(); Button("Done") { dismiss() } }
            Text("\(BrandingService.displayName) never automatically accepts a host key. Removal creates a timestamped backup first.").foregroundStyle(.secondary)
            List(model.hostTrust) { record in
                VStack(alignment: .leading, spacing: 4) { HStack { Text(record.host).font(.headline); Text(record.keyType).foregroundStyle(.secondary); Spacer(); Button("Remove…", role: .destructive) { pendingRemoval = record } }; Text(record.fingerprint).font(.system(.caption, design: .monospaced)); Text(record.filePath).font(.caption2).foregroundStyle(.secondary) }.padding(.vertical, 4)
            }.listStyle(.inset)
        }.padding(24).frame(minWidth: 700, minHeight: 460)
        .confirmationDialog("Remove this known-host entry?", isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } })) { Button("Remove Entry", role: .destructive) { if let record = pendingRemoval { Task { await model.removeTrustRecord(record) }; pendingRemoval = nil } }; Button("Cancel", role: .cancel) { pendingRemoval = nil } } message: { Text(pendingRemoval.map { "Host: \($0.host)\nFingerprint: \($0.fingerprint)\nFile: \($0.filePath)" } ?? "") }
    }
}

private extension String {
    var nilIfBlank: String? { let value = trimmingCharacters(in: .whitespacesAndNewlines); return value.isEmpty ? nil : value }
}
