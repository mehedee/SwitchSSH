// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SwitchSSH",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "SwitchSSH", targets: ["SwitchSSH"])
    ],
    targets: [
        .executableTarget(
            name: "SwitchSSH",
            path: "Sources/SwitchSSH",
            exclude: ["Resources/SwitchSSH.help"],
            resources: [.process("Resources/Icons")]
        ),
        .testTarget(name: "SwitchSSHTests", dependencies: ["SwitchSSH"])
    ]
)
