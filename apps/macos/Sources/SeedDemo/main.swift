import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import VersoCore

func renderCoastalPhoto(width: Int, height: Int, variant: Int) -> Data {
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

    let w = CGFloat(width)
    let h = CGFloat(height)

    // Atmospheric monochrome sky gradient
    let skyColors: [CGColor] = variant == 0
        ? [CGColor(gray: 0.78, alpha: 1), CGColor(gray: 0.56, alpha: 1)]
        : variant == 1
        ? [CGColor(gray: 0.85, alpha: 1), CGColor(gray: 0.65, alpha: 1)]
        : [CGColor(gray: 0.42, alpha: 1), CGColor(gray: 0.22, alpha: 1)]
    let grad = CGGradient(colorsSpace: cs, colors: skyColors as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: h * 0.30), options: [])

    // Soft sun / moon glow
    let sunCenter = CGPoint(x: w * (variant == 1 ? 0.32 : 0.68), y: h * 0.64)
    let glowGrad = CGGradient(
        colorsSpace: cs,
        colors: [CGColor(gray: 0.98, alpha: 0.75), CGColor(gray: 0.90, alpha: 0.0)] as CFArray,
        locations: [0, 1]
    )!
    ctx.drawRadialGradient(glowGrad, startCenter: sunCenter, startRadius: 6, endCenter: sunCenter, endRadius: w * 0.24, options: [])
    ctx.setFillColor(CGColor(gray: 0.97, alpha: 0.95))
    ctx.fillEllipse(in: CGRect(x: sunCenter.x - 24, y: sunCenter.y - 24, width: 48, height: 48))

    // Layered misty mountain ridges
    let ridges: [(baseY: CGFloat, amp: CGFloat, freq: CGFloat, phase: CGFloat, gray: CGFloat)] = [
        (0.50, 0.08, 2.2, CGFloat(variant) * 1.1, 0.56),
        (0.41, 0.09, 3.1, CGFloat(variant) * 1.7 + 1.4, 0.40),
        (0.32, 0.07, 4.0, CGFloat(variant) * 2.3 + 2.8, 0.24),
    ]
    for r in ridges {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: 0, y: h * r.baseY))
        let steps = 80
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let x = t * w
            let y = h * (r.baseY + sin(t * .pi * r.freq + r.phase) * r.amp + cos(t * .pi * r.freq * 1.9) * r.amp * 0.35)
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: w, y: 0))
        path.closeSubpath()
        ctx.setFillColor(CGColor(gray: r.gray, alpha: 1))
        ctx.addPath(path)
        ctx.fillPath()
    }

    // Calm dark water at bottom
    let waterH = h * 0.28
    let waterGrad = CGGradient(
        colorsSpace: cs,
        colors: [CGColor(gray: 0.14, alpha: 1), CGColor(gray: 0.07, alpha: 1)] as CFArray,
        locations: [0, 1]
    )!
    ctx.saveGState()
    ctx.clip(to: CGRect(x: 0, y: 0, width: w, height: waterH))
    ctx.drawLinearGradient(waterGrad, start: CGPoint(x: 0, y: waterH), end: CGPoint(x: 0, y: 0), options: [])

    // Shimmer lines under sun
    ctx.setFillColor(CGColor(gray: 0.85, alpha: 0.35))
    for i in 0..<22 {
        let fy = waterH - CGFloat(i) * (waterH / 24.0) - 6
        let spread = 16 + CGFloat(i) * 4.5
        let rw = max(8, spread * (0.6 + 0.4 * sin(CGFloat(i) * 1.7)))
        let rx = sunCenter.x - rw / 2 + sin(CGFloat(i) * 2.3) * 14
        ctx.fill(CGRect(x: rx, y: fy, width: rw, height: 1.6))
    }
    ctx.restoreGState()

    // Small sailboat silhouette
    if variant == 0 || variant == 2 {
        let bx = w * 0.33
        let by = waterH - 12
        ctx.setFillColor(CGColor(gray: 0.06, alpha: 1))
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
        sail.addLine(to: CGPoint(x: bx - 2, y: by + 34))
        sail.addLine(to: CGPoint(x: bx + 14, y: by + 6))
        sail.closeSubpath()
        ctx.addPath(sail)
        ctx.fillPath()
    }

    let cg = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cg)
    return rep.representation(using: .png, properties: [:])!
}

