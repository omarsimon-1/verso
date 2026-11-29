import AppKit
import CoreText
import SwiftUI

public enum VersoFontRegistry {
    @MainActor private static var registered = false

    @MainActor
    public static func registerBundledFonts() {
        guard !registered else { return }
        registered = true
        var candidateDirs: [URL] = []
        if let res = Bundle.main.resourceURL {
            candidateDirs.append(res.appendingPathComponent("Fonts", isDirectory: true))
        }
        // Fallback for `swift run` / tests during development
        let devFonts = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // VersoApp
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // macos
            .deletingLastPathComponent() // apps
            .deletingLastPathComponent() // repo
            .appendingPathComponent("assets/fonts", isDirectory: true)
        candidateDirs.append(devFonts)

        for dir in candidateDirs {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil
            ) else { continue }
            var found = false
            for file in files where file.pathExtension.lowercased() == "ttf" {
                CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
                found = true
            }
            if found { break }
        }
    }
}

public struct VersoPalette: Equatable, Sendable {
    public let isDark: Bool

    public init(isDark: Bool) {
        self.isDark = isDark
    }

    // Exact Linux monochrome palette from src/ui.rs:184-188
    public var bgHex: UInt32 { isDark ? 0x111111 : 0xFAFAFA }
    public var fgHex: UInt32 { isDark ? 0xCFCFCF : 0x1C1C1C }
    public var mutedHex: UInt32 { isDark ? 0x6E6E6E : 0x8C8C8C }
    public var ruleHex: UInt32 { isDark ? 0x2A2A2A : 0xE2E2E2 }
    public var panelHex: UInt32 { isDark ? 0x181818 : 0xFFFFFF }

    public var bg: Color { Color(hex: bgHex) }
    public var fg: Color { Color(hex: fgHex) }
    public var muted: Color { Color(hex: mutedHex) }
    public var rule: Color { Color(hex: ruleHex) }
    public var accent: Color { fg }
    public var panel: Color { Color(hex: panelHex) }
    public var selection: Color { fg.opacity(0.12) }
    public var rowSelected: Color { fg.opacity(0.10) }

    public var nsBg: NSColor { NSColor(hex: bgHex) }
    public var nsFg: NSColor { NSColor(hex: fgHex) }
    public var nsMuted: NSColor { NSColor(hex: mutedHex) }
    public var nsRule: NSColor { NSColor(hex: ruleHex) }
    public var nsAccent: NSColor { nsFg }
    public var nsPanel: NSColor { NSColor(hex: panelHex) }
    public var nsSelection: NSColor { nsFg.withAlphaComponent(0.18) }
}

public enum VersoTypography {
    public static func proseNSFont(size: CGFloat, bold: Bool = false, italic: Bool = false) -> NSFont {
        let families = ["Georgia", "Gelasio", "Times New Roman"]
        for family in families {
            var traits: NSFontTraitMask = []
            if bold { traits.insert(.boldFontMask) }
            if italic { traits.insert(.italicFontMask) }
            if let f = NSFontManager.shared.font(
                withFamily: family,
                traits: traits,
                weight: bold ? 9 : 5,
                size: size
            ) {
                return f
            }
            if let base = NSFont(name: family, size: size) {
                var result = base
                if bold {
                    result = NSFontManager.shared.convert(result, toHaveTrait: .boldFontMask)
                }
                if italic {
                    result = NSFontManager.shared.convert(result, toHaveTrait: .italicFontMask)
                }
                return result
            }
        }
        return NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
    }

    public static func monoNSFont(size: CGFloat, bold: Bool = false) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
    }

    public static func proseFont(size: CGFloat, bold: Bool = false, italic: Bool = false) -> Font {
        Font(proseNSFont(size: size, bold: bold, italic: italic))
    }

    public static func monoFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        Font.system(size: size, weight: weight, design: .monospaced)
    }
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

public extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
}
