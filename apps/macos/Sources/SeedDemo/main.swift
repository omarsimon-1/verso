import AppKit
import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import VersoCore

// MARK: - Varied Monochrome-Friendly Photo Generators (10 distinct scenes)

func withBitmapContext(width: Int, height: Int, _ draw: (CGContext, CGFloat, CGFloat) -> Void) -> Data {
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    draw(ctx, CGFloat(width), CGFloat(height))
    let cg = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cg)
    return rep.representation(using: .png, properties: [:])!
}

/// Converts a system Desktop Picture into a resized monochrome-friendly photo (HEIC or JPEG).
func deriveSystemWallpaper(path: String, asHEIC: Bool, maxWidth: Int = 1100) -> Data? {
    let url = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: url.path),
          let src = CGImageSourceCreateWithURL(url as CFURL, nil)
    else { return nil }
    let opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxWidth,
    ]
    guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
    let ci = CIImage(cgImage: thumb)
    let mono = ci.applyingFilter("CIPhotoEffectNoir")
    let ciCtx = CIContext()
    let cropH = min(mono.extent.height, mono.extent.width * 0.56)
    let cropRect = CGRect(
        x: mono.extent.minX,
        y: mono.extent.midY - cropH / 2,
        width: mono.extent.width,
        height: cropH
    )
    guard let outCG = ciCtx.createCGImage(mono, from: cropRect) else { return nil }
    let buf = NSMutableData()
    let uti = (asHEIC ? UTType.heic.identifier : UTType.jpeg.identifier) as CFString
    guard let dest = CGImageDestinationCreateWithData(buf, uti, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, outCG, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return buf as Data
}

/// 1. Coastal harbour morning with sailboat and shimmering water
func renderHarbourMorning() -> Data {
    withBitmapContext(width: 1120, height: 600) { ctx, w, h in
        let cs = CGColorSpaceCreateDeviceRGB()
        let sky = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.82, alpha: 1), CGColor(gray: 0.58, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: h * 0.28), options: [])

        let sun = CGPoint(x: w * 0.67, y: h * 0.64)
        let glow = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.99, alpha: 0.8), CGColor(gray: 0.90, alpha: 0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: sun, startRadius: 6, endCenter: sun, endRadius: w * 0.24, options: [])
        ctx.setFillColor(CGColor(gray: 0.98, alpha: 0.95))
        ctx.fillEllipse(in: CGRect(x: sun.x - 24, y: sun.y - 24, width: 48, height: 48))

        for (baseY, amp, freq, phase, gray) in [
            (0.50, 0.08, 2.2, 0.2, 0.56),
            (0.41, 0.09, 3.1, 1.5, 0.39),
            (0.32, 0.07, 4.0, 2.9, 0.24),
        ] as [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] {
            let p = CGMutablePath()
            p.move(to: .zero)
            p.addLine(to: CGPoint(x: 0, y: h * baseY))
            for i in 0...80 {
                let t = CGFloat(i) / 80.0
                let y = h * (baseY + sin(t * .pi * freq + phase) * amp + cos(t * .pi * freq * 1.9) * amp * 0.35)
                p.addLine(to: CGPoint(x: t * w, y: y))
            }
            p.addLine(to: CGPoint(x: w, y: 0))
            p.closeSubpath()
            ctx.setFillColor(CGColor(gray: gray, alpha: 1))
            ctx.addPath(p)
            ctx.fillPath()
        }

        let waterH = h * 0.28
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: 0, width: w, height: waterH))
        let wg = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.14, alpha: 1), CGColor(gray: 0.07, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(wg, start: CGPoint(x: 0, y: waterH), end: CGPoint(x: 0, y: 0), options: [])
        ctx.setFillColor(CGColor(gray: 0.86, alpha: 0.35))
        for i in 0..<22 {
            let fy = waterH - CGFloat(i) * (waterH / 24.0) - 6
            let rw = max(10, (18 + CGFloat(i) * 4.5) * (0.6 + 0.4 * sin(CGFloat(i) * 1.7)))
            ctx.fill(CGRect(x: sun.x - rw / 2 + sin(CGFloat(i) * 2.3) * 14, y: fy, width: rw, height: 1.6))
        }
        ctx.restoreGState()

        let bx = w * 0.33, by = waterH - 12
        ctx.setFillColor(CGColor(gray: 0.05, alpha: 1))
        let hull = CGMutablePath()
        hull.move(to: CGPoint(x: bx - 16, y: by + 4))
        hull.addLine(to: CGPoint(x: bx + 18, y: by + 4))
        hull.addLine(to: CGPoint(x: bx + 12, y: by - 3))
        hull.addLine(to: CGPoint(x: bx - 12, y: by - 3))
        hull.closeSubpath()
        ctx.addPath(hull)
        ctx.fillPath()
        let sail = CGMutablePath()
        sail.move(to: CGPoint(x: bx - 2, y: by + 6))
        sail.addLine(to: CGPoint(x: bx - 2, y: by + 36))
        sail.addLine(to: CGPoint(x: bx + 15, y: by + 6))
        sail.closeSubpath()
        ctx.addPath(sail)
        ctx.fillPath()
    }
}

