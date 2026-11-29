import SwiftUI
import AppKit
import BackstampCore

extension NSColor {
    convenience init(hex: String, alpha: CGFloat = 1) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r = CGFloat((v >> 16) & 0xFF) / 255
        let g = CGFloat((v >> 8) & 0xFF) / 255
        let b = CGFloat(v & 0xFF) / 255
        self.init(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    /// A color that resolves per appearance, like the CSS `prefers-color-scheme` tokens.
    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }
}

/// Design tokens: the CSS custom properties from src/styles, resolved for AppKit/SwiftUI.
enum Theme {
    static let inspectorWidth: CGFloat = 320
    static let gridGap: CGFloat = 8
    static let glassBlur: CGFloat = 20

    enum Space {
        static let s1: CGFloat = 4, s2: CGFloat = 8, s3: CGFloat = 12, s4: CGFloat = 16
        static let s5: CGFloat = 20, s6: CGFloat = 24, s7: CGFloat = 28, s8: CGFloat = 32
    }

    enum Radius {
        static let sm: CGFloat = 4, md: CGFloat = 8, lg: CGFloat = 12, xl: CGFloat = 16, xxl: CGFloat = 24
    }

    // Palette shades
    static func brandPrimary(_ n: Int) -> NSColor { NSColor(hex: Palette.shade(Palette.brandPrimary, n)) }
    static func brandSecondary(_ n: Int) -> NSColor { NSColor(hex: Palette.shade(Palette.brandSecondary, n)) }
    static func info(_ n: Int) -> NSColor { NSColor(hex: Palette.shade(Palette.info, n)) }
    static func neutral(_ n: Int) -> NSColor { NSColor(hex: Palette.shade(Palette.surfaceNeutral, n)) }

    // Semantic NSColors
    static let bgNS = NSColor.dynamic(light: neutral(1), dark: neutral(7))
    static let surfaceNS = NSColor.dynamic(light: .white, dark: neutral(6))
    static let borderNS = NSColor.dynamic(light: neutral(7).withAlphaComponent(0.12), dark: neutral(1).withAlphaComponent(0.15))
    static let textNS = NSColor.dynamic(light: neutral(7), dark: neutral(1))
    static let textSecondaryNS = NSColor.dynamic(light: neutral(7).withAlphaComponent(0.55), dark: neutral(1).withAlphaComponent(0.55))
    static let accentNS = brandPrimary(3)
    static let accentDarkNS = brandPrimary(5)
    static let secondaryNS = brandSecondary(2)
    static let secondaryDarkNS = brandSecondary(6)
    static let infoNS = info(3)
    static let infoDarkNS = info(5)
    static let successNS = NSColor(hex: Palette.success)
    static let dangerNS = NSColor(hex: Palette.failure)
    static let warningNS = NSColor(hex: Palette.warning)
    static let glassBgNS = NSColor.dynamic(light: NSColor.white.withAlphaComponent(0.72), dark: neutral(1).withAlphaComponent(0.14))
    static let glassBorderNS = NSColor.dynamic(light: neutral(7).withAlphaComponent(0.08), dark: neutral(1).withAlphaComponent(0.18))
    static let overlayNS = neutral(7).withAlphaComponent(0.60)

    // Semantic SwiftUI colors
    static let bg = Color(nsColor: bgNS)
    static let surface = Color(nsColor: surfaceNS)
    static let border = Color(nsColor: borderNS)
    static let text = Color(nsColor: textNS)
    static let textSecondary = Color(nsColor: textSecondaryNS)
    static let accent = Color(nsColor: accentNS)
    static let accentDark = Color(nsColor: accentDarkNS)
    static let secondary = Color(nsColor: secondaryNS)
    static let secondaryDark = Color(nsColor: secondaryDarkNS)
    static let infoColor = Color(nsColor: infoNS)
    static let success = Color(nsColor: successNS)
    static let danger = Color(nsColor: dangerNS)
    static let warning = Color(nsColor: warningNS)
    static let glassBg = Color(nsColor: glassBgNS)
    static let glassBorder = Color(nsColor: glassBorderNS)
    static let overlay = Color(nsColor: overlayNS)
    static let white = Color.white

    /// Whether the app is currently rendering in dark mode.
    static var isDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// Track line color: brand-primary, shade flipped per theme so the line stays legible.
    static var gpxLineNS: NSColor { isDark ? brandPrimary(1) : brandPrimary(4) }

    /// Extra route colors for multi-route previews; the first route uses `gpxLineNS`.
    static func routeColorNS(index: Int) -> NSColor {
        if index == 0 { return gpxLineNS }
        let extras = [info(3), warningNS, dangerNS, brandSecondary(3)]
        return extras[(index - 1) % extras.count]
    }

    // Type scale
    static let xs = Font.system(size: 11)
    static let sm = Font.system(size: 12)
    static let base = Font.system(size: 14)
    static let lg = Font.system(size: 16)
    static let control = Font.system(size: 13)
    static let controlMedium = Font.system(size: 13, weight: .medium)
    static let sectionLabel = Font.system(size: 11, weight: .semibold)
    static let mono = Font.system(size: 12, design: .monospaced)
    static let monoSmall = Font.system(size: 11, design: .monospaced)
}

/// Uppercase tracked label used for inspector section headings.
struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(Theme.sectionLabel)
            .kerning(0.7)
            .foregroundStyle(Theme.textSecondary)
    }
}

extension View {
    /// Card-like dialog chrome for sheets.
    func dialogFrame(width: CGFloat) -> some View {
        self.frame(width: width)
    }
}

/// Pluralise helper matching the UI copy ("1 photo" / "2 photos").
func plural(_ count: Int, _ singular: String, _ pluralForm: String? = nil) -> String {
    count == 1 ? singular : (pluralForm ?? singular + "s")
}
