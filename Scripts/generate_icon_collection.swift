import AppKit

struct IconSpec {
    let name: String
    let primary: String
    let secondary: String
    let colors: [NSColor]
}

let specs = [
    IconSpec(name: "TerminalKey", primary: "terminal.fill", secondary: "key.fill", colors: [.init(red: 0.04, green: 0.25, blue: 0.38, alpha: 1), .init(red: 0.04, green: 0.62, blue: 0.59, alpha: 1)]),
    IconSpec(name: "SshTunnel", primary: "point.3.connected.trianglepath.dotted", secondary: "lock.fill", colors: [.init(red: 0.10, green: 0.18, blue: 0.36, alpha: 1), .init(red: 0.20, green: 0.65, blue: 0.78, alpha: 1)]),
    IconSpec(name: "AgentOrbit", primary: "circle.hexagongrid.fill", secondary: "key.fill", colors: [.init(red: 0.16, green: 0.14, blue: 0.42, alpha: 1), .init(red: 0.48, green: 0.35, blue: 0.76, alpha: 1)]),
    IconSpec(name: "RepositoryBridge", primary: "arrow.triangle.branch", secondary: "terminal.fill", colors: [.init(red: 0.12, green: 0.23, blue: 0.28, alpha: 1), .init(red: 0.30, green: 0.60, blue: 0.53, alpha: 1)]),
    IconSpec(name: "CoffeeTerminal", primary: "cup.and.saucer.fill", secondary: "terminal.fill", colors: [.init(red: 0.24, green: 0.12, blue: 0.07, alpha: 1), .init(red: 0.67, green: 0.38, blue: 0.18, alpha: 1)]),
    IconSpec(name: "PhpTerminal", primary: "curlybraces", secondary: "terminal.fill", colors: [.init(red: 0.20, green: 0.16, blue: 0.40, alpha: 1), .init(red: 0.46, green: 0.39, blue: 0.68, alpha: 1)]),
    IconSpec(name: "NodeTerminal", primary: "hexagon.fill", secondary: "terminal.fill", colors: [.init(red: 0.08, green: 0.25, blue: 0.15, alpha: 1), .init(red: 0.31, green: 0.58, blue: 0.31, alpha: 1)]),
    IconSpec(name: "ReactTerminal", primary: "atom", secondary: "terminal.fill", colors: [.init(red: 0.04, green: 0.24, blue: 0.34, alpha: 1), .init(red: 0.16, green: 0.67, blue: 0.80, alpha: 1)]),
    IconSpec(name: "PythonTerminal", primary: "link", secondary: "terminal.fill", colors: [.init(red: 0.10, green: 0.28, blue: 0.52, alpha: 1), .init(red: 0.87, green: 0.65, blue: 0.22, alpha: 1)]),
    IconSpec(name: "GoTerminal", primary: "wind", secondary: "key.fill", colors: [.init(red: 0.02, green: 0.34, blue: 0.42, alpha: 1), .init(red: 0.12, green: 0.68, blue: 0.76, alpha: 1)])
]

func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .semibold) -> NSImage? {
    let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(NSImage.SymbolConfiguration(hierarchicalColor: .white))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
}

func drawText(_ text: String, in rect: NSRect, size: CGFloat) {
    let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: size, weight: .heavy),
        .foregroundColor: NSColor.white,
        .paragraphStyle: paragraph,
        .strokeColor: NSColor.black.withAlphaComponent(0.22),
        .strokeWidth: -2
    ]
    (text as NSString).draw(in: rect, withAttributes: attributes)
}