/// 2. Architectural stone archway with afternoon light shaft
func renderArchwayLight() -> Data {
    withBitmapContext(width: 1120, height: 640) { ctx, w, h in
        let cs = CGColorSpaceCreateDeviceRGB()
        let bg = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.16, alpha: 1), CGColor(gray: 0.09, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])

        // Floor plane
        ctx.setFillColor(CGColor(gray: 0.13, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.26))

        // Bright sunlit courtyard through tall arch
        let archW = w * 0.34
        let archX = w * 0.33
        let archRect = CGRect(x: archX, y: h * 0.24, width: archW, height: h * 0.62)
        let arch = CGMutablePath()
        arch.move(to: CGPoint(x: archRect.minX, y: archRect.minY))
        arch.addLine(to: CGPoint(x: archRect.minX, y: archRect.maxY - archW / 2))
        arch.addArc(center: CGPoint(x: archRect.midX, y: archRect.maxY - archW / 2), radius: archW / 2, startAngle: .pi, endAngle: 0, clockwise: true)
        arch.addLine(to: CGPoint(x: archRect.maxX, y: archRect.minY))
        arch.closeSubpath()

        ctx.saveGState()
        ctx.addPath(arch)
        ctx.clip()
        let court = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.94, alpha: 1), CGColor(gray: 0.72, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(court, start: CGPoint(x: archRect.midX, y: archRect.maxY), end: CGPoint(x: archRect.midX, y: archRect.minY), options: [])
        ctx.restoreGState()

        // Diagonal sunlight pool cast across dark floor
        let beam = CGMutablePath()
        beam.move(to: CGPoint(x: archRect.minX, y: archRect.minY))
        beam.addLine(to: CGPoint(x: archRect.maxX, y: archRect.minY))
        beam.addLine(to: CGPoint(x: archRect.maxX + w * 0.24, y: 0))
        beam.addLine(to: CGPoint(x: archRect.minX + w * 0.08, y: 0))
        beam.closeSubpath()
        ctx.saveGState()
        ctx.addPath(beam)
        ctx.clip()
        let beamGrad = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.85, alpha: 0.55), CGColor(gray: 0.45, alpha: 0.08)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(beamGrad, start: CGPoint(x: archRect.midX, y: archRect.minY), end: CGPoint(x: archRect.maxX + w * 0.16, y: 0), options: [])
        ctx.restoreGState()

        // Subtle stone block lines on wall
        ctx.setStrokeColor(CGColor(gray: 0.26, alpha: 0.35))
        ctx.setLineWidth(1)
        for row in 1..<8 {
            let y = h * 0.26 + CGFloat(row) * (h * 0.10)
            ctx.move(to: CGPoint(x: 0, y: y))
            ctx.addLine(to: CGPoint(x: archRect.minX, y: y))
            ctx.move(to: CGPoint(x: archRect.maxX, y: y))
            ctx.addLine(to: CGPoint(x: w, y: y))
        }
        ctx.strokePath()
    }
}

/// 3. Tall coastal pines emerging from dense morning mist
func renderPineMist() -> Data {
    withBitmapContext(width: 1120, height: 620) { ctx, w, h in
        let cs = CGColorSpaceCreateDeviceRGB()
        let fog = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.90, alpha: 1), CGColor(gray: 0.72, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(fog, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: 0), options: [])

        func drawPine(x: CGFloat, baseY: CGFloat, height: CGFloat, width: CGFloat, gray: CGFloat) {
            ctx.setFillColor(CGColor(gray: gray, alpha: 1))
            // Trunk
            ctx.fill(CGRect(x: x - width * 0.06, y: baseY, width: width * 0.12, height: height * 0.85))
            // Layered branches
            let tiers = 7
            for t in 0..<tiers {
                let frac = CGFloat(t) / CGFloat(tiers)
                let ty = baseY + height * (0.18 + frac * 0.78)
                let tw = width * (1.0 - frac * 0.78)
                let th = height * 0.22
                let tri = CGMutablePath()
                tri.move(to: CGPoint(x: x, y: ty + th))
                tri.addLine(to: CGPoint(x: x - tw * 0.5, y: ty))
                tri.addLine(to: CGPoint(x: x + tw * 0.5, y: ty))
                tri.closeSubpath()
                ctx.addPath(tri)
                ctx.fillPath()
            }
        }

        // Far faint trees
        for i in 0..<18 {
            let x = CGFloat(i) * (w / 17.0) + sin(CGFloat(i) * 3.1) * 18
            let th = h * (0.42 + 0.14 * abs(sin(CGFloat(i) * 1.9)))
            drawPine(x: x, baseY: h * 0.18, height: th, width: 62, gray: 0.62)
        }
        // Mist band
        let mist1 = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.88, alpha: 0.80), CGColor(gray: 0.88, alpha: 0)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(mist1, start: CGPoint(x: 0, y: h * 0.12), end: CGPoint(x: 0, y: h * 0.55), options: [])

        // Midground trees
        for i in 0..<11 {
            let x = CGFloat(i) * (w / 10.0) + cos(CGFloat(i) * 2.4) * 26
            let th = h * (0.55 + 0.18 * abs(cos(CGFloat(i) * 1.4)))
            drawPine(x: x, baseY: h * 0.06, height: th, width: 92, gray: 0.34)
        }
        // Foreground silhouettes
        for (fx, fh, fw) in [(0.12, 0.78, 130.0), (0.84, 0.82, 145.0), (0.94, 0.68, 115.0)] as [(CGFloat, CGFloat, CGFloat)] {
            drawPine(x: w * fx, baseY: 0, height: h * fh, width: fw, gray: 0.14)
        }
        ctx.setFillColor(CGColor(gray: 0.12, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.08))
    }
}

