import SwiftUI
import AppKit

/// Lives with the main window, so navigating to a key or account preserves the selection.
@MainActor
final class RepositoryWorkspaceState: ObservableObject {
    @Published var query = ""
    @Published var selection: String?
    @Published var filter = RepositoryFilter.all
    @Published var order = RepositoryOrder.name
}

enum RepositoryFilter: String, CaseIterable {
    case all = "All", attention = "Needs attention", assigned = "Assigned", unassigned = "Unassigned"

    func accepts(_ record: RepositoryRecord) -> Bool {
        switch self {
        case .all: true
        case .attention: record.health != .healthy
        case .assigned: record.assignedProfileID != nil
        case .unassigned: record.assignedProfileID == nil
        }
    }
}

enum RepositoryOrder: String, CaseIterable {
    case name = "Name", owner = "Owner", path = "Path"
}

private struct RepoSheet: Identifiable {
    enum Action {
        case folders, clone, stale, suggestions, repairs
        case account(String, SSHProfile?, ProfileSuggestion?)
    }
    let action: Action
    let id = UUID()
}

struct RepositoryIntelligenceView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var state: RepositoryWorkspaceState
    @State private var sheet: RepoSheet?
    @State private var removing: RepositoryAssignment?
    @State private var confirmTests = false
    @FocusState private var searchFocused: Bool
    @State private var visible: [RepositoryRecord] = []
    @State private var accounts = [UUID: SSHProfile]()

    private var selected: RepositoryRecord? {
        visible.first { $0.path == state.selection } ?? visible.first
    }

    var body: some View {
        HStack(spacing: 0) {
            browser.frame(minWidth: 335, maxWidth: .infinity, maxHeight: .infinity)
            if let selected {
                Divider()
                RepositoryInspector(record: selected, account: selected.assignedProfileID.flatMap { accounts[$0] },
                                    choose: { path, account, suggestion in
                    sheet = RepoSheet(action: .account(path, account, suggestion))
                }, remove: { removing = $0 })
                .id(selected.path)
                .frame(minWidth: 290, idealWidth: 328, maxWidth: 366, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                TextField("Search repositories", text: $state.query)
                    .textFieldStyle(.roundedBorder).frame(minWidth: 120, idealWidth: 200, maxWidth: 280)
                    .focused($searchFocused).accessibilityLabel("Search repositories")
                Button { searchFocused = true } label: { Image(systemName: "magnifyingglass") }
                    .keyboardShortcut("k", modifiers: .command).help("Search repositories (⌘K)")
                addMenu
                actionsMenu
            }
        }
        .onAppear { rebuild() }
        .task { if model.canRevealData { await model.ensureRepositoriesLoaded() } }
        .onChange(of: model.repositoryRecords) { _ in rebuild() }
        .onChange(of: model.store.profiles) { _ in rebuild() }
        .onChange(of: state.query) { _ in rebuild() }
        .onChange(of: state.filter) { _ in rebuild() }
        .onChange(of: state.order) { _ in rebuild() }
        .sheet(item: $sheet) { route in presentation(route.action) }
        .sheet(item: Binding(get: { model.showingOnboarding ? nil : model.connectionTestResult }, set: { model.connectionTestResult = $0 })) { ConnectionTestResultView(result: $0) }
        .confirmationDialog("Restore the repository’s original Git settings?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { assignment in
            Button("Restore & Unassign", role: .destructive) { Task { await model.unassign(assignment) } }
            Button("Cancel", role: .cancel) {}
        } message: { assignment in
            Text("\(assignment.repositoryPath)\nIf the settings have changed, the original values will not be restored.")
        }
        .confirmationDialog("Test access to all assigned repositories?", isPresented: $confirmTests) {
            Button("Test Access") { Task { await model.testAllAssignments() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Git will contact each configured origin to read its remote branches.") }
    }

    private var browser: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Show repositories", selection: $state.filter) {
                    ForEach(RepositoryFilter.allCases, id: \.self) { filter in Text(filter.rawValue).tag(filter) }
                }
                .labelsHidden().frame(maxWidth: 172)
                Text("\(visible.count) of \(model.repositoryRecords.count)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if model.isScanningRepositories { ProgressView().controlSize(.small).accessibilityLabel("Scanning repositories") }
                else {
                    Button { Task { await model.scanRepositories() } } label: { Image(systemName: "arrow.clockwise") }
                        .keyboardShortcut("r").help("Refresh repositories").accessibilityLabel("Refresh repositories")
                }
            }.padding(.horizontal, 16).padding(.vertical, 12)
            if visible.isEmpty {
                emptyView
            } else {
                List(visible, selection: $state.selection) { record in
                    RepositoryRow(record: record, account: record.assignedProfileID.flatMap { accounts[$0] })
                        .tag(record.path)
                }.listStyle(.inset).scrollContentBackground(.hidden)
            }
            Divider()
            HStack {
                Button { sheet = RepoSheet(action: .folders) } label: {
                    Label("Project Folders", systemImage: "folder")
                }.buttonStyle(.plain)
                Spacer()
                Picker("Sort by", selection: $state.order) {
                    ForEach(RepositoryOrder.allCases, id: \.self) { order in Text(order.rawValue).tag(order) }
                }.labelsHidden().frame(width: 100)
            }.padding(.horizontal, 16).padding(.vertical, 8).font(.callout)
        }
    }

    @ViewBuilder private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder.badge.plus").font(.system(size: 46)).foregroundStyle(.tint)
            if !model.repositoryRecords.isEmpty {
                Text("No matching projects").font(.title3.bold())
                Button("Show All") { state.query = ""; state.filter = .all }
            } else if model.isScanningRepositories {
                Text("Looking for Git repositories…")
            } else {
                Text("Choose a Git project").font(.title2.bold())
                Text("Set up one repository or choose a folder to discover projects.").foregroundStyle(.secondary)
                Button("Open Repository…") { openProject() }.buttonStyle(.borderedProminent)
                Button("Scan a Folder…") { chooseFolder() }
            }
        }.multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var addMenu: some View {
        Menu {
            Button("Open Repository…") { openProject() }
            Button("Scan a Folder…") { chooseFolder() }
            Button("Clone with Account…") { sheet = RepoSheet(action: .clone) }.disabled(accounts.isEmpty)
        } label: { Label("Add", systemImage: "plus") }
    }

    private var actionsMenu: some View {
        Menu {
            Button("Manage Project Folders…") { sheet = RepoSheet(action: .folders) }
            Divider()
            Button("Review Suggestions…") { sheet = RepoSheet(action: .suggestions) }
                .disabled(model.profileSuggestions.isEmpty)
            Button("Review Repairs…") { sheet = RepoSheet(action: .repairs) }
                .disabled(!model.repositoryRecords.contains { $0.health == .drifted })
            Button("Test All Assigned Repositories…") { confirmTests = true }
                .disabled(model.isTestingConnection || model.store.assignments.isEmpty)
            Button("Review Missing Repositories…") { sheet = RepoSheet(action: .stale) }
                .disabled(model.store.assignments.isEmpty)
        } label: { Label("Repository actions", systemImage: "ellipsis.circle") }
    }

    @ViewBuilder private func presentation(_ action: RepoSheet.Action) -> some View {
        switch action {
        case .folders:
            VStack(spacing: 18) {
                ScrollView {
                    RepositoryRootsPanel(roots: model.store.repositoryRoots, repositoryCount: model.repositoryRecords.count,
                                         scanDuration: model.lastRepositoryScanDuration, addRoot: chooseFolder) { root in
                        Task { await model.removeRepositoryRoot(root) }
                    }
                }
                Text("Removing a folder stops discovery. Existing account assignments remain in place.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Done") { sheet = nil }.keyboardShortcut(.cancelAction)
            }.padding(24).frame(width: 570, height: 410)
        case .clone: CloneRepositoryView()
        case .account(let path, let profile, let suggestion):
            RepositorySwitchSheet(path: path, initialProfile: profile, suggestion: suggestion, onApplied: {
                sheet = nil
                state.query = ""
                state.filter = .all
                state.selection = path
                model.showConfirmation("Local Git settings verified")
            })
        case .stale: MissingRepositoryReview()
        case .suggestions: BatchReview(repair: false)
        case .repairs: BatchReview(repair: true)
        }
    }

    private func openProject() {
        guard !model.store.profiles.isEmpty else { model.restartOnboarding(); return }
        guard let path = folder(prompt: "Open Repository") else { return }
        Task {
            do {
                let inspection = try await model.repositories.inspect(repositoryPath: path)
                guard model.canRevealData else { return }
                sheet = RepoSheet(action: .account(inspection.root, nil, nil))
            } catch { model.errorMessage = "Choose a folder inside a Git repository." }
        }
    }

    private func chooseFolder() {
        guard let path = folder(prompt: "Scan Folder") else { return }
        Task { await model.addRepositoryRoot(path) }
    }

    private func folder(prompt: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = prompt
        guard panel.runModal() == .OK, model.canRevealData else { return nil }
        return panel.url?.path
    }

    /// Filtering and sorting run only when the input changes, never while drawing rows.
    private func rebuild() {
        accounts = Dictionary(model.store.profiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let query = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = model.repositoryRecords.filter { record in
            guard state.filter.accepts(record) else { return false }
            let name = record.assignedProfileID.flatMap { accounts[$0]?.name } ?? ""
            return query.isEmpty || [record.path, record.remoteOwner ?? "", record.remoteHost ?? "", name]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
        visible = filtered.sorted { left, right in
            let lhs = left.sortKey(state.order)
            let rhs = right.sortKey(state.order)
            return lhs == rhs ? left.path < right.path : lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        if !visible.contains(where: { $0.path == state.selection }) { state.selection = visible.first?.id }
    }
}

private extension RepositoryRecord {
    var displayName: String { (path as NSString).lastPathComponent }
    func sortKey(_ order: RepositoryOrder) -> String {
        switch order {
        case .owner: remoteOwner ?? remoteHost ?? ""
        case .path: path
        case .name: displayName
        }
    }
}

private struct RepositoryRow: View {
    let record: RepositoryRecord
    let account: SSHProfile?
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill").font(.title).foregroundStyle(.blue.gradient).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(record.displayName).font(.headline)
                Text(record.remoteOwner ?? record.remoteHost ?? "Local repository")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if record.health == .healthy {
                Label(account?.name ?? "Assigned", systemImage: "person.crop.circle")
                    .font(.callout).layoutPriority(-1)
            } else if record.health == .unassigned {
                Label("Assign", systemImage: "plus").font(.callout)
            } else {
                Label("Review", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
            }
        }
        .lineLimit(1).padding(.vertical, 10).contentShape(Rectangle()).help(record.path)
        .accessibilityElement(children: .combine)
    }
}

private struct RepositoryInspector: View {
    @EnvironmentObject private var model: AppModel
    let record: RepositoryRecord
    let account: SSHProfile?
    let choose: (String, SSHProfile?, ProfileSuggestion?) -> Void
    let remove: (RepositoryAssignment) -> Void

    private var assignment: RepositoryAssignment? {
        model.store.assignments.first { $0.repositoryPath == record.path }
    }

    private var undoable: AuditEvent? {
        guard let event = model.store.auditEvents.first(where: { $0.rollbackAssignment?.repositoryPath == record.path })
        else { return nil }
        return model.canUndo(event) ? event : nil
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "folder.fill").font(.system(size: 56))
                    .symbolRenderingMode(.hierarchical).foregroundStyle(.blue).accessibilityHidden(true)
                VStack(spacing: 5) {
                    Text(record.displayName).font(.title2.bold())
                    Text(record.path).font(.caption).foregroundStyle(.secondary)
                        .textSelection(.enabled).lineLimit(2).truncationMode(.middle).help(record.path)
                    if record.health == .healthy {
                        Label("Local settings verified", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Label(record.health.title, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(record.healthDetail).font(.callout).foregroundStyle(.secondary)
                    }
                }.multilineTextAlignment(.center)
                accountPicker
                VStack(spacing: 10) {
                    LabeledContent("Host", value: record.remoteHost ?? "No remote")
                    LabeledContent("SSH key", value: account.map { ($0.privateKeyPath as NSString).lastPathComponent } ?? "Git default")
                    LabeledContent("Git author", value: record.gitUserEmail ?? record.gitUserName ?? "Git default")
                    LabeledContent("Signing", value: assignment?.appliedGitConfiguration?["commit.gpgsign"] ?? "Git default")
                }.font(.callout).textSelection(.enabled)
                if let suggestion = model.profileSuggestions.first(where: { $0.repositoryPath == record.path }),
                   let recommended = model.store.profiles.first(where: { $0.id == suggestion.profileID }) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(suggestion.reason).font(.callout)
                        Button("Review \(recommended.name)…") { choose(record.path, recommended, suggestion) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                controls
                if let event = undoable {
                    Button("Undo Last Change") { Task { await model.rollbackAuditEvent(event) } }
                        .buttonStyle(.link)
                }
            }.padding(20)
        }
    }

    private var accountPicker: some View {
        Button(action: openAccounts) {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle.fill").font(.title).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account?.name ?? "Choose an account").font(.headline)
                    Text(account?.gitIdentity?.email ?? account?.hostAlias ?? "View available SSH keys")
                        .font(.caption).foregroundStyle(.secondary)
                }.lineLimit(1).truncationMode(.middle)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").foregroundStyle(.secondary)
            }.padding(12).background(.background, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("Review an account change for this repository")
    }

    @ViewBuilder private var controls: some View {
        if record.health == .drifted, let account {
            Button { choose(record.path, account, nil) } label: {
                Label("Review Changes…", systemImage: "arrow.triangle.2.circlepath").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large)
        } else if let assignment, record.health == .healthy {
            Button { Task { await model.testConnection(assignment) } } label: {
                Label(model.isTestingConnection ? "Testing…" : "Test Connection", systemImage: "waveform.path.ecg")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(model.isTestingConnection || record.primaryRemote == nil)
            Button("Switch Account…", action: openAccounts).buttonStyle(.link)
        } else {
            Button(account == nil ? "Assign Account…" : "Switch Account…", action: openAccounts)
                .buttonStyle(.borderedProminent)
        }
        if let assignment {
            Button("Unassign…") { remove(assignment) }.buttonStyle(.link)
        }
    }

    private func openAccounts() {
        if model.store.profiles.isEmpty {
            model.store.onboarding.projectPath = record.path
            model.restartOnboarding()
        } else { choose(record.path, nil, nil) }
    }
}