func drawPythonLogo(size: CGFloat) {
    let blue = NSColor(red: 0.22, green: 0.48, blue: 0.69, alpha: 1)
    let gold = NSColor(red: 1.0, green: 0.82, blue: 0.24, alpha: 1)
    let upper = NSBezierPath(roundedRect: NSRect(x: size * 0.18, y: size * 0.46, width: size * 0.48, height: size * 0.28), xRadius: size * 0.10, yRadius: size * 0.10)
    let lower = NSBezierPath(roundedRect: NSRect(x: size * 0.34, y: size * 0.25, width: size * 0.48, height: size * 0.28), xRadius: size * 0.10, yRadius: size * 0.10)
    blue.setFill(); upper.fill(); gold.setFill(); lower.fill()
    NSColor.white.withAlphaComponent(0.88).setFill()
    NSBezierPath(ovalIn: NSRect(x: size * 0.29, y: size * 0.63, width: size * 0.045, height: size * 0.045)).fill()
    NSBezierPath(ovalIn: NSRect(x: size * 0.66, y: size * 0.32, width: size * 0.045, height: size * 0.045)).fill()
}

func drawGoLogo(size: CGFloat) {
    NSColor.white.withAlphaComponent(0.78).setStroke()
    for index in 0..<3 {
        let y = size * (0.42 + CGFloat(index) * 0.065)
        let path = NSBezierPath(); path.lineWidth = size * 0.018
        path.move(to: NSPoint(x: size * 0.13, y: y))
        path.line(to: NSPoint(x: size * 0.29, y: y))
        path.stroke()
    }
    drawText("GO", in: NSRect(x: size * 0.25, y: size * 0.31, width: size * 0.50, height: size * 0.34), size: size * 0.24)
}

func generate(_ spec: IconSpec, destination: URL, size: CGFloat = 1024) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let bounds = NSRect(x: 18, y: 18, width: size - 36, height: size - 36)
    let shape = NSBezierPath(roundedRect: bounds, xRadius: size * 0.215, yRadius: size * 0.215)
    shape.addClip()
    NSGradient(colors: spec.colors)!.draw(in: bounds, angle: -52)
    NSGradient(colors: [.white.withAlphaComponent(0.34), .clear])!.draw(in: NSRect(x: 40, y: size * 0.52, width: size - 80, height: size * 0.43), angle: -90)
    NSColor.white.withAlphaComponent(0.22).setStroke(); shape.lineWidth = 11; shape.stroke()

    let primaryRect = NSRect(x: size * 0.14, y: size * 0.24, width: size * 0.56, height: size * 0.56)
    NSGraphicsContext.current?.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowColor = .black.withAlphaComponent(0.34); shadow.shadowBlurRadius = 22; shadow.shadowOffset = NSSize(width: 0, height: -10); shadow.set()
    switch spec.name {
    case "PhpTerminal": drawText("<?php", in: NSRect(x: size * 0.10, y: size * 0.36, width: size * 0.64, height: size * 0.28), size: size * 0.15)
    case "PythonTerminal": drawPythonLogo(size: size)
    case "GoTerminal": drawGoLogo(size: size)
    default: symbol(spec.primary, size: size * 0.32)?.draw(in: primaryRect, from: .zero, operation: .sourceOver, fraction: 0.94)
    }
    NSGraphicsContext.current?.restoreGraphicsState()
    let secondaryRect = NSRect(x: size * 0.55, y: size * 0.16, width: size * 0.30, height: size * 0.30)
    symbol(spec.secondary, size: size * 0.18, weight: .bold)?.draw(in: secondaryRect, from: .zero, operation: .sourceOver, fraction: 0.92)
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try data.write(to: destination, options: .atomic)
}

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let iconDirectory = root.appendingPathComponent("Sources/SwitchSSH/Resources/Icons")
try FileManager.default.createDirectory(at: iconDirectory, withIntermediateDirectories: true)
for spec in specs { try generate(spec, destination: iconDirectory.appendingPathComponent("Icon\(spec.name).png")) }
let terminalKey = iconDirectory.appendingPathComponent("IconTerminalKey.png")
guard let primaryImage = NSImage(contentsOf: terminalKey) else { exit(1) }
for size in [16, 32, 64, 128, 256, 512, 1024] {
    let url = root.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-\(size).png")
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    primaryImage.draw(in: NSRect(x: 0, y: 0, width: size, height: size), from: .zero, operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: url, options: .atomic)
}
