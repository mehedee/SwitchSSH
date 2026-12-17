import SwiftUI
import AppKit

enum SwitchSSHSection: String, CaseIterable, Identifiable {
    case repositories = "Repositories", profiles = "Accounts", activity = "Activity"
    case keys = "SSH Keys", hosts = "Hosts", rules = "Rules", diagnostics = "Diagnostics", help = "Help"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .repositories: "folder"
        case .profiles: "person.2"
        case .activity: "clock.arrow.circlepath"
        case .keys: "key"
        case .hosts: "server.rack"
        case .rules: "arrow.triangle.branch"
        case .diagnostics: "waveform.path.ecg"
        case .help: "questionmark.circle"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var repositoryState = RepositoryWorkspaceState()
    @State private var section: SwitchSSHSection? = .repositories

    var body: some View {
        Group {
            if model.canRevealData {
                workspace
            } else if model.isLocked {
                AppLockView()
            } else {
                ProgressView("Opening SwitchSSH…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .tint(model.accentColor)
        .font(.system(size: model.store.fontSize))
        .onChange(of: model.store.premiumUnlocked) { _ in model.applyRuntimeBranding() }
        .onAppear { if let page = model.destination { section = page; model.destination = nil } }
        .onChange(of: model.destination) { route in
            guard let route, model.canRevealData else { return }
            section = route
            model.destination = nil
        }
        .alert(model.displayName, isPresented: Binding(get: { model.errorMessage != nil && !model.showingOnboarding }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.isLocked ? "Unlock failed. Please try again." : model.errorMessage ?? "") }
    }

    private var workspace: some View {
        NavigationSplitView {
            List(selection: $section) {
                HStack(spacing: 10) {
                    Image(nsImage: model.selectedIconImage ?? NSApp.applicationIconImage)
                        .resizable().scaledToFit().frame(width: 32, height: 32)
                    Text(model.displayName).font(.title3.bold())
                }.padding(.vertical, 12)
                links([.repositories, .profiles, .activity])
                Section("Tools") { links([.keys, .hosts, .rules, .diagnostics]) }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 14) {
                    Divider()
                    if #available(macOS 14, *) {
                        SettingsLink { Label("Settings", systemImage: "gearshape") }
                    } else {
                        Button { NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) }
                        label: { Label("Settings", systemImage: "gearshape") }
                    }
                    if model.store.appLock.enabled {
                        Button(action: model.lockNow) { Label("Lock SwitchSSH", systemImage: "lock") }
                    }
                    Button { section = .help } label: { Label("Help", systemImage: "questionmark.circle") }
                }.buttonStyle(.plain).padding(.horizontal, 18).padding(.bottom, 18)
            }
            .navigationSplitViewColumnWidth(min: 176, ideal: 210, max: 265)
        } detail: {
            detail
                .navigationTitle((section ?? .repositories).rawValue)
                .background { WorkspaceMaterial() }
                .toolbar {
                    ToolbarItem(placement: .automatic) {
                        Button { model.restartOnboarding() } label: { Label("Guided Setup", systemImage: "wand.and.stars") }
                            .help("Connect a repository in three steps")
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .overlay(alignment: .bottom) {
            if let message = model.successMessage {
                SuccessToast(message: message).padding(.bottom, 18).allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.successMessage)
        .sheet(item: $model.recoveryCandidate) { candidate in RecoveryReviewView(candidate: candidate) }
        .sheet(item: $model.assignmentConfirmation) { confirmation in AssignmentConfirmationView(confirmation: confirmation) }
        .sheet(isPresented: $model.showingOnboarding) { SetupJourneyView { section = .repositories } }
    }

    private func links(_ items: [SwitchSSHSection]) -> some View {
        ForEach(items) { item in
            Label(item.rawValue, systemImage: item.symbol).padding(.vertical, 4).tag(item)
        }
    }

    @ViewBuilder private var detail: some View {
        switch section ?? .repositories {
        case .repositories: RepositoryIntelligenceView(state: repositoryState)
        case .keys: UnifiedKeysView()
        case .hosts: HostListView()
        case .profiles: ProfileListView()
        case .rules: RulesView()
        case .activity: AuditActivityView()
        case .diagnostics: DiagnosticsView()
        case .help: HelpCenterView()
        }
    }
}

/// The system owns scrolling and transitions. Optional decoration has one low-rate clock only while visible.
struct WorkspaceMaterial: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.controlActiveState) private var active
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            let palette = model.palette(for: scheme)
            if reduceTransparency || model.store.materialStyle == .solid {
                Color(nsColor: .windowBackgroundColor)
            } else {
                palette.surface
                if model.store.materialStyle != .native {
                    Rectangle().fill(model.store.materialStyle == .clearGlass ? Material.thin : .regular)
                    if model.store.materialStyle == .tintedGlass {
                        model.accentColor.opacity(model.store.glassIntensity * 0.18)
                    }
                }
                if model.store.ambientMotionEnabled && !reduceMotion && active == .key && model.canRevealData {
                    TimelineView(.animation(minimumInterval: 1.0 / 15)) { context in
                        let phase = context.date.timeIntervalSinceReferenceDate / 4
                        let style = model.store.ambientAnimation
                        Image(systemName: style == .orbitRings ? "circle.hexagongrid" : style == .auroraWave ? "waveform.path" : "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 240, weight: .thin)).foregroundStyle(model.accentColor.opacity(0.065))
                            .offset(x: 190 * cos(phase), y: 90 * sin(phase))
                    }.accessibilityHidden(true)
                }
            }
        }.clipped().ignoresSafeArea().allowsHitTesting(false)
    }
}

struct AppLockView: View {
    @EnvironmentObject private var model: AppModel
    @State private var passcode = ""
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "lock.shield.fill").font(.system(size: 52)).foregroundStyle(model.accentColor)
                Text("\(model.displayName) Locked").font(.largeTitle.bold())
                Text("Unlock to view accounts, repositories and SSH keys.").foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                if model.isBiometricAuthenticating { ProgressView("Waiting for Touch ID…") }
                else { Button { Task { await model.unlockWithTouchID() } } label: { Label("Try Touch ID Again", systemImage: "touchid") }.buttonStyle(.borderedProminent) }
                HStack { SecureField("Recovery passcode", text: $passcode).frame(width: 230); Button("Unlock") { model.unlock(passcode: passcode); passcode = "" } }.onSubmit { model.unlock(passcode: passcode); passcode = "" }
            }.padding(40).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        }.task(id: model.biometricFocusGeneration) { await model.requestAutomaticTouchID() }
    }
}

