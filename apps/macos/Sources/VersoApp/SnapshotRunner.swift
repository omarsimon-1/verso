import AppKit
import SwiftUI
import VersoCore

/// Env-gated offscreen self-screenshot mode (`VERSO_SNAPSHOT=<outdir>`).
/// Renders the real SwiftUI + AppKit views offscreen in light and dark mode, saves PNGs, and exits.
@MainActor
enum VersoSnapshotRunner {
    static func runAndExit(outputDir: URL) -> Never {
        // Initialize AppKit headless without stealing focus from the user
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        VersoFontRegistry.registerBundledFonts()

        let password = ProcessInfo.processInfo.environment["VERSO_SNAPSHOT_PASSWORD"] ?? "verso-demo"
        let vaultDir: URL = {
            if let envDir = ProcessInfo.processInfo.environment["VERSO_DIR"], !envDir.isEmpty {
                return URL(fileURLWithPath: envDir, isDirectory: true)
            }
            return URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Sites/verso/demo-vault", isDirectory: true)
        }()

        do {
            for isDark in [false, true] {
                let sub = outputDir.appendingPathComponent(isDark ? "dark" : "light", isDirectory: true)
                try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
                try renderAllScenes(vaultDir: vaultDir, password: password, isDark: isDark, to: sub)
            }
            print("VERSO_SNAPSHOT saved to \(outputDir.path)")
            exit(0)
        } catch {
            fputs("VERSO_SNAPSHOT failed: \(error)\n", stderr)
            exit(1)
        }
    }