/// 4. Rainy night window with soft bokeh lights
func renderRainWindow() -> Data {
    withBitmapContext(width: 1120, height: 620) { ctx, w, h in
        let cs = CGColorSpaceCreateDeviceRGB()
        let bg = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.10, alpha: 1), CGColor(gray: 0.20, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: 0), options: [])

        // Out-of-focus streetlamp bokeh circles
        let bokeh: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (0.18, 0.56, 66, 0.28), (0.31, 0.44, 42, 0.36), (0.48, 0.52, 82, 0.22),
            (0.62, 0.39, 52, 0.34), (0.76, 0.58, 70, 0.26), (0.85, 0.42, 38, 0.38),
            (0.24, 0.28, 30, 0.20), (0.55, 0.26, 46, 0.22), (0.71, 0.25, 34, 0.25),
        ]
        for (bx, by, r, a) in bokeh {
            let c = CGPoint(x: w * bx, y: h * by)
            let g = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.96, alpha: a), CGColor(gray: 0.90, alpha: 0)] as CFArray, locations: [0, 1])!
            ctx.drawRadialGradient(g, startCenter: c, startRadius: 2, endCenter: c, endRadius: r, options: [])
        }

        // Window mullion bars
        ctx.setFillColor(CGColor(gray: 0.05, alpha: 0.92))
        ctx.fill(CGRect(x: w * 0.485, y: 0, width: 18, height: h))
        ctx.fill(CGRect(x: 0, y: h * 0.46, width: w, height: 14))

        // Crisp rain streaks and droplets on glass
        ctx.setStrokeColor(CGColor(gray: 0.88, alpha: 0.22))
        ctx.setLineWidth(1.2)
        for i in 0..<75 {
            let rx = fmod(CGFloat(i * 97 + 41), w)
            let ry = fmod(CGFloat(i * 131 + 29), h)
            let len: CGFloat = 18 + CGFloat(i % 5) * 12
            ctx.move(to: CGPoint(x: rx, y: ry))
            ctx.addLine(to: CGPoint(x: rx - 4, y: ry - len))
            ctx.strokePath()
            ctx.setFillColor(CGColor(gray: 0.94, alpha: 0.35))
            ctx.fillEllipse(in: CGRect(x: rx - 6, y: ry - len - 3, width: 4.5, height: 4.5))
        }
    }
}