struct PageShell<Actions: View, Content: View>: View {
    let title: String; let subtitle: String; let symbol: String
    @ViewBuilder let actions: Actions
    @ViewBuilder let content: Content
    var body: some View {
        GeometryReader { geometry in
            let padding: CGFloat = geometry.size.width < 620 ? 16 : geometry.size.width < 900 ? 20 : 28
            VStack(spacing: 18) {
                HStack { Text(subtitle).foregroundStyle(.secondary).lineLimit(2); Spacer(); actions }
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, padding).padding(.top, padding).padding(.bottom, max(16, padding - 6))
            .frame(maxWidth: 1240, maxHeight: .infinity, alignment: .top)
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }
}

struct SuccessToast: View {
    let message: String
    var body: some View { Label(message, systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.primary).padding(.horizontal, 16).padding(.vertical, 10).background(.regularMaterial, in: Capsule()).overlay(Capsule().stroke(Color.green.opacity(0.35))) }
}

struct GlassCard<Content: View>: View {
    let title: String; let symbol: String; @ViewBuilder let content: Content
    var body: some View { VStack(alignment: .leading, spacing: 11) { Label(title, systemImage: symbol).font(.headline.weight(.semibold)); content.foregroundStyle(.primary) }.padding(18).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 13)).overlay(RoundedRectangle(cornerRadius: 13).stroke(.primary.opacity(0.10))) }
}

struct HoverSurface<Content: View>: View {
    @EnvironmentObject private var model: AppModel
    @State private var hovering = false
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(hovering ? model.accentColor.opacity(0.56) : .primary.opacity(0.12), lineWidth: hovering ? 1.5 : 1))
            
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.16), value: hovering)
    }
}

struct CardField: View {
    @EnvironmentObject private var model: AppModel
    let label: String
    let value: String
    var monospaced = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.system(size: max(9, model.store.fontSize - 3), weight: .semibold)).foregroundStyle(.secondary)
            Text(value).font(.system(size: max(9, model.store.fontSize), weight: .medium, design: monospaced ? .monospaced : .default)).lineLimit(1).truncationMode(.middle).help(value)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
