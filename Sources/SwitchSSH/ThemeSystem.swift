import SwiftUI
import AppKit

struct ThemePalette {
    let surface: Color
    let sidebar: Color
    let card: Color
    let primaryAccent: Color
    let secondaryAccent: Color
    let success: Color
    let warning: Color

    static func palette(for theme: AppTheme, scheme: ColorScheme) -> ThemePalette {
        let dark = scheme == .dark
        switch theme {
        case .native:
            return ThemePalette(surface: Color(nsColor: .windowBackgroundColor), sidebar: Color(nsColor: .underPageBackgroundColor), card: Color(nsColor: .controlBackgroundColor), primaryAccent: .accentColor, secondaryAccent: .cyan, success: Color(red: 0.24, green: 0.64, blue: 0.43), warning: Color(red: 0.88, green: 0.59, blue: 0.20))
        case .graphite:
            return ThemePalette(surface: Color(red: dark ? 0.105 : 0.92, green: dark ? 0.11 : 0.925, blue: dark ? 0.12 : 0.94), sidebar: Color(red: dark ? 0.13 : 0.88, green: dark ? 0.135 : 0.89, blue: dark ? 0.145 : 0.91), card: Color(red: dark ? 0.16 : 0.97, green: dark ? 0.165 : 0.97, blue: dark ? 0.175 : 0.98), primaryAccent: Color(red: 0.48, green: 0.60, blue: 0.72), secondaryAccent: .gray, success: Color(red: 0.36, green: 0.62, blue: 0.48), warning: Color(red: 0.82, green: 0.57, blue: 0.28))
        case .midnight:
            return ThemePalette(surface: Color(red: dark ? 0.055 : 0.88, green: dark ? 0.075 : 0.91, blue: dark ? 0.115 : 0.96), sidebar: Color(red: dark ? 0.065 : 0.82, green: dark ? 0.09 : 0.88, blue: dark ? 0.145 : 0.95), card: Color(red: dark ? 0.085 : 0.96, green: dark ? 0.115 : 0.97, blue: dark ? 0.175 : 1), primaryAccent: Color(red: 0.32, green: 0.56, blue: 0.88), secondaryAccent: Color(red: 0.34, green: 0.76, blue: 0.85), success: Color(red: 0.31, green: 0.68, blue: 0.54), warning: Color(red: 0.90, green: 0.62, blue: 0.26))
        case .forest:
            return ThemePalette(surface: Color(red: dark ? 0.075 : 0.91, green: dark ? 0.105 : 0.95, blue: dark ? 0.09 : 0.92), sidebar: Color(red: dark ? 0.09 : 0.86, green: dark ? 0.14 : 0.92, blue: dark ? 0.11 : 0.88), card: Color(red: dark ? 0.115 : 0.97, green: dark ? 0.165 : 0.98, blue: dark ? 0.135 : 0.97), primaryAccent: Color(red: 0.35, green: 0.58, blue: 0.43), secondaryAccent: Color(red: 0.50, green: 0.67, blue: 0.54), success: Color(red: 0.34, green: 0.64, blue: 0.43), warning: Color(red: 0.79, green: 0.59, blue: 0.29))
        case .ocean:
            return ThemePalette(surface: Color(red: dark ? 0.055 : 0.89, green: dark ? 0.105 : 0.94, blue: dark ? 0.135 : 0.97), sidebar: Color(red: dark ? 0.06 : 0.84, green: dark ? 0.13 : 0.91, blue: dark ? 0.17 : 0.96), card: Color(red: dark ? 0.075 : 0.96, green: dark ? 0.16 : 0.98, blue: dark ? 0.20 : 1), primaryAccent: Color(red: 0.20, green: 0.57, blue: 0.76), secondaryAccent: Color(red: 0.24, green: 0.70, blue: 0.72), success: Color(red: 0.27, green: 0.65, blue: 0.52), warning: Color(red: 0.86, green: 0.61, blue: 0.25))
        case .amethyst:
            return ThemePalette(surface: Color(red: dark ? 0.09 : 0.93, green: dark ? 0.07 : 0.91, blue: dark ? 0.125 : 0.97), sidebar: Color(red: dark ? 0.125 : 0.89, green: dark ? 0.09 : 0.86, blue: dark ? 0.17 : 0.96), card: Color(red: dark ? 0.15 : 0.98, green: dark ? 0.11 : 0.96, blue: dark ? 0.20 : 1), primaryAccent: Color(red: 0.52, green: 0.39, blue: 0.77), secondaryAccent: Color(red: 0.71, green: 0.46, blue: 0.74), success: Color(red: 0.36, green: 0.65, blue: 0.52), warning: Color(red: 0.88, green: 0.58, blue: 0.29))
        case .sand:
            return ThemePalette(surface: Color(red: dark ? 0.13 : 0.96, green: dark ? 0.11 : 0.94, blue: dark ? 0.08 : 0.89), sidebar: Color(red: dark ? 0.16 : 0.91, green: dark ? 0.13 : 0.88, blue: dark ? 0.09 : 0.82), card: Color(red: dark ? 0.19 : 0.99, green: dark ? 0.16 : 0.98, blue: dark ? 0.11 : 0.94), primaryAccent: Color(red: 0.72, green: 0.49, blue: 0.25), secondaryAccent: Color(red: 0.81, green: 0.63, blue: 0.38), success: Color(red: 0.42, green: 0.61, blue: 0.42), warning: Color(red: 0.83, green: 0.49, blue: 0.20))
        }
    }
}

extension CodableRGBAColor {
    init(_ color: Color) {
        let nsColor = NSColor(color).usingColorSpace(.deviceRGB) ?? .systemTeal
        red = Double(nsColor.redComponent); green = Double(nsColor.greenComponent); blue = Double(nsColor.blueComponent); alpha = Double(nsColor.alphaComponent)
    }
    var color: Color { Color(red: red, green: green, blue: blue, opacity: alpha) }
}

extension AppModel {
    func palette(for scheme: ColorScheme) -> ThemePalette { ThemePalette.palette(for: store.theme, scheme: scheme) }
}
