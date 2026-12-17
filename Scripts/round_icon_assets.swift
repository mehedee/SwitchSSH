import AppKit

func writeRoundedIcon(from source: URL, to destination: URL, size: CGFloat) throws {
    guard let image = NSImage(contentsOf: source) else { throw CocoaError(.fileReadCorruptFile) }
    let cropInset = image.size.width * 0.064
    let sourceRect = NSRect(x: cropInset, y: cropInset, width: image.size.width - cropInset * 2, height: image.size.height - cropInset * 2)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let rect = NSRect(x: 0, y: 0, width: size, height: size)
    NSBezierPath(roundedRect: rect, xRadius: size * 0.19, yRadius: size * 0.19).addClip()
    image.draw(in: rect, from: sourceRect, operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try png.write(to: destination, options: .atomic)
}

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let icons = ["IconGlossy", "IconAurora", "IconMatrix"]
for icon in icons {
    let url = root.appendingPathComponent("Sources/SwitchSSH/Resources/Icons/\(icon).png")
    try writeRoundedIcon(from: url, to: url, size: 1024)
}
let glossy = root.appendingPathComponent("Sources/SwitchSSH/Resources/Icons/IconGlossy.png")
for size in [16, 32, 64, 128, 256, 512, 1024] {
    try writeRoundedIcon(from: glossy, to: root.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-\(size).png"), size: CGFloat(size))
}