/// 5. Quiet midnight desk lamp with open journal and mug
func renderDeskLamp() -> Data {
    withBitmapContext(width: 1120, height: 620) { ctx, w, h in
        let cs = CGColorSpaceCreateDeviceRGB()
        ctx.setFillColor(CGColor(gray: 0.08, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        // Desk surface
        ctx.setFillColor(CGColor(gray: 0.14, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.36))

        // Warm-grey cone of light
        let cone = CGMutablePath()
        cone.move(to: CGPoint(x: w * 0.33, y: h * 0.72))
        cone.addLine(to: CGPoint(x: w * 0.41, y: h * 0.72))
        cone.addLine(to: CGPoint(x: w * 0.72, y: h * 0.10))
        cone.addLine(to: CGPoint(x: w * 0.14, y: h * 0.10))
        cone.closeSubpath()
        ctx.saveGState()
        ctx.addPath(cone)
        ctx.clip()
        let light = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.96, alpha: 0.55), CGColor(gray: 0.82, alpha: 0.04)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(light, start: CGPoint(x: w * 0.37, y: h * 0.72), end: CGPoint(x: w * 0.42, y: h * 0.10), options: [])
        ctx.restoreGState()

        // Lamp stand and shade
        ctx.setStrokeColor(CGColor(gray: 0.30, alpha: 1))
        ctx.setLineWidth(6)
        ctx.move(to: CGPoint(x: w * 0.24, y: h * 0.24))
        ctx.addLine(to: CGPoint(x: w * 0.28, y: h * 0.78))
        ctx.addLine(to: CGPoint(x: w * 0.37, y: h * 0.75))
        ctx.strokePath()
        ctx.setFillColor(CGColor(gray: 0.22, alpha: 1))
        ctx.fill(CGRect(x: w * 0.19, y: h * 0.22, width: 96, height: 14))
        let shade = CGMutablePath()
        shade.move(to: CGPoint(x: w * 0.34, y: h * 0.78))
        shade.addLine(to: CGPoint(x: w * 0.40, y: h * 0.78))
        shade.addLine(to: CGPoint(x: w * 0.43, y: h * 0.70))
        shade.addLine(to: CGPoint(x: w * 0.31, y: h * 0.70))
        shade.closeSubpath()
        ctx.addPath(shade)
        ctx.fillPath()

        // Open notebook pages under light
        ctx.setFillColor(CGColor(gray: 0.84, alpha: 0.92))
        ctx.fill(CGRect(x: w * 0.34, y: h * 0.18, width: 220, height: 22))
        ctx.setFillColor(CGColor(gray: 0.48, alpha: 1))
        ctx.fill(CGRect(x: w * 0.34 + 109, y: h * 0.18, width: 2, height: 22))

        // Ceramic mug
        ctx.setFillColor(CGColor(gray: 0.56, alpha: 1))
        ctx.fill(CGRect(x: w * 0.62, y: h * 0.19, width: 42, height: 50))
        ctx.setStrokeColor(CGColor(gray: 0.56, alpha: 1))
        ctx.setLineWidth(5)
        ctx.strokeEllipse(in: CGRect(x: w * 0.62 + 34, y: h * 0.19 + 10, width: 18, height: 28))
    }
}

/// 6. Receding wooden pier pilings in calm coastal fog
func renderPierPilings() -> Data {
    withBitmapContext(width: 1120, height: 600) { ctx, w, h in
        let cs = CGColorSpaceCreateDeviceRGB()
        let bg = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.88, alpha: 1), CGColor(gray: 0.74, alpha: 1), CGColor(gray: 0.82, alpha: 1)] as CFArray, locations: [0, 0.48, 1])!
        ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: 0), options: [])

        // Faint horizon line
        ctx.setStrokeColor(CGColor(gray: 0.65, alpha: 0.5))
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: 0, y: h * 0.50))
        ctx.addLine(to: CGPoint(x: w, y: h * 0.50))
        ctx.strokePath()

        // Perspective pairs of timber pilings receding to center vanishing point
        let vp = CGPoint(x: w * 0.52, y: h * 0.50)
        for i in stride(from: 9, through: 0, by: -1) {
            let depth = pow(0.76, CGFloat(i))
            let spread = w * 0.32 * depth
            let baseY = vp.y - h * 0.38 * depth
            let postH = h * 0.42 * depth
            let postW = max(3, 28 * depth)
            let gray = 0.72 - 0.56 * depth

            for sign in [-1.0, 1.0] as [CGFloat] {
                let px = vp.x + sign * spread
                // Reflection in water
                ctx.setFillColor(CGColor(gray: gray + 0.16, alpha: 0.35))
                ctx.fill(CGRect(x: px - postW / 2, y: baseY - postH * 0.55, width: postW, height: postH * 0.55))
                // Post
                ctx.setFillColor(CGColor(gray: gray, alpha: 1))
                ctx.fill(CGRect(x: px - postW / 2, y: baseY, width: postW, height: postH))
            }
        }
    }
}

/// 7. Winding alpine mountain switchback under overcast sky
func renderAlpineSwitchback() -> Data {
    withBitmapContext(width: 1120, height: 620) { ctx, w, h in
        let cs = CGColorSpaceCreateDeviceRGB()
        let sky = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.70, alpha: 1), CGColor(gray: 0.86, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: h * 0.45), options: [])

        // Sharp angular alpine slope
        let slope = CGMutablePath()
        slope.move(to: .zero)
        slope.addLine(to: CGPoint(x: 0, y: h * 0.72))
        slope.addLine(to: CGPoint(x: w * 0.36, y: h * 0.56))
        slope.addLine(to: CGPoint(x: w * 0.68, y: h * 0.78))
        slope.addLine(to: CGPoint(x: w, y: h * 0.62))
        slope.addLine(to: CGPoint(x: w, y: 0))
        slope.closeSubpath()
        ctx.setFillColor(CGColor(gray: 0.22, alpha: 1))
        ctx.addPath(slope)
        ctx.fillPath()

        // Ribbon switchback road climbing the slope
        let road = CGMutablePath()
        road.move(to: CGPoint(x: w * 0.12, y: 0))
        road.addCurve(to: CGPoint(x: w * 0.76, y: h * 0.22), control1: CGPoint(x: w * 0.45, y: h * 0.08), control2: CGPoint(x: w * 0.85, y: h * 0.12))
        road.addCurve(to: CGPoint(x: w * 0.28, y: h * 0.42), control1: CGPoint(x: w * 0.65, y: h * 0.34), control2: CGPoint(x: w * 0.18, y: h * 0.32))
        road.addCurve(to: CGPoint(x: w * 0.66, y: h * 0.58), control1: CGPoint(x: w * 0.40, y: h * 0.52), control2: CGPoint(x: w * 0.58, y: h * 0.52))
        ctx.setStrokeColor(CGColor(gray: 0.78, alpha: 0.9))
        ctx.setLineWidth(14)
        ctx.setLineCap(.round)
        ctx.addPath(road)
        ctx.strokePath()
        ctx.setStrokeColor(CGColor(gray: 0.32, alpha: 0.7))
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [10, 10])
        ctx.addPath(road)
        ctx.strokePath()
    }
}