    private static func renderAllScenes(vaultDir: URL, password: String, isDark: Bool, to outDir: URL) throws {
        let state = AppState(vaultDir: vaultDir, startIPC: false)
        state.followsSystemAppearance = false
        state.isDark = isDark
        state.fontSize = 14
        state.syncHost = ""
        state.syncStatus = ""
        state.backupDir = ""
        state.backupStatus = ""

        let windowSize = NSSize(width: 960, height: 780)

        // 1. Unlock screen
        state.pwMode = .unlock
        state.lockMessage = ""
        try snapshot(view: RootView(state: state), size: windowSize, isDark: isDark, to: outDir.appendingPathComponent("unlock.png"))

        // Open vault for unlocked scenes
        let vault = try VersoVault.open(at: vaultDir, password: password)
        let entries = try vault.loadEntries()
        state.completeUnlock(vault: vault, entries: entries, password: password)
        state.isDark = isDark
        let today = VersoDayKey.today()

        // Find a day with media (prefer today or most recent day with both image & video)
        let mediaDay: VersoDayKey = {
            let grouped = Dictionary(grouping: entries, by: \.dayKey)
            if let d = grouped.keys.sorted(by: >).first(where: { k in
                let ms = (grouped[k] ?? []).flatMap(\.media)
                return ms.contains(where: { !$0.video }) && ms.contains(where: { $0.video })
            }) {
                return d
            }
            return today
        }()

        // Find a day with rich formatting (or craft draft text on today)
        // 2. Day with photo + video (from top of page so date header + On this day + photo + video all appear)
        state.goTo(mediaDay)
        state.activeOverlay = .none
        try snapshot(view: RootView(state: state), size: windowSize, isDark: isDark, to: outDir.appendingPathComponent("media.png"), wait: 0.45, scrollOffsetY: 0)

        // 3. Today page while writing (with divider + private section)
        state.goTo(today)
        let writingDraft = """
        The ferry is booked. **Friday at nine**. Sam is coming too.
        ***
        <!--private-->
        Numbers for the quarter look better than I feared.
        """
        state.draftEntry = VersoEntry(
            id: "draft-preview",
            created: VersoEntry.formatLocalRFC3339(Date()),
            text: writingDraft,
            media: [],
            private: false
        )
        state.draftPlainTail = "The ferry is booked. Friday at nine. Sam is coming too. Numbers for the quarter look better than I feared."
        state.editorReloadToken = UUID()
        try snapshot(view: RootView(state: state), size: windowSize, isDark: isDark, to: outDir.appendingPathComponent("today.png"), wait: 0.40, scrollOffsetY: 360)

        // 4. Rich text formatting showcase (dedicated clean day)
        let fmtDay = today.adding(days: -2)
        let savedEntries = state.entries
        let fmtEntry = VersoEntry(
            id: "fmt-showcase",
            created: "\(fmtDay.isoString)T08:30:00-08:00",
            text: """
            # Morning notes
            ## Small observations
            The light on the harbour was *unreasonably* good, and I finally fixed the ~~gate~~ fence before **breakfast**.
            > Write it down before it goes.
            - call Sam about the crossing
            - pack the `kodak` roll and extra film
            ***
            <!--private-->
            Keep this section between me and the page — never sent to agents.
            """,
            media: [],
            private: false
        )
        state.entries = savedEntries.filter { $0.dayKey != fmtDay } + [fmtEntry]
        state.goTo(fmtDay)
        try snapshot(view: RootView(state: state), size: windowSize, isDark: isDark, to: outDir.appendingPathComponent("formatting.png"), wait: 0.30)
        state.entries = savedEntries

        // 5. Calendar + totals + streaks overlay
        state.goTo(today)
        state.draftEntry = VersoEntry(
            id: "draft-preview",
            created: VersoEntry.formatLocalRFC3339(Date()),
            text: writingDraft,
            media: [],
            private: false
        )
        state.editorReloadToken = UUID()
        state.toggleCalendar()
        try snapshot(view: RootView(state: state), size: windowSize, isDark: isDark, to: outDir.appendingPathComponent("calendar.png"), wait: 0.30)

        // 6. Search results overlay
        state.openSearch()
        state.updateSearch(query: "harbour")
        try snapshot(view: RootView(state: state), size: windowSize, isDark: isDark, to: outDir.appendingPathComponent("search.png"), wait: 0.30)

        // 7. Privacy mode (ticker veil showing last 12 chars)
        state.closeOverlays()
        state.draftPlainTail = "Numbers for the quarter look better than I feared."
        state.veilChars = 12
        try snapshot(view: RootView(state: state), size: windowSize, isDark: isDark, to: outDir.appendingPathComponent("privacy.png"), wait: 0.20)
        state.veilChars = nil

        // 8. Shortcuts help overlay
        state.toggleShortcuts()
        try snapshot(view: RootView(state: state), size: windowSize, isDark: isDark, to: outDir.appendingPathComponent("shortcuts.png"), wait: 0.25)
        state.closeOverlays()

        // 9. Settings window (populated with realistic sync/backup preview values)
        state.syncHost = "omarchy-desktop.tailnet"
        state.syncStatus = "Synced with omarchy-desktop.tailnet, 0 new file(s) received"
        state.backupDir = "~/Backups/Verso"
        state.backupStatus = "Backed up 24 file(s)"
        try snapshot(view: SettingsView(state: state), size: NSSize(width: 520, height: 670), isDark: isDark, to: outDir.appendingPathComponent("settings.png"), wait: 0.25)

        vault.close()
    }

    private static func findScrollView(in view: NSView) -> NSScrollView? {
        if let sv = view as? NSScrollView { return sv }
        for sub in view.subviews {
            if let found = findScrollView(in: sub) { return found }
        }
        return nil
    }

    private static func snapshot<V: View>(
        view: V,
        size: NSSize,
        isDark: Bool,
        to url: URL,
        wait: TimeInterval = 0.2,
        scrollOffsetY: CGFloat? = nil
    ) throws {
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = appearance

        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -10000, y: -10000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.backgroundColor = VersoPalette(isDark: isDark).nsBg
        window.contentView = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        // Let SwiftUI tasks (image decoding, TextKit 2 height measurement) settle cleanly
        RunLoop.main.run(until: Date().addingTimeInterval(wait))
        hosting.layoutSubtreeIfNeeded()
        if let y = scrollOffsetY, let sv = findScrollView(in: hosting) {
            let maxY = max(0, (sv.documentView?.bounds.height ?? 0) - sv.contentView.bounds.height)
            sv.contentView.scroll(to: NSPoint(x: 0, y: min(y, maxY)))
            sv.reflectScrolledClipView(sv.contentView)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))

        let scale: CGFloat = 2.0
        let pxW = Int(size.width * scale)
        let pxH = Int(size.height * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw VersoError("Could not allocate snapshot bitmap")
        }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)

        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw VersoError("Could not encode PNG")
        }
        try png.write(to: url)
        window.orderOut(nil)
    }
}
