import SwiftUI
import AppKit

struct SetupJourneyView: View {
    @EnvironmentObject private var model: AppModel
    let onFinish: () -> Void
    @State private var path = ""
    @State private var remote = ""
    @State private var account: UUID?
    @State private var creating = false
    @State private var inspecting = false
    @State private var success = false
    @State private var failure: String?

    private var profile: SSHProfile? { model.store.profiles.first { $0.id == account } }
    private var step: Int { path.isEmpty ? 1 : profile == nil ? 2 : 3 }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if success {
                complete
            } else {
                HStack {
                    Label("Guided Setup · \(step) of 3", systemImage: "wand.and.stars").foregroundStyle(.tint)
                    Spacer()
                    if step != 3 { Button("Not Now") { model.dismissOnboarding() }.keyboardShortcut(.cancelAction) }
                }
                ProgressView(value: Double(step), total: 3).accessibilityLabel("Setup progress")
                if step == 1 {
                    chooseProject
                } else if let profile {
                    RepositoryAssignmentReview(path: path, profile: profile, onCancel: { select(nil) }, onApplied: {
                        model.store.onboarding.projectPath = nil
                        model.store.onboarding.accountID = nil
                        model.store.onboarding.dismissed = true
                        model.schedulePersist()
                        success = true
                        onFinish()
                    })
                } else {
                    chooseAccount
                }
            }
            if let failure { Text(failure).foregroundStyle(.red) }
            if let message = model.errorMessage { Text(message).foregroundStyle(.red).textSelection(.enabled) }
        }
        .padding(26).frame(width: 590)
        .interactiveDismissDisabled()
        .sheet(isPresented: $creating) {
            AccountEditor(suggestedHost: remote) { id in select(id) }
        }
        .task {
            if let saved = model.store.onboarding.projectPath {
                await inspect(saved, resume: true)
            }
        }
    }

    private var chooseProject: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose a repository").font(.title.bold())
            Text("Start with one local Git project. You’ll review the account and Git settings before applying them.").foregroundStyle(.secondary)
            if !model.repositoryRecords.isEmpty {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.repositoryRecords.prefix(6)) { record in
                            Button {
                                Task { await inspect(record.path) }
                            } label: {
                                Label(record.path, systemImage: "folder").lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }.frame(maxHeight: 162)
            }
            HStack {
                if inspecting { ProgressView().controlSize(.small) }
                Spacer()
                Button("Choose Folder…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.allowsMultipleSelection = false
                    guard panel.runModal() == .OK, let url = panel.url, model.canRevealData else { return }
                    Task { await inspect(url.path) }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.disabled(inspecting)
    }

    private func inspect(_ folder: String, resume: Bool = false) async {
        guard !inspecting else { return }
        inspecting = true
        defer { inspecting = false }
        do {
            let project = try await model.repositories.inspect(repositoryPath: folder)
            guard model.canRevealData, model.showingOnboarding else { return }
            if let first = project.remotes.first, first.contains("://"), URL(string: first)?.scheme?.lowercased() != "ssh" {
                failure = "This remote doesn’t use SSH. Choose a project with an SSH remote or use Clone to create an SSH copy."
                return
            }
            remote = project.remotes.first.flatMap(RepositoryService.remoteHost) ?? ""
            path = project.root
            failure = nil
            model.store.onboarding.projectPath = path
            select(resume ? model.store.onboarding.accountID : nil)
        } catch {
            failure = "Couldn’t open this repository. Choose a local Git working folder."
        }
    }

    private func select(_ id: UUID?) {
        account = id
        model.store.onboarding.accountID = id
        model.schedulePersist()
    }

    private var chooseAccount: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose an account").font(.title.bold())
            Text([(path as NSString).lastPathComponent, remote].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(model.store.profiles) { account in
                        Button {
                            select(account.id)
                        } label: {
                            HStack {
                                Image(systemName: "person.crop.circle.fill").font(.largeTitle).foregroundStyle(.tint)
                                VStack(alignment: .leading) {
                                    Text(account.name).bold()
                                    Text("\(account.hostAlias) · \((account.privateKeyPath as NSString).lastPathComponent)").foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                            }.padding(8)
                        }
                    }
                }
            }.frame(height: min(CGFloat(model.store.profiles.count) * 70, 236))
            Button { creating = true } label: { Label("Add Account…", systemImage: "plus") }
                .buttonStyle(.borderedProminent)
            Button("Back") { path = ""; model.store.onboarding.projectPath = nil; select(nil) }
        }
    }

    private var complete: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Local settings verified", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.title2.bold())
            Text("\((path as NSString).lastPathComponent) now uses \(profile?.name ?? "your account"). Remote access is a separate check.")
            if let result = model.connectionTestResult {
                Text(result.summary).textSelection(.enabled)
            }
            HStack {
                Button("Test Connection") {
                    if let binding = model.store.assignments.first(where: { $0.repositoryPath == path }) {
                        Task { await model.testConnection(binding) }
                    }
                }.disabled(model.isTestingConnection)
                Spacer()
                Button("Done") { model.connectionTestResult = nil; model.dismissOnboarding() }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// A direct hostname creates only a scoped account config. The shared SSH config is never edited here.
struct AccountEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var suggestedHost = ""
    var created: (UUID) -> Void = { _ in }
    @State private var host = ""
    @State private var name = ""
    @State private var keyPath = ""
    @State private var author = ""
    @State private var email = ""
    @State private var signing = false
    @State private var createKey = false
    @State private var existing: Set<String> = []
    @State private var saving = false
    @State private var notice: String?
    private var key: SSHKeyRecord? { model.keys.first { $0.privatePath == keyPath } }
    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var duplicate: Bool { model.store.profiles.contains { $0.name.caseInsensitiveCompare(cleanName) == .orderedSame } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add Account").font(.title2.bold())
            Text("Choose an SSH key for this account. Your shared SSH configuration stays unchanged.").foregroundStyle(.secondary)
            Form {
                TextField("Account name", text: $name, prompt: Text("Work or Personal"))
                HStack {
                    TextField("Host or alias", text: $host, prompt: Text("github.com"))
                    Menu("Choose") {
                        ForEach(model.hosts) { h in Button(h.alias) { host = h.alias } }
                        Divider()
                        ForEach(HostPreset.allCases.filter { !$0.hostname.isEmpty }) { preset in
                            Button(preset.rawValue) { host = preset.hostname }
                        }
                    }.fixedSize()
                }
                Picker("SSH key", selection: $keyPath) {
                    Text("Choose a key").tag("")
                    ForEach(model.keys) { k in Text((k.privatePath as NSString).lastPathComponent).tag(k.privatePath) }
                }
                HStack {
                    Button("Generate Key…") { existing = Set(model.keys.map(\.privatePath)); createKey = true }
                    Button("Copy Public Key") { copyKey() }.disabled(key == nil)
                }
                DisclosureGroup("Git author and signing") {
                    TextField("Name", text: $author)
                    TextField("Email", text: $email)
                    Toggle("Sign commits with this SSH key", isOn: $signing)
                }
            }
            if let notice { Text(notice).font(.callout) }
            if let message = model.errorMessage { Text(message).foregroundStyle(.red) }
            if duplicate { Text("This account name is already in use.").foregroundStyle(.orange) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Create Account") { save() }.keyboardShortcut(.defaultAction)
                    .disabled(key == nil || cleanName.isEmpty || host.isEmpty || duplicate)
            }
        }.padding(24).frame(width: 490).disabled(saving)
        .onAppear {
            if host.isEmpty { host = suggestedHost }
            if model.keys.count == 1 { keyPath = model.keys[0].privatePath }
        }
        .sheet(isPresented: $createKey, onDismiss: {
            if let new = model.keys.first(where: { !existing.contains($0.privatePath) }) {
                keyPath = new.privatePath
                notice = "Register the public key with your Git provider before testing access."
            }
        }) { KeyCreatorView() }
    }

    private func copyKey() {
        guard let key else { return }
        Task {
            do {
                let line = try await model.keyManagement.validatedPublicKey(for: key)
                guard model.canRevealData else { return }
                NSPasteboard.general.clearContents()
                notice = NSPasteboard.general.setString(line, forType: .string) ? "Public key copied." : "Clipboard unavailable."
            } catch { notice = error.localizedDescription }
        }
    }

    private func save() {
        guard let key, !saving, model.canRevealData else { return }
        guard host.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil else {
            notice = "Enter a hostname or SSH alias without a username or path."
            return
        }
        let target = model.hosts.first { $0.alias.caseInsensitiveCompare(host) == .orderedSame }
            ?? SSHHostRecord(id: UUID(), alias: host, sourcePath: "", hostname: host, user: "git", port: nil, identityPaths: [], knownHostsPaths: [])
        let identity = GitIdentitySettings(name: author.isEmpty ? nil : author, email: email.isEmpty ? nil : email,
                                           signingKeyPath: signing ? keyPath : nil, signCommits: signing)
        saving = true
        Task {
            defer { saving = false }
            model.errorMessage = nil
            await model.addProfile(name: cleanName, host: target, key: key, gitIdentity: identity)
            if model.canRevealData, model.errorMessage == nil, let account = model.store.profiles.first(where: { $0.name == cleanName }) {
                created(account.id)
                dismiss()
            }
        }
    }
}
