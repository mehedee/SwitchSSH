import Foundation

/// Locates packaged SwiftPM resources without touching `Bundle.module`.
///
/// SwiftPM's generated accessor terminates the process when its bundle is
/// absent. Optional presentation assets must never be able to crash the app,
/// so SwitchSSH searches known app and development locations and returns nil.
enum AppResourceLocator {
    private static let resourceBundleFilename = "SwitchSSH_SwitchSSH.bundle"

    static func url(forResource name: String, withExtension extensionName: String) -> URL? {
        for bundle in candidateBundles() {
            if let url = bundle.url(forResource: name, withExtension: extensionName) {
                return url
            }
        }

        let filename = "\(name).\(extensionName)"
        for directory in candidateDirectories() {
            let url = directory.appendingPathComponent(filename, isDirectory: false)
            if FileManager.default.isReadableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    private static func candidateBundles() -> [Bundle] {
        candidateBundleURLs().compactMap(Bundle.init(url:))
    }

    private static func candidateBundleURLs() -> [URL] {
        var urls: [URL] = []
        if let resourceURL = Bundle.main.resourceURL {
            urls.append(resourceURL.appendingPathComponent(resourceBundleFilename, isDirectory: true))
        }
        urls.append(Bundle.main.bundleURL.appendingPathComponent(resourceBundleFilename, isDirectory: true))

        #if DEBUG
        // XCTest loads the executable module in a runner outside the product directory.
        for bundle in Bundle.allBundles where bundle.bundleURL.pathExtension == "xctest" {
            urls.append(bundle.bundleURL.deletingLastPathComponent().appendingPathComponent(resourceBundleFilename))
        }
        #endif

        // `swift run` places the executable and processed resource bundle next
        // to one another in the architecture-specific build directory.
        if let executableURL = Bundle.main.executableURL {
            let executableDirectory = executableURL.deletingLastPathComponent()
            urls.append(executableDirectory.appendingPathComponent(resourceBundleFilename, isDirectory: true))
        }
        return unique(urls)
    }

    private static func candidateDirectories() -> [URL] {
        var urls: [URL] = []
        if let resourceURL = Bundle.main.resourceURL { urls.append(resourceURL) }
        for bundleURL in candidateBundleURLs() { urls.append(bundleURL) }
        return unique(urls)
    }

    private static func unique(_ urls: [URL]) -> [URL] {
        var paths = Set<String>()
        return urls.filter { paths.insert($0.standardizedFileURL.path).inserted }
    }
}
