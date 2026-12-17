import SwiftUI

/// Shared by setup, the repository inspector, rule suggestions and the menu bar.
/// Every Apply uses the exact snapshot shown to the user, including external edits.
struct RepositoryAssignmentReview: View {
    @EnvironmentObject private var model: AppModel
    let path: String
    let profile: SSHProfile
    let onCancel: () -> Void
    let onApplied: () -> Void
    var suggestion: ProfileSuggestion? = nil
    var cancelTitle = "Back"
    @State private var review: AssignmentReview?
    @State private var busy = false
    @State private var failure: String?
    @State private var retry = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Use \(profile.name) for \((path as NSString).lastPathComponent)?")
                .font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
            Text(path).font(.caption).foregroundStyle(.secondary)
                .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            if let review {
                ScrollView {
                    AssignmentChanges(review: review, suggestion: suggestion)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(3)
                }.frame(minHeight: 175, idealHeight: 275, maxHeight: 340)
            } else if failure == nil {
                ProgressView("Reading local Git settings…").frame(maxWidth: .infinity, minHeight: 120)
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                Button(cancelTitle, action: onCancel).keyboardShortcut(.cancelAction)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                if failure != nil {
                    Button("Refresh Review") { retry += 1 }
                } else {
                    Button(review?.hasDrift == true ? "Replace & Verify" : "Apply & Verify") { apply() }
                        .buttonStyle(.borderedProminent)
                        .disabled(review?.hostMatches != true || !model.canRevealData)
                }
            }
            .disabled(busy)
        }
        .interactiveDismissDisabled(busy)
        .task(id: retry) {
            guard model.canRevealData else { return }
            review = nil
            failure = nil
            do {
                let fresh = try await model.reviewAssignment(profile: profile, to: path)
                guard !Task.isCancelled, model.canRevealData else { return }
                review = fresh
            } catch { failure = error.localizedDescription }
        }
    }

    private func apply() {
        guard !busy, let review, review.hostMatches, model.canRevealData else { return }
        busy = true
        Task {
            defer { busy = false }
            if await model.applyReview(review, suggestion: suggestion) {
                if model.canRevealData { onApplied() }
            } else {
                failure = model.errorMessage ?? "Could not apply this change. Review the latest settings."
            }
        }
    }
}

struct AssignmentChanges: View {
    @EnvironmentObject private var model: AppModel
    let review: AssignmentReview
    let suggestion: ProfileSuggestion?

    private var currentKey: String {
        guard let command = review.before["core.sshCommand"] else { return "Git default" }
        guard let previous = review.previous, command == previous.assignedCommand,
              let account = model.store.profiles.first(where: { $0.id == previous.profileID })
        else { return "Custom SSH command" }
        return (account.privateKeyPath as NSString).lastPathComponent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let suggestion {
                Label("\(suggestion.ruleName) · \(suggestion.reason)", systemImage: "arrow.triangle.branch")
                    .font(.callout)
            }
            if review.hasDrift {
                Label("Git settings changed outside SwitchSSH. Applying will replace the edits shown below.",
                      systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            if !review.hostMatches {
                Label(review.isHTTPS
                    ? "This remote uses HTTPS. Change the remote to SSH in Git before assigning an account."
                    : "Check all fetch and push URLs. Every remote must use SSH and match \(review.profile.hostAlias) or \(review.profile.hostname). Choose a matching account.",
                      systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else if !review.hasRemote {
                Label("This repository has no remote yet.", systemImage: "info.circle")
            } else if let host = review.remoteHost {
                Label(host, systemImage: "server.rack").foregroundStyle(.secondary)
            }
            GroupBox {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text("Current")
                        Color.clear.frame(width: 14, height: 1)
                        Text("Proposed")
                    }
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    change("SSH key", currentKey, (review.profile.privateKeyPath as NSString).lastPathComponent)
                    setting("Git author", "user.name")
                    setting("Git email", "user.email")
                    setting("Commit signing", "commit.gpgsign")
                    if review.before["user.signingkey"] != nil || review.after["user.signingkey"] != nil {
                        setting("Signing key", "user.signingkey")
                    }
                    if review.before["gpg.format"] != nil || review.after["gpg.format"] != nil {
                        setting("Signature format", "gpg.format")
                    }
                }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
            }
            Label("Changes only local Git settings for this repository. Remote access is tested separately.",
                  systemImage: "checkmark.shield").font(.caption).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func setting(_ label: String, _ key: String) -> some View {
        change(label, review.before[key] ?? "Git default", review.after[key] ?? "Git default")
    }

    @ViewBuilder private func change(_ label: String, _ before: String, _ after: String) -> some View {
        GridRow {
            Text(label).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                .gridCellColumns(3)
        }
        GridRow(alignment: .top) {
            Text(before).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "arrow.right").font(.caption).accessibilityLabel("Changes to")
            Text(after).fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
        }
        .textSelection(.enabled)
    }
}

/// Uses the same chooser and review inline in a menu or presented as a window sheet.
struct RepositorySwitchSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let path: String
    private let suggestion: ProfileSuggestion?
    private let onClose: (() -> Void)?
    private let onApplied: (() -> Void)?
    private let preselected: Bool
    @State private var selected: SSHProfile?

    init(path: String, initialProfile: SSHProfile? = nil, suggestion: ProfileSuggestion? = nil,
         onClose: (() -> Void)? = nil, onApplied: (() -> Void)? = nil) {
        self.path = path
        self.suggestion = suggestion
        self.onClose = onClose
        self.onApplied = onApplied
        preselected = initialProfile != nil
        _selected = State(initialValue: initialProfile)
    }

    private var currentID: UUID? {
        model.store.assignments.first { $0.repositoryPath == path }?.profileID
    }

    var body: some View {
        Group {
            if !model.canRevealData {
                Label("Locked", systemImage: "lock")
            } else if let selected {
                RepositoryAssignmentReview(path: path, profile: selected, onCancel: {
                    if preselected { close() } else { self.selected = nil }
                }, onApplied: {
                    if let onApplied { onApplied() } else { dismiss() }
                }, suggestion: suggestion, cancelTitle: preselected ? "Cancel" : "Back")
            } else {
                chooser
            }
        }
        .padding(onClose == nil ? 24 : 4)
        .frame(width: onClose == nil ? 540 : nil)
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose an account").font(.title2.bold())
            Text(path).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
            if model.store.profiles.isEmpty {
                Text("Add an account in SwitchSSH first.").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(model.store.profiles) { account in
                            Button { selected = account } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "person.crop.circle.fill").font(.title).foregroundStyle(.tint)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(account.name).font(.headline)
                                        Text(account.gitIdentity?.email ?? account.hostAlias)
                                        Text((account.privateKeyPath as NSString).lastPathComponent)
                                            .font(.caption.monospaced())
                                    }
                                    .lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    if currentID == account.id {
                                        Label("Current", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                                    }
                                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                                }
                                .padding(10).background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.padding(3)
                }
                .frame(height: min(320, CGFloat(model.store.profiles.count) * 88))
            }
            HStack { Spacer(); Button("Cancel", action: close).keyboardShortcut(.cancelAction) }
        }
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }
}

