import SwiftUI

enum PreferenceSection: String, Identifiable, CaseIterable {
    case general = "General", appearance = "Appearance", security = "Security", data = "Data & Sync", help = "Help & About"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "circle.lefthalf.filled"
        case .security: "lock.shield"
        case .data: "icloud"
        case .help: "questionmark.circle"
        }
    }
    func matches(_ term: String) -> Bool {
        let keywords = switch self {
        case .general: "dock menu bar icon setup"
        case .appearance: "color accent theme glass material light dark font text size animation motion"
        case .security: "touch id lock passcode timeout privacy host ssh keys agent"
        case .data: "encrypted backup restore import export icloud recovery snapshots delete"
        case .help: "version diagnostics guide shortcuts"
        }
        return term.isEmpty || (rawValue + " " + keywords).localizedCaseInsensitiveContains(term)
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @State private var selection: PreferenceSection? = .general
    @State private var query = ""
    private var matches: [PreferenceSection] { PreferenceSection.allCases.filter { $0.matches(query) } }

    var body: some View {
        Group {
            if model.canRevealData { preferences }
            else if model.isLocked { AppLockView() }
            else { ProgressView() }
        }
        .frame(minWidth: 760, minHeight: 545)
        .font(.system(size: model.store.fontSize))
    }

    private var preferences: some View {
        NavigationSplitView {
            List(matches, selection: $selection) { pane in
                Label(pane.rawValue, systemImage: pane.symbol).padding(.vertical, 5).tag(pane)
            }
            .searchable(text: $query, placement: .sidebar, prompt: "Search settings")
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 235)
            .onChange(of: query) { _ in
                if !matches.contains(where: { $0 == selection }) { selection = matches.first }
            }
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch selection {
                    case .general: general
                    case .appearance: appearance
                    case .security: security
                    case .data: data
                    case .help:
                        SettingsAboutTab()
                        Button("Open Diagnostics") { navigate(.diagnostics) }
                        SettingsHelpTab()
                    case nil: Text("No matching settings").foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: 720).padding(22)
            }
            .id(selection)
            .navigationTitle(selection?.rawValue ?? "Settings")
            .toolbar { Button("Done") { dismiss() } }
        }
        .sheet(item: $model.premiumFeatureRequest) { PremiumUnlockView(feature: $0) }
        .overlay(alignment: .bottom) {
            if let message = model.successMessage { SuccessToast(message: message).padding().allowsHitTesting(false) }
        }
        .onChange(of: model.store.appIconPlacement) { _ in model.applyAppIconPlacement(); model.schedulePersist() }
        .onChange(of: model.store.appIcon) { _ in model.applySelectedIcon(); model.schedulePersist() }
        .onChange(of: model.store.appLock) { _ in model.schedulePersist() }
        .onChange(of: AppearanceValues(model.store)) { _ in model.schedulePersist() }
    }

    private func navigate(_ page: SwitchSSHSection) {
        model.destination = page
        openWindow(id: "main")
        dismiss()
    }

    @ViewBuilder private var general: some View {
        GlassCard(title: "Access", symbol: "macwindow") {
            Picker("Show SwitchSSH in", selection: $model.store.appIconPlacement) {
                ForEach(AppIconPlacement.allCases) { Text($0.title).tag($0) }
            }
            Divider()
            LabeledContent("Connect a repository") {
                Button("Guided Setup…") { navigate(.repositories); model.restartOnboarding() }
            }
            LabeledContent("Keys and loaded identities") { Button("Manage SSH Keys") { navigate(.keys) } }
        }
        GlassCard(title: "Application icon", symbol: "app.dashed") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))]) {
                ForEach(AppIconChoice.allCases) { icon in
                    IconChoiceCard(choice: icon, isSelected: model.store.appIcon == icon) { model.store.appIcon = icon }
                }
            }
        }
    }

    @ViewBuilder private var appearance: some View {
        GlassCard(title: "Color scheme", symbol: "circle.lefthalf.filled") {
            HStack(spacing: 20) {
                ForEach(AppearancePreference.allCases) { item in
                    AppearanceTile(appearance: item, selected: model.store.appearance == item) { model.store.appearance = item }
                }
            }.padding(.vertical, 8)
            Picker("Palette", selection: $model.store.theme) {
                ForEach(AppTheme.allCases) { Text($0.title).tag($0) }
            }
            LabeledContent("Accent") { AccentSwatches() }
        }
        GlassCard(title: "Window & text", symbol: "textformat.size") {
            Picker("Window material", selection: $model.store.materialStyle) {
                ForEach(WindowMaterialStyle.allCases) { Text($0.title).tag($0) }
            }
            if model.store.materialStyle == .tintedGlass {
                Slider(value: $model.store.glassIntensity, in: 0...1) { Text("Tint strength") }
            }
            Slider(value: $model.store.fontSize, in: 9...18, step: 1) { Text("Text size · \(Int(model.store.fontSize)) pt") }
        }
        GlassCard(title: "Motion", symbol: "waveform") {
            Toggle("Background animation", isOn: $model.store.ambientMotionEnabled).toggleStyle(.switch)
            if model.store.ambientMotionEnabled {
                Picker("Style", selection: $model.store.ambientAnimation) {
                    ForEach(AmbientAnimationStyle.allCases) { Text($0.title).tag($0) }
                }
            }
            Text("Decorative motion pauses when inactive or locked and respects Reduce Motion.").font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var security: some View {
        if model.isPremiumUnlocked { SecuritySettingsTab() }
        else { PremiumLockedView(feature: .security) }
        GlassCard(title: "SSH access", symbol: "key") {
            Text("App Lock hides SwitchSSH. Keys loaded in the system agent remain available to other apps.")
            LabeledContent("Keys and agent") { Button("Manage") { navigate(.keys) } }
            LabeledContent("Hosts") { Button("Review") { navigate(.hosts) } }
        }
    }

    @ViewBuilder private var data: some View {
        GlassCard(title: "Encrypted backups", symbol: "externaldrive") {
            DisclosureGroup("Export a password-protected backup") { ExportOptionsTab().padding(.top, 8) }
            Divider()
            DisclosureGroup("Import and review a backup") { ImportOptionsTab().padding(.top, 8) }
        }
        if model.isPremiumUnlocked {
            SyncSettingsTab().disabled(model.syncing)
            RecoverySettingsTab()
        } else {
            GlassCard(title: "iCloud Sync & local recovery", symbol: "lock.icloud") {
                Text("Sync appearance and account labels or keep local recovery snapshots with Premium.")
                Button("Unlock Premium…") { model.requestPremiumUnlock(for: .sync) }
            }
        }
    }
}
