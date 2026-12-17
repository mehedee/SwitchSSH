import SwiftUI

struct RulesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var editing = false
    @State private var reviewing = false
    @State private var deleting: ProfileRule?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Rules suggest accounts for unassigned repositories. You review every change.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Review \(model.profileSuggestions.count) Suggestions…") { reviewing = true }
                    .disabled(model.profileSuggestions.isEmpty)
            }.padding(.horizontal, 18).padding(.top, 16)
            if model.store.profileRules.isEmpty {
                EmptyState(title: "No rules yet", symbol: "arrow.triangle.branch",
                           message: model.store.profiles.isEmpty ? "Create an account first." : "Match by folder, host, owner or project name.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.store.profileRules.sorted { $0.priority > $1.priority }) { rule in
                    HStack(spacing: 14) {
                        Image(systemName: "arrow.triangle.branch").foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(rule.name).font(.headline)
                            Text(criteria(rule)).foregroundStyle(.secondary)
                            Text("Priority \(rule.priority)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(model.store.profiles.first(where: { $0.id == rule.profileID })?.name ?? "Missing account")
                        Toggle("Enable \(rule.name)", isOn: Binding(get: { rule.enabled }, set: { enabled in
                            var updated = rule
                            updated.enabled = enabled
                            Task { await model.saveRule(updated) }
                        })).toggleStyle(.switch).labelsHidden()
                        Button(role: .destructive) { deleting = rule } label: { Image(systemName: "trash") }
                            .accessibilityLabel("Delete \(rule.name)")
                    }.padding(.vertical, 8)
                }.listStyle(.inset)
            }
        }
        .toolbar {
            Button { editing = true } label: { Label("New Rule", systemImage: "plus") }.disabled(model.store.profiles.isEmpty)
        }
        .sheet(isPresented: $editing) { RuleEditorView() }
        .sheet(isPresented: $reviewing) { BatchReview(repair: false) }
        .confirmationDialog("Delete this rule?", isPresented: Binding(get: { deleting != nil },
            set: { if !$0 { deleting = nil } }), presenting: deleting) { rule in
            Button("Delete \(rule.name)", role: .destructive) { Task { await model.deleteRule(rule) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Existing account assignments stay in place.") }
    }

    private func criteria(_ rule: ProfileRule) -> String {
        [rule.rootPathPrefix, rule.remoteHostname, rule.remoteOwner, rule.repositoryNamePattern]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

struct MissingRepositoryReview: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var missing: [RepositoryAssignment]?
    @State private var removing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Missing repositories").font(.title2.bold())
            Text("Reconnect external drives first. Removing a mapping only forgets the assignment in SwitchSSH.")
                .foregroundStyle(.secondary)
            if let missing {
                if missing.isEmpty { Text("All assigned folders are available.") }
                else { List(missing) { Text($0.repositoryPath).textSelection(.enabled) }.frame(height: 200) }
            } else { ProgressView() }
            HStack {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if let missing, !missing.isEmpty {
                    Button("Remove \(missing.count) Mappings", role: .destructive) {
                        removing = true
                        Task {
                            await model.removeStaleMappings(reviewedIDs: Set(missing.map(\.id)))
                            dismiss()
                        }
                    }
                }
            }.disabled(removing)
        }
        .padding(24).frame(width: 500).interactiveDismissDisabled(removing)
        .task {
            let assignments = model.store.assignments
            missing = await Task.detached {
                assignments.filter { !FileManager.default.fileExists(atPath: $0.repositoryPath) }
            }.value
        }
    }
}

/// Show the same before/after diff as a single switch. The model rechecks each
/// snapshot, and a partial batch reports its actual result before one rescan.
struct BatchReview: View {
    private struct Entry: Identifiable {
        let id: String
        let suggestion: ProfileSuggestion?
        let review: AssignmentReview?
        let error: String?
    }

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let repair: Bool
    @State private var entries: [Entry] = []
    @State private var selected = Set<String>()
    @State private var preparing = true
    @State private var applying = false
    @State private var outcomes: [String: String] = [:]
    @State private var summary: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(repair ? "Review repairs" : "Review suggestions").font(.title2.bold())
            if preparing { ProgressView("Reading local Git settings…") }
            else if entries.isEmpty { Text("No matching repositories remain.") }
            else {
                if let summary { Text(summary).font(.headline) }
                else { Text("Select each project to approve its changes. Local settings will be checked again before writing.").foregroundStyle(.secondary) }
                List(entries) { entry in
                    VStack(alignment: .leading, spacing: 7) {
                        Text(entry.id).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        if let result = outcomes[entry.id] { Text(result) }
                        else if let review = entry.review {
                            Toggle("Use \(review.profile.name)", isOn: Binding(get: { selected.contains(entry.id) }, set: { enabled in
                                if enabled { selected.insert(entry.id) } else { selected.remove(entry.id) }
                            })).disabled(!review.hostMatches || applying || summary != nil)
                            AssignmentChanges(review: review, suggestion: entry.suggestion)
                        } else if let error = entry.error { Text(error).foregroundStyle(.orange) }
                    }.padding(.vertical, 10)
                }
            }
            HStack {
                Button(summary == nil ? "Cancel" : "Done") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if applying { ProgressView().controlSize(.small) }
                else if summary == nil && !entries.isEmpty {
                    Button("Apply & Verify \(selected.count)") { apply() }.buttonStyle(.borderedProminent)
                        .disabled(selected.isEmpty || preparing || !model.canRevealData)
                }
            }.disabled(applying)
        }
        .padding(24).frame(width: 600, height: 520).interactiveDismissDisabled(applying)
        .task { await prepare() }
    }

    private func prepare() async {
        var plans: [(String, UUID?, ProfileSuggestion?)] = []
        if repair {
            for record in model.repositoryRecords where record.health == .drifted {
                plans.append((record.path, record.assignedProfileID, nil))
            }
        } else {
            for suggestion in model.profileSuggestions {
                plans.append((suggestion.repositoryPath, suggestion.profileID, suggestion))
            }
        }
        var pending: [Entry] = []
        for (path, id, suggestion) in plans {
            guard !Task.isCancelled, model.canRevealData else { return }
            do {
                guard let profile = model.store.profiles.first(where: { $0.id == id }) else { throw RepositoryChangeError.stale }
                let review = try await model.reviewAssignment(profile: profile, to: path)
                guard repair ? review.hasDrift && review.previous?.profileID == id : review.previous == nil else {
                    throw RepositoryChangeError.stale
                }
                pending.append(Entry(id: path, suggestion: suggestion, review: review, error: nil))
            } catch { pending.append(Entry(id: path, suggestion: suggestion, review: nil, error: error.localizedDescription)) }
        }
        entries = pending
        preparing = false
    }

    private func apply() {
        guard !applying, model.canRevealData else { return }
        applying = true
        Task {
            var verified = 0
            for entry in entries {
                guard model.canRevealData else { break }
                guard selected.contains(entry.id), let review = entry.review else {
                    outcomes[entry.id] = entry.error ?? "Skipped"
                    continue
                }
                if await model.applyReview(review, suggestion: entry.suggestion, rescan: false) {
                    verified += 1
                    outcomes[entry.id] = "Verified locally"
                } else {
                    outcomes[entry.id] = model.errorMessage ?? "Could not verify changes."
                    model.errorMessage = nil
                }
            }
            summary = "Verified \(verified) of \(selected.count) selected repositories"
            await model.scanRepositories()
            applying = false
        }
    }
}
