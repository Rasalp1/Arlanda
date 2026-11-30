import SwiftUI
import AppKit

/// Authentic shadcn/ui Zinc palette adapting automatically to macOS Light and Dark appearance.
enum ShadcnTheme {
    // MARK: - Adaptive Color Helper
    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor.fromHex(isDark ? dark : light)
        })
    }

    static func dynamicNSColor(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor.fromHex(isDark ? dark : light)
        }
    }

    // MARK: - Surface & Canvas Colors (shadcn Zinc)
    /// App canvas behind cards (zinc-100 / zinc-950)
    static let canvas = dynamic(light: 0xF4F4F5, dark: 0x09090B)
    /// Card background & terminal chrome (white / zinc-950)
    static let background = dynamic(light: 0xFFFFFF, dark: 0x09090B)
    /// Elevated card surface / header (zinc-50 / zinc-900)
    static let card = dynamic(light: 0xFFFFFF, dark: 0x111113)
    /// Muted surface for headers, pills, badges (zinc-100 / zinc-900)
    static let muted = dynamic(light: 0xF4F4F5, dark: 0x18181B)
    /// Subtle hover fill (zinc-200/70 / zinc-800)
    static let accent = dynamic(light: 0xE4E4E7, dark: 0x27272A)
    /// Popover & overlay surface
    static let popover = dynamic(light: 0xFFFFFF, dark: 0x09090B)

    // MARK: - Text & Icon Foreground Colors
    /// Primary text (zinc-950 / zinc-50)
    static let foreground = dynamic(light: 0x09090B, dark: 0xFAFAFA)
    /// Secondary / muted text (zinc-500 / zinc-400)
    static let mutedForeground = dynamic(light: 0x71717A, dark: 0xA1A1AA)
    /// Primary button fill (zinc-900 / zinc-50)
    static let primary = dynamic(light: 0x18181B, dark: 0xFAFAFA)
    /// Primary button text (zinc-50 / zinc-900)
    static let primaryForeground = dynamic(light: 0xFAFAFA, dark: 0x18181B)

    // MARK: - Borders & Rings
    /// Crisp 1px shadcn border (zinc-200 / zinc-800)
    static let border = dynamic(light: 0xE4E4E7, dark: 0x27272A)
    /// Input border (zinc-300 / zinc-700)
    static let input = dynamic(light: 0xD4D4D8, dark: 0x3F3F46)
    /// Focus ring (zinc-950 / zinc-300)
    static let ring = dynamic(light: 0x18181B, dark: 0xD4D4D8)

    // MARK: - Semantic Status Colors
    static let emerald = dynamic(light: 0x10B981, dark: 0x34D399)
    static let emeraldBg = dynamic(light: 0xECFDF5, dark: 0x052E16)
    static let amber = dynamic(light: 0xD97706, dark: 0xF59E0B)
    static let amberRing = dynamic(light: 0xF59E0B, dark: 0xF59E0B)
    static let amberBg = dynamic(light: 0xFFFBEB, dark: 0x2A1A04)
    static let destructive = dynamic(light: 0xEF4444, dark: 0xF87171)
    static let destructiveBg = dynamic(light: 0xFEF2F2, dark: 0x2B0C0E)

    // MARK: - Terminal Surface NSColors
    static var terminalBackgroundNS: NSColor {
        dynamicNSColor(light: 0xFFFFFF, dark: 0x09090B)
    }

    static var terminalForegroundNS: NSColor {
        dynamicNSColor(light: 0x18181B, dark: 0xFAFAFA)
    }

    static var terminalCursorNS: NSColor {
        dynamicNSColor(light: 0x18181B, dark: 0xFAFAFA)
    }

    // MARK: - Radii & Spacing
    static let radiusSm: CGFloat = 6
    static let radiusMd: CGFloat = 8
    static let radiusLg: CGFloat = 10
}

extension NSColor {
    static func fromHex(_ hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
}