/// 8. Crisp botanical branch shadows on pale plaster wall
func renderBotanicalShadow() -> Data {
    withBitmapContext(width: 1120, height: 620) { ctx, w, h in
        let cs = CGColorSpaceCreateDeviceRGB()
        let wall = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.93, alpha: 1), CGColor(gray: 0.80, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(wall, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])

        // Window frame shadow diagonal
        ctx.setFillColor(CGColor(gray: 0.45, alpha: 0.18))
        let diag = CGMutablePath()
        diag.move(to: CGPoint(x: 0, y: h * 0.72))
        diag.addLine(to: CGPoint(x: w, y: h * 0.42))
        diag.addLine(to: CGPoint(x: w, y: h * 0.36))
        diag.addLine(to: CGPoint(x: 0, y: h * 0.66))
        diag.closeSubpath()
        ctx.addPath(diag)
        ctx.fillPath()

        // Branch & elongated olive-like leaf shadows
        ctx.setStrokeColor(CGColor(gray: 0.28, alpha: 0.45))
        ctx.setLineWidth(7)
        ctx.move(to: CGPoint(x: w * 0.08, y: h * 0.10))
        ctx.addQuadCurve(to: CGPoint(x: w * 0.78, y: h * 0.82), control: CGPoint(x: w * 0.45, y: h * 0.36))
        ctx.strokePath()

        ctx.setFillColor(CGColor(gray: 0.26, alpha: 0.38))
        for i in 0..<14 {
            let t = 0.14 + CGFloat(i) * 0.06
            let bx = w * (0.08 + t * 0.70)
            let by = h * (0.10 + t * t * 0.72)
            let angle: CGFloat = (i % 2 == 0) ? 0.55 : -1.15
            ctx.saveGState()
            ctx.translateBy(x: bx, y: by)
            ctx.rotate(by: angle)
            ctx.fillEllipse(in: CGRect(x: 0, y: -12, width: 88, height: 24))
            ctx.restoreGState()
        }
    }
}

/// 9. Crescent moon over night ocean swell & distant headland
func renderMoonTide() -> Data {
    withBitmapContext(width: 1120, height: 600) { ctx, w, h in
        let cs = CGColorSpaceCreateDeviceRGB()
        let sky = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.06, alpha: 1), CGColor(gray: 0.16, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: h * 0.35), options: [])

        // Quiet stars
        ctx.setFillColor(CGColor(gray: 0.90, alpha: 0.55))
        for i in 0..<45 {
            let sx = fmod(CGFloat(i * 173 + 67), w)
            let sy = h * 0.42 + fmod(CGFloat(i * 89 + 31), h * 0.54)
            let sr: CGFloat = (i % 5 == 0) ? 2.2 : 1.3
            ctx.fillEllipse(in: CGRect(x: sx, y: sy, width: sr, height: sr))
        }

        // Crescent moon
        let mc = CGPoint(x: w * 0.74, y: h * 0.72)
        ctx.setFillColor(CGColor(gray: 0.95, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: mc.x - 24, y: mc.y - 24, width: 48, height: 48))
        ctx.setFillColor(CGColor(gray: 0.09, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: mc.x - 14, y: mc.y - 20, width: 44, height: 44))

        // Ocean waves
        ctx.setFillColor(CGColor(gray: 0.08, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.35))
        ctx.setStrokeColor(CGColor(gray: 0.58, alpha: 0.25))
        ctx.setLineWidth(1.5)
        for row in 0..<12 {
            let y = h * 0.04 + CGFloat(row) * (h * 0.026)
            ctx.move(to: CGPoint(x: 0, y: y))
            for step in 1...40 {
                let x = CGFloat(step) * (w / 40.0)
                ctx.addLine(to: CGPoint(x: x, y: y + sin(x * 0.02 + CGFloat(row)) * 3.5))
            }
            ctx.strokePath()
        }
    }
}

