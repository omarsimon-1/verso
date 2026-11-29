#!/usr/bin/env swift
// Generates Verso's pixel-art "V_" AppIcon.iconset from assets/logo/icon-v-dark.svg geometry.
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("usage: make-icon <out.iconset>\n", stderr)
    exit(1)
}

let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

// Pixel squares from assets/logo/icon-v-dark.svg (viewBox 128x128, group translate(19, 19))
let pixels: [(CGFloat, CGFloat)] = [
    (0, 20), (40, 20),
    (0, 30), (40, 30),
    (10, 40), (30, 40),
    (10, 50), (30, 50),
    (20, 60),
    (60, 60), (70, 60), (80, 60),
]

func renderIcon(px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: px, height: px)

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    let s = CGFloat(px)
    // macOS icon safe inset (~10% margin around squircle)
    let inset = s * 0.095
    let box = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = box.width * 0.225

    // Subtle drop shadow for floating dock appearance
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -s * 0.015),
        blur: s * 0.03,
        color: CGColor(gray: 0, alpha: 0.28)
    )
    let path = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
    cg.addPath(path)
    cg.setFillColor(CGColor(red: 0x11 / 255.0, green: 0x11 / 255.0, blue: 0x11 / 255.0, alpha: 1.0))
    cg.fillPath()
    cg.restoreGState()

    // Crisp hairline edge highlight so dark icon separates cleanly on dark wallpapers
    cg.addPath(path)
    cg.setStrokeColor(CGColor(gray: 1.0, alpha: 0.12))
    cg.setLineWidth(max(1.0, s / 256.0))
    cg.strokePath()

    // Draw pixel-art V_ glyph mapped from 128x128 SVG space into box
    let scale = box.width / 120.0
    cg.setFillColor(CGColor(red: 0xfa / 255.0, green: 0xfa / 255.0, blue: 0xfa / 255.0, alpha: 1.0))
    for (gx, gy) in pixels {
        // SVG coordinates: origin top-left, group translate(19, 19), outer rect at (4, 4, 120, 120)
        let sx = (19.0 + gx) - 4.0
        let sy = (19.0 + gy) - 4.0
        let x = box.minX + sx * scale
        // Flip Y for CoreGraphics bottom-left origin
        let y = box.maxY - (sy + 10.0) * scale
        let rect = CGRect(x: x.rounded(), y: y.rounded(), width: (10.0 * scale).rounded(), height: (10.0 * scale).rounded())
        cg.fill(rect)
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in specs {
    let rep = renderIcon(px: px)
    let data = rep.representation(using: .png, properties: [:])!
    try data.write(to: outDir.appendingPathComponent(name))
}
