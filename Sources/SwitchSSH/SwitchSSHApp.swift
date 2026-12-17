import SwiftUI

@main
struct SwitchSSHApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window(model.displayName, id: "main") {
            ContentView()
                .environmentObject(model)
                .preferredColorScheme(model.colorScheme)
                .frame(minWidth: 900, minHeight: 620)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1120, height: 740)

        MenuBarExtra(isInserted: Binding(
            get: { model.isMenuBarInserted },
            set: { isInserted in
                if model.isMenuBarInserted != isInserted { model.isMenuBarInserted = isInserted }
            }
        )) {
            MenuBarView()
                .environmentObject(model)
        } label: {
            if let image = model.menuBarIconImage {
                Image(nsImage: image)
                    .resizable()
                    .renderingMode(.original)
                    .scaledToFit()
                    .frame(width: 18, height: 18)
            } else {
                Image(systemName: "terminal.fill")
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(model)
                .preferredColorScheme(model.colorScheme)
                .tint(model.accentColor)
        }
        .defaultSize(width: 860, height: 680)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About \(model.displayName)") { AboutSwitchSSHPanel.show() }
            }
        }
    }
}

enum AppMetadata {
    private static var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }

    static var name: String {
        info["CFBundleDisplayName"] as? String
            ?? info["CFBundleName"] as? String
            ?? "SwitchSSH"
    }

    static var version: String {
        info["CFBundleShortVersionString"] as? String ?? "Development"
    }

    static var build: String {
        info["CFBundleVersion"] as? String ?? "Local"
    }

    static var copyright: String {
        info["NSHumanReadableCopyright"] as? String ?? "\(BrandingService.displayName) — local-first SSH management"
    }

    static let summary = "A local-first Git SSH identity and account manager for macOS. SwitchSSH discovers keys and hosts, routes each repository through an exact SSH account, and keeps private keys on your Mac."
    static var displayVersion: String { "Version \(version) (\(build))" }
}

enum AboutSwitchSSHPanel {
    @MainActor
    static func show() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 3
        let credits = NSAttributedString(
            string: "\(BrandingService.text(AppMetadata.summary))\n\nApple Silicon • macOS 13 or later\nPrivate keys remain local.",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph
            ]
        )
        var options: [NSApplication.AboutPanelOptionKey: Any] = [
            .applicationName: BrandingService.displayName,
            .applicationVersion: AppMetadata.version,
            .version: AppMetadata.build,
            .credits: credits
        ]
        if let icon = NSApp.applicationIconImage { options[.applicationIcon] = icon }
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: options)
    }
}