func generateShortMP4(to url: URL, variant: Int) throws {
    try? FileManager.default.removeItem(at: url)
    let width = 640
    let height = 360
    let fps: Int32 = 24
    let frameCount = 48 // 2 seconds

    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let settings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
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
        while !input.isReadyForMoreMediaData {
            Thread.sleep(forTimeInterval: 0.005)
        }
        var pbOpt: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pbOpt)
        guard let pb = pbOpt else { continue }
        CVPixelBufferLockBaseAddress(pb, [])
        if let base = CVPixelBufferGetBaseAddress(pb) {
            let bpr = CVPixelBufferGetBytesPerRow(pb)
            let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            if let ctx = CGContext(data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bpr, space: cs, bitmapInfo: bitmapInfo) {
                let t = CGFloat(frame) / CGFloat(frameCount)
                let w = CGFloat(width)
                let h = CGFloat(height)

                ctx.setFillColor(CGColor(gray: variant == 0 ? 0.14 : 0.10, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

                // Horizon band
                ctx.setFillColor(CGColor(gray: 0.58, alpha: 1))
                ctx.fill(CGRect(x: 0, y: h * 0.45, width: w, height: h * 0.55))

                // Moving water ripples
                ctx.setFillColor(CGColor(gray: 0.85, alpha: 0.45))
                for i in 0..<18 {
                    let y = h * 0.05 + CGFloat(i) * (h * 0.38 / 18.0)
                    let dx = sin(t * .pi * 2 + CGFloat(i) * 0.7) * 28
                    let rw: CGFloat = 48 + CGFloat(i % 4) * 18
                    ctx.fill(CGRect(x: w * 0.5 - rw / 2 + dx, y: y, width: rw, height: 2))
                }

                // Drifting boat silhouette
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
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        let pts = CMTime(value: CMTimeValue(frame), timescale: fps)
        adaptor.append(pb, withPresentationTime: pts)
    }

    input.markAsFinished()
    let sem = DispatchSemaphore(value: 0)
    writer.finishWriting { sem.signal() }
    sem.wait()
}

let outPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : (NSHomeDirectory() + "/Sites/verso/demo-vault")
let password = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "verso-demo"

let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
try? FileManager.default.removeItem(at: outDir)

let vault = try VersoVault.create(at: outDir, password: password)

let photo1 = try vault.importMedia(bytes: renderCoastalPhoto(width: 1040, height: 560, variant: 0), name: "harbour-morning.png", ext: "png", video: false)
let photo2 = try vault.importMedia(bytes: renderCoastalPhoto(width: 1040, height: 560, variant: 1), name: "fog-ridge.png", ext: "png", video: false)
let photo3 = try vault.importMedia(bytes: renderCoastalPhoto(width: 1040, height: 560, variant: 2), name: "dusk-crossing.png", ext: "png", video: false)

let tmpVid1 = FileManager.default.temporaryDirectory.appendingPathComponent("verso-seed-boats.mp4")
let tmpVid2 = FileManager.default.temporaryDirectory.appendingPathComponent("verso-seed-rain.mp4")
try generateShortMP4(to: tmpVid1, variant: 0)
try generateShortMP4(to: tmpVid2, variant: 1)
let clip1 = try vault.importMedia(from: tmpVid1)
let clip2 = try vault.importMedia(from: tmpVid2)
try? FileManager.default.removeItem(at: tmpVid1)
try? FileManager.default.removeItem(at: tmpVid2)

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

// "On this day" entries from 2025
let lastYear = VersoDayKey(year: today.year - 1, month: today.month, day: today.day)
try addEntry(
    day: lastYear,
    hour: 20,
    minute: 5,
    text: "First frost, and the long drive north. Stopped at the overlook above the inlet until the heater fogged the windshield."
)

// ~6 weeks of believable daily entries with streaks (12-day streak earlier + 9-day current streak)
let pastEntries: [(daysAgo: Int, h: Int, m: Int, text: String, media: [VersoMedia])] = [
    (41, 21, 15, "Started leaving the phone in the hallway before ten. The bedroom feels twice as quiet.", []),
    (40, 8, 20, "Crisp air on the walk down to the bakery. Bought rye and two pears.", []),
    (38, 19, 45, "Re-read an old notebook from three years ago. Half the things I worried about never happened; the rest solved themselves.", []),
    (36, 22, 10, "Long call with Elena about the studio lease. She thinks we should sign for two years instead of one.", []),
    (34, 7, 50, "# Early tide\nCaught the fog lifting off the ridge before the commuters arrived.\n> Notice the small things first.", [photo2]),
    (33, 20, 30, "Cooked lentils with rosemary and burnt the garlic on the first try. Second pan turned out fine.", []),
    (31, 18, 5, "Twelve-day stretch starts here, maybe — just five honest lines a day without editing myself.", []),
    (30, 21, 22, "Rain drumming on the skylight all afternoon. Sorted the bookshelf by size instead of author and immediately regretted it.", []),
    (29, 9, 12, "Fixed the squeaky hinge on the pantry door. Funny how a ten-minute job can sit on a list for four months.", []),
    (28, 20, 40, "Met Sam at the harbour café. Sketched out the winter trip on the back of a receipt.", []),
    (27, 21, 5, "Walked five miles without headphones. Came back with the opening paragraph already written in my head.", []),
    (26, 8, 35, "## Notes from the draft\n- cut the first two pages\n- keep the kitchen scene\n- check `ferry` winter schedule", []),
    (25, 22, 0, "Tired in a good way. Sanded the oak bench until my forearms ached.", []),
    (24, 19, 15, "Cold wind from the bay. Lit the small lamp on the desk at four-thirty.", []),
    (23, 21, 48, "Finished the book I started in September. Sat with the last chapter for twenty minutes.", []),
    (22, 10, 10, "Sunday slow morning. Pancakes, bitter coffee, nowhere to be until noon.", []),
    (21, 20, 18, "A hard conversation that went better than the three versions I rehearsed in the shower.", []),
    (20, 21, 30, "Planted the last of the bulbs along the fence line. Nothing to show for it until spring.", []),
    (17, 19, 55, "Skipped two evenings while travelling. Back at my own desk tonight.", []),
    (15, 20, 42, "Watched the dusk ferry cross from the pier and stayed until the lights came on.", [photo3]),
    (13, 21, 10, "Called home. Everyone is fine, which is the whole of the news.", []),
    (12, 8, 45, "First properly cold morning. Found the heavy wool coat in the hall closet.", []),
    (10, 22, 5, "Wrote three pages and kept one. That one is good.", []),
    (8, 21, 18, "Cleared the inbox down to zero and closed the laptop before six.", []),
    (7, 19, 30, "Rain all afternoon. Recorded a short clip from the porch before heading in.", [clip2]),
    (6, 6, 15, "Up early. The house is quiet at six in a way it never is at nine.", []),
    (5, 21, 12, "Dinner with Sam. We talked about the move for the first time in months.\n***\n<!--private-->\nStill unsure whether leaving the city next autumn is brave or just restless.", []),
    (4, 18, 40, "Rain all morning. Cleared the desk, cleared my head a little too.", []),
    (3, 20, 50, "Finished the draft and sent it before I could talk myself out of it.", []),
    (2, 16, 20, "Slow day. Read for an hour in the afternoon and did not feel guilty about it.", []),
    (1, 21, 11, "Long walk along the harbour wall after dinner. Decided to take the ferry out on Friday.", []),
]

for item in pastEntries {
    try addEntry(day: today.adding(days: -item.daysAgo), hour: item.h, minute: item.m, text: item.text, media: item.media)
}

// Today's finished entries (matches Linux day.png richness: heading, italic, strike, quote, bullets, code, photo + video clip)
try addEntry(
    day: today,
    hour: 7,
    minute: 40,
    text: "# Morning\nCoffee on the porch before anyone was up. The light on the water was *unreasonably* good, and I finally fixed the ~~gate~~ fence.\n> Write it down before it goes.\n- call Sam\n- book the `ferry`",
    media: [photo1]
)
try addEntry(
    day: today,
    hour: 13,
    minute: 15,
    text: "Walked down to the harbour at lunch and took a short clip of the boats coming in.",
    media: [VersoMedia(file: clip1.file, name: "boats.mp4", video: true)]
)

vault.close()
print("Seeded demo vault at \(outDir.path) (password: \(password), \(seq) entries)")
