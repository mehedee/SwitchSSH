import AppKit
import Foundation

@MainActor
enum HelpBookService {
    enum Anchor: String {
        case index
        case addingKeys = "adding-keys"
        case switchingAccounts = "switching-accounts"
        case perRepositorySetup = "per-repo-setup"
        case troubleshooting
        case settingsOverview = "settings-overview"
        case settingsAppearance = "settings-appearance"
        case settingsExport = "settings-export"
        case settingsImport = "settings-import"
        case settingsSync = "settings-sync"
        case settingsSecurity = "settings-security"
        case settingsRecovery = "settings-recovery"
        case settingsHelp = "settings-help"
        case settingsAbout = "settings-about"
    }

    private static var bookName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleHelpBookName") as? String
            ?? "com.workerslab.switchssh.help"
    }

    static func open(_ anchor: Anchor = .index) {
        guard Bundle.main.url(forResource: "SwitchSSH", withExtension: "help") != nil else {
            presentError("\(BrandingService.displayName) Help is not included in this development build. Build or install the packaged application to use Apple Help.")
            return
        }
        guard NSHelpManager.shared.registerBooks(in: Bundle.main) else {
            presentError("macOS could not register the \(BrandingService.displayName) Help Book. Reinstall the packaged application and try again.")
            return
        }
        NSHelpManager.shared.openHelpAnchor(anchor.rawValue, inBook: bookName)
    }

    private static func presentError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "\(BrandingService.displayName) Help Unavailable"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