// MARK: - Short Playable H.264 MP4 Generators

func generateShortMP4(to url: URL, variant: Int) throws {
    try? FileManager.default.removeItem(at: url)
    let width = 640
    let height = 360
    let fps: Int32 = 24
    let frameCount = 48

    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
    ])
    input.expectsMediaDataInRealTime = false
    let attrs: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attrs)
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)

    let cs = CGColorSpaceCreateDeviceRGB()
    for frame in 0..<frameCount {
        while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
        var pbOpt: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pbOpt)
        guard let pb = pbOpt else { continue }
        CVPixelBufferLockBaseAddress(pb, [])
        if let base = CVPixelBufferGetBaseAddress(pb) {
            let bpr = CVPixelBufferGetBytesPerRow(pb)
            let bi = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            if let ctx = CGContext(data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bpr, space: cs, bitmapInfo: bi) {
                let t = CGFloat(frame) / CGFloat(frameCount)
                let w = CGFloat(width), h = CGFloat(height)

                if variant == 0 {
                    // Drifting harbour boat
                    ctx.setFillColor(CGColor(gray: 0.14, alpha: 1))
                    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                    ctx.setFillColor(CGColor(gray: 0.60, alpha: 1))
                    ctx.fill(CGRect(x: 0, y: h * 0.45, width: w, height: h * 0.55))
                    ctx.setFillColor(CGColor(gray: 0.85, alpha: 0.45))
                    for i in 0..<18 {
                        let y = h * 0.05 + CGFloat(i) * (h * 0.38 / 18.0)
                        let dx = sin(t * .pi * 2 + CGFloat(i) * 0.7) * 28
                        ctx.fill(CGRect(x: w * 0.5 - 30 + dx, y: y, width: 60 + CGFloat(i % 3) * 18, height: 2))
                    }
                    let bx = w * (0.20 + t * 0.55)
                    let by = h * 0.43 + sin(t * .pi * 4) * 2.5
                    ctx.setFillColor(CGColor(gray: 0.06, alpha: 1))
                    ctx.fill(CGRect(x: bx - 16, y: by - 4, width: 32, height: 7))
                    let sail = CGMutablePath()
                    sail.move(to: CGPoint(x: bx - 2, y: by + 4))
                    sail.addLine(to: CGPoint(x: bx - 2, y: by + 30))
                    sail.addLine(to: CGPoint(x: bx + 14, y: by + 4))
                    sail.closeSubpath()
                    ctx.addPath(sail)
                    ctx.fillPath()
                } else {
                    // Expanding concentric raindrop ripples on dark pond
                    ctx.setFillColor(CGColor(gray: 0.10, alpha: 1))
                    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                    let drops: [(CGFloat, CGFloat, CGFloat)] = [
                        (0.28, 0.44, 0.0), (0.62, 0.58, 0.25), (0.45, 0.30, 0.5),
                        (0.75, 0.36, 0.72), (0.20, 0.68, 0.85),
                    ]
                    for (dx, dy, phase) in drops {
                        let age = fmod(t + phase, 1.0)
                        let rx = 10 + age * 110
                        let ry = rx * 0.42
                        let alpha = (1.0 - age) * 0.65
                        ctx.setStrokeColor(CGColor(gray: 0.86, alpha: alpha))
                        ctx.setLineWidth(1.5)
                        ctx.strokeEllipse(in: CGRect(x: w * dx - rx, y: h * dy - ry, width: rx * 2, height: ry * 2))
                    }
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
    }

    input.markAsFinished()
    let sem = DispatchSemaphore(value: 0)
    writer.finishWriting { sem.signal() }
    sem.wait()
}

// MARK: - Seed Demo Vault

let outPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : (NSHomeDirectory() + "/Sites/verso/demo-vault")
let password = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "verso-demo"

let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
try? FileManager.default.removeItem(at: outDir)

let vault = try VersoVault.create(at: outDir, password: password)

// 10 genuinely distinct photos (including system-derived monochrome HEIC + JPEG)
let pHarbour = try vault.importMedia(bytes: renderHarbourMorning(), name: "harbour-morning.png", ext: "png", video: false)
let pSonomaHills: VersoMedia = {
    if let data = deriveSystemWallpaper(path: "/System/Library/Desktop Pictures/Sonoma.heic", asHEIC: false) {
        return try! vault.importMedia(bytes: data, name: "sonoma-hills.jpg", ext: "jpg", video: false)
    }
    return try! vault.importMedia(bytes: renderAlpineSwitchback(), name: "valley-ridge.png", ext: "png", video: false)
}()
let pSonomaHorizon: VersoMedia = {
    if let data = deriveSystemWallpaper(path: "/System/Library/Desktop Pictures/.wallpapers/Sonoma Horizon/Sonoma Horizon.heic", asHEIC: true) {
        return try! vault.importMedia(bytes: data, name: "horizon-dusk.heic", ext: "heic", video: false)
    }
    return try! vault.importMedia(bytes: renderMoonTide(), name: "horizon-dusk.png", ext: "png", video: false)
}()
let pArchway = try vault.importMedia(bytes: renderArchwayLight(), name: "courtyard-arch.png", ext: "png", video: false)
let pPines = try vault.importMedia(bytes: renderPineMist(), name: "cedar-fog.png", ext: "png", video: false)
let pRainWindow = try vault.importMedia(bytes: renderRainWindow(), name: "rain-glass.png", ext: "png", video: false)
let pDeskLamp = try vault.importMedia(bytes: renderDeskLamp(), name: "late-desk.png", ext: "png", video: false)
let pPier = try vault.importMedia(bytes: renderPierPilings(), name: "old-pier.png", ext: "png", video: false)
let pSwitchback = try vault.importMedia(bytes: renderAlpineSwitchback(), name: "north-pass.png", ext: "png", video: false)
let pBotanical = try vault.importMedia(bytes: renderBotanicalShadow(), name: "afternoon-wall.png", ext: "png", video: false)
let pMoon = try vault.importMedia(bytes: renderMoonTide(), name: "crescent-tide.png", ext: "png", video: false)

let tmpVid1 = FileManager.default.temporaryDirectory.appendingPathComponent("verso-demo-boats.mp4")
let tmpVid2 = FileManager.default.temporaryDirectory.appendingPathComponent("verso-demo-rain.mp4")
try generateShortMP4(to: tmpVid1, variant: 0)
try generateShortMP4(to: tmpVid2, variant: 1)
let rawClip1 = try vault.importMedia(from: tmpVid1)
let rawClip2 = try vault.importMedia(from: tmpVid2)
try? FileManager.default.removeItem(at: tmpVid1)
try? FileManager.default.removeItem(at: tmpVid2)
let clipBoats = VersoMedia(file: rawClip1.file, name: "boats.mp4", video: true)
let clipRain = VersoMedia(file: rawClip2.file, name: "rain-pond.mp4", video: true)

let today = VersoDayKey.today()
var seq = 0

@MainActor
func addEntry(day: VersoDayKey, hour: Int, minute: Int, text: String, media: [VersoMedia] = []) throws {
    seq += 1
    var comps = DateComponents()
    comps.year = day.year
    comps.month = day.month
    comps.day = day.day
    comps.hour = hour
    comps.minute = minute
    comps.second = seq % 50
    let date = Calendar.current.date(from: comps) ?? Date()
    let id = String(format: "%04d%02d%02dT%02d%02d%02d%03d", day.year, day.month, day.day, hour, minute, seq % 50, (seq * 17) % 1000)
    let entry = VersoEntry(
        id: id,
        created: VersoEntry.formatLocalRFC3339(date),
        text: text,
        media: media,
        private: false
    )
    try vault.saveEntry(entry)
}

// 3 "On this day" hits from 2025 (plus 2024 on today so today shows a rich memory line)
try addEntry(
    day: VersoDayKey(year: today.year - 1, month: today.month, day: today.day),
    hour: 20,
    minute: 5,
    text: "First frost, and the long drive north. Stopped at the overlook above the inlet until the heater fogged the windshield."
)
try addEntry(
    day: VersoDayKey(year: today.year - 1, month: today.adding(days: -1).month, day: today.adding(days: -1).day),
    hour: 19,
    minute: 40,
    text: "Packed the wool sweaters and drove down to the coast before the storm rolled in."
)
try addEntry(
    day: VersoDayKey(year: today.year - 1, month: today.adding(days: -3).month, day: today.adding(days: -3).day),
    hour: 21,
    minute: 15,
    text: "Thanksgiving week quiet — baked sourdough for the first time in a year."
)

// ~7.5 weeks (52 days) of lived-in entries with gaps:
// Longest streak: 13 consecutive days (daysAgo 42..30)
// Current streak: 6 consecutive days (daysAgo 5..0, including today)
let schedule: [(daysAgo: Int, h: Int, m: Int, text: String, media: [VersoMedia])] = [
    // Early October warm-up
    (52, 21, 10, "Picked up a fountain pen again after two years of keyboards. Still faster to think here, though.", []),
    (50, 8, 15, "# October light\nThe courtyard shadow hits the floor at a sharper angle every week now.", [pArchway]),
    (47, 22, 5, "Left the phone in the hallway before ten. The bedroom feels twice as quiet.", []),
    (45, 9, 0, "Crisp air on the walk down to the bakery. Bought rye and two Comice pears.", []),

    // 13-day longest streak (daysAgo 42 down to 30)
    (42, 7, 45, "Decided to write five honest lines every day for two weeks without editing myself.", []),
    (41, 20, 30, "Re-read an old notebook from three years ago. Half the things I worried about never happened; the rest solved themselves.", []),
    (40, 18, 20, "Long call with Elena about the studio lease. She thinks we should sign for two years instead of one.", []),
    (39, 7, 50, "## Early tide\nCaught the fog lifting off the cedar ridge before the commuters arrived.\n> Notice the small things first.", [pPines]),
    (38, 21, 5, "Cooked lentils with rosemary and burnt the garlic on the first try. Second pan turned out fine.", []),
    (37, 20, 12, "Rain drumming on the glass all evening. Watched the streetlamps blur from the kitchen.", [pRainWindow]),
    (36, 9, 18, "Fixed the squeaky hinge on the pantry door. Funny how a ten-minute job can sit on a list for four months.", []),
    (35, 13, 10, "Met Sam at the harbour café. Sketched out the winter trip on the back of a receipt.", []),
    (35, 22, 14, "Came back to the desk late and typed out the chapter outline before it vanished.", [pDeskLamp]),
    (34, 19, 40, "Walked five miles without headphones. Came back with the opening paragraph already written in my head.", []),
    (33, 8, 35, "## Notes from the draft\n- cut the first two pages\n- keep the kitchen scene\n- check `ferry` winter schedule", []),
    (32, 21, 55, "Tired in a good way. Sanded the oak bench until my forearms ached.", []),
    (31, 16, 45, "Drove up the northern switchback before the clouds dropped below the pass.", [pSwitchback]),
    (30, 21, 48, "Finished the book I started in September. Sat with the last chapter for twenty minutes.", []),

    // Gap (daysAgo 29, 28) — travelling
    (27, 10, 10, "Sunday slow morning after getting back from the coast. Pancakes, bitter coffee, nowhere to be until noon.", []),
    (25, 20, 18, "A hard conversation that went better than the three versions I rehearsed in the shower.", []),
    (24, 15, 20, "Afternoon shadows across the plaster wall while reading on the floor.", [pBotanical]),
    (22, 21, 30, "Planted the last of the bulbs along the fence line. Nothing to show for it until spring.", []),
    (20, 17, 45, "Walked out past the old timber pilings before sunset. Water was completely flat.", [pPier]),

    // Mid-November stretch with a private section
    (17, 19, 55, "Back at my own desk after two days on the road.", []),
    (16, 18, 30, "Took the valley road home over the hills; stopped twice just to look back.", [pSonomaHills]),
    (15, 21, 10, "Called home. Everyone is fine, which is the whole of the news.", []),
    (14, 8, 45, "First properly cold morning. Found the heavy wool coat in the hall closet.\n***\n<!--private-->\nThinking seriously about stepping back from the advisory board in January. Need a clean calendar next year.", []),
    (12, 22, 5, "Wrote three pages and kept one. That one is good.", []),
    (10, 20, 40, "Clear night over the bay. Crescent moon low above the headland.", [pMoon]),
    (9, 17, 15, "Low horizon glow after the front moved east.", [pSonomaHorizon]),

    // Gap (daysAgo 8, 7, 6)
    // Current 6-day streak (daysAgo 5 down to 0)
    (5, 21, 12, "Dinner with Sam. We talked about the move for the first time in months.\n***\n<!--private-->\nStill unsure whether leaving the city next autumn is brave or just restless.", []),
    (4, 18, 40, "Rain all afternoon. Recorded a short clip of the pond ripples from the porch.", [clipRain]),
    (3, 8, 25, "Up early. The house is quiet at six in a way it never is at nine.", []),
    (3, 20, 50, "Finished the draft and sent it before I could talk myself out of it.", []),
    (2, 16, 20, "Slow day. Read for an hour in the afternoon and did not feel guilty about it.", []),

    // Yesterday (daysAgo 1): flagship photo + video day (cleanly framed for media.png!)
    (1, 8, 15, "Early walk along the harbour wall before the ferry arrived. The mist sat just above the dark water.", [pHarbour]),
    (1, 13, 15, "Came back down to the harbour at lunch and took a short clip of the boats coming in.", [clipBoats]),
]

for item in schedule {
    try addEntry(day: today.adding(days: -item.daysAgo), hour: item.h, minute: item.m, text: item.text, media: item.media)
}

// Today (daysAgo 0): clean, serene writing page with rich formatting + two entries
try addEntry(
    day: today,
    hour: 7,
    minute: 40,
    text: "# Morning\nCoffee on the porch before anyone was up. The light on the water was *unreasonably* good, and I finally fixed the ~~gate~~ fence.\n> Write it down before it goes.\n- call Sam\n- book the `ferry`"
)
try addEntry(
    day: today,
    hour: 13,
    minute: 15,
    text: "Long walk down to the harbour at lunch. Picked up apples and dark rye on the way back."
)

vault.close()
print("Seeded rich demo vault at \(outDir.path) (password: \(password), \(seq) entries, 11 photos, 2 videos)")
