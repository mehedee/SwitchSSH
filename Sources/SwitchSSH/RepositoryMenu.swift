import SwiftUI
import AppKit

struct MenuBarView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var query = ""
    @State private var path: String?
    @State private var recentChange: AuditEvent?
    @State private var failure: String?

    private struct Project: Identifiable {
        let id: String
        let account: String
        var name: String { (id as NSString).lastPathComponent }
    }

    /// Include single repositories without a registered parent folder as well as scan results.
    private var matches: [Project] {
        let profiles = Dictionary(model.store.profiles.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var found: [Project] = []
        var seen = Set<String>()
        func add(_ path: String, accountID: UUID?) {
            guard seen.insert(path).inserted else { return }
            let account = accountID.map { profiles[$0] ?? "Missing account" } ?? "Unassigned"
            if search.isEmpty || path.localizedCaseInsensitiveContains(search) || account.localizedCaseInsensitiveContains(search) {
                found.append(Project(id: path, account: account))
            }
        }
        for assignment in model.store.assignments.sorted(by: { $0.createdAt > $1.createdAt }) {
            add(assignment.repositoryPath, accountID: assignment.profileID)
        }
        for record in model.repositoryRecords { add(record.path, accountID: record.assignedProfileID) }
        return search.isEmpty ? Array(found.prefix(6)) : found
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                if let image = model.menuBarIconImage { Image(nsImage: image).accessibilityHidden(true) }
                Text(model.displayName).font(.headline)
                Spacer()
                if model.canRevealData && model.store.appLock.enabled {
                    Button(action: model.lockNow) { Label("Lock", systemImage: "lock") }.labelStyle(.iconOnly)
                }
            }
            if !model.canRevealData {
                Label(model.isLocked ? "SwitchSSH is locked" : "Opening SwitchSSH…", systemImage: "lock")
                Button("Open SwitchSSH", action: openMain)
            } else if let path {
                RepositorySwitchSheet(path: path, onClose: { self.path = nil }, onApplied: {
                    self.path = nil
                    query = ""
                    recentChange = model.store.auditEvents.first { $0.rollbackAssignment?.repositoryPath == path }
                })
            } else {
                projects
                Divider()
                HStack {
                    Button("Open SwitchSSH", action: openMain)
                    Spacer()
                    Button { Task { await model.refreshInventory(); await model.scanRepositories() } } label: {
                        Label("Refresh Inventory", systemImage: "arrow.clockwise")
                    }.disabled(model.isScanning || model.isScanningRepositories).labelStyle(.iconOnly)
                    if #available(macOS 14.0, *) {
                        SettingsLink { Label("Settings", systemImage: "gearshape") }.labelStyle(.iconOnly)
                    } else {
                        Button { NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) }
                        label: { Label("Settings", systemImage: "gearshape") }.labelStyle(.iconOnly)
                    }
                }
            }
            if path == nil {
                Button("Quit \(model.displayName)") { NSApp.terminate(nil) }.buttonStyle(.plain)
            }
        }
        .padding(16).frame(width: path == nil || !model.canRevealData ? 355 : 405)
        .onChange(of: model.canRevealData) { visible in
            if !visible { query = ""; path = nil; recentChange = nil; failure = nil }
        }
    }

    private var projects: some View {
        let results = matches
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Search repositories or accounts", text: $query)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if let first = results.first { select(first) } }
            if let event = recentChange, model.canUndo(event) {
                HStack {
                    Label("\(event.repositoryName ?? "Repository") now uses \(event.profileName ?? "the selected account").",
                          systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Spacer()
                    Button("Undo") {
                        Task {
                            model.errorMessage = nil
                            await model.rollbackAuditEvent(event)
                            guard model.canRevealData else { return }
                            failure = model.errorMessage
                            recentChange = nil
                        }
                    }
                }
            }
            if let failure { Text(failure).foregroundStyle(.red) }
            Text(query.isEmpty ? "Recent repositories" : "Matching repositories")
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            if results.isEmpty {
                Text("No repositories found").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(results) { project in
                            Button { select(project) } label: {
                                HStack {
                                    Image(systemName: "folder.fill").foregroundStyle(.blue).font(.title3)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(project.name).fontWeight(.medium)
                                        Text(project.id).font(.caption2).foregroundStyle(.secondary).truncationMode(.middle)
                                    }
                                    Spacer()
                                    Text(project.account).font(.caption).foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                }
                                .lineLimit(1).padding(.vertical, 5).padding(.horizontal, 3).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(project.id)
                        }
                    }
                }.frame(height: min(280, CGFloat(results.count) * 47))
            }
        }
    }

    private func select(_ project: Project) {
        guard model.canRevealData else { return }
        failure = nil
        recentChange = nil
        if model.store.profiles.isEmpty {
            model.store.onboarding.projectPath = project.id
            model.restartOnboarding()
            openMain()
        } else { path = project.id }
    }

    private func openMain() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
