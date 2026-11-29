import AppKit
import SwiftUI
import VersoCore

@MainActor
final class VersoAppDelegate: NSObject, NSApplicationDelegate {
    var state: AppState?
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        VersoFontRegistry.registerBundledFonts()
        NSApp.setActivationPolicy(.regular)
        installEventMonitors()
        DispatchQueue.main.async { [weak self] in
            self?.configureContinuityCameraMenu()
            self?.syncMenuBarExtra()
            self?.configureMainWindowAppearance()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        state?.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(state?.menuBarExtraEnabled ?? false)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            // No window was showing, so the journal must not be readable when one comes back.
            if state?.openWindowCount == 0 { state?.lock(reason: .windowClosed) }
            NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    private var observedWindows = Set<ObjectIdentifier>()

    /// Locks the journal when the main window closes (⌘W, close button, last window).
    func watchMainWindow(_ win: NSWindow) {
        let id = ObjectIdentifier(win)
        guard !observedWindows.contains(id) else { return }
        state?.mainWindowWillAppear(alreadyOpen: observedWindows.count)
        observedWindows.insert(id)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: win, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.observedWindows.remove(id)
                self.state?.mainWindowDidClose(remaining: self.observedWindows.count)
            }
        }
    }

    func configureMainWindowAppearance() {
        guard let win = NSApp.windows.first(where: { $0.canBecomeMain }) else { return }
        if state?.isDemo == true {
            win.title = "Verso — Demo"
        }
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.styleMask.insert(.fullSizeContentView)
        if let p = state?.palette {
            win.backgroundColor = p.nsBg
        }
    }

    /// Ensures the File menu supports macOS Continuity Camera ("Import from iPhone or iPad").
    private func configureContinuityCameraMenu() {
        guard let mainMenu = NSApp.mainMenu,
              let fileMenu = mainMenu.items.first(where: { $0.title == "File" })?.submenu
        else { return }
        if !fileMenu.items.contains(where: { $0.identifier == NSUserInterfaceItemIdentifier("verso.importFromDevices") }) {
            let item = NSMenuItem(title: "Import from iPhone or iPad", action: nil, keyEquivalent: "")
            item.identifier = NSUserInterfaceItemIdentifier("verso.importFromDevices")
            let sub = NSMenu(title: "Import from iPhone or iPad")
            item.submenu = sub
            let insertAt = min(2, fileMenu.items.count)
            fileMenu.insertItem(item, at: insertAt)
        }
    }

    func syncMenuBarExtra() {
        guard let state else { return }
        if state.menuBarExtraEnabled {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                if let btn = item.button {
                    btn.title = "V_"
                    btn.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .bold)
                }
                let menu = NSMenu()
                menu.addItem(withTitle: "Open Verso", action: #selector(menuOpenVerso), keyEquivalent: "")
                menu.addItem(withTitle: "New Entry", action: #selector(menuNewEntry), keyEquivalent: "")
                menu.addItem(NSMenuItem.separator())
                menu.addItem(withTitle: "Lock", action: #selector(menuLock), keyEquivalent: "")
                menu.addItem(NSMenuItem.separator())
                menu.addItem(withTitle: "Quit Verso", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
                for mi in menu.items where mi.target == nil && mi.action != #selector(NSApplication.terminate(_:)) {
                    mi.target = self
                }
                item.menu = menu
                statusItem = item
            }
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    @objc private func menuOpenVerso() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
    }

    @objc private func menuNewEntry() {
        menuOpenVerso()
        state?.newEntry()
    }

    @objc private func menuLock() {
        state?.lock()
    }

    private func installEventMonitors() {
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .scrollWheel]) { [weak self] event in
            self?.state?.recordActivity()
            return event
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let state = self.state else { return event }
            state.recordActivity()
            if self.handleKeyDown(event, state: state) {
                return nil
            }
            return event
        }
    }

    private func handleKeyDown(_ event: NSEvent, state: AppState) -> Bool {
        guard state.isUnlocked else { return false }

        // Do not intercept keys when Settings window is key
        if let keyWin = NSApp.keyWindow, !keyWin.title.hasPrefix("Verso") {
            return false
        }

        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let keyCode = event.keyCode

        // Escape cancels password change or closes active overlay
        if keyCode == 53 { // Escape
            if state.pwMode == .changeOld || state.pwMode == .changeNew {
                state.cancelPasswordChange()
                return true
            }
            if state.activeOverlay == .calendar && !state.panelQuery.isEmpty {
                state.updatePanelSearch(query: "")
                return true
            }
            if state.activeOverlay == .walkthrough {
                state.finishWalkthrough()
                return true
            }
            if state.activeOverlay != .none {
                state.closeOverlays()
                return true
            }
            return false
        }

        // Walkthrough: arrows and Return step through the cards.
        if state.activeOverlay == .walkthrough && mods.isEmpty {
            switch keyCode {
            case 124, 36, 76:
                if state.walkthroughStep >= WalkthroughView.cards.count - 1 { state.finishWalkthrough() } else { state.walkthroughStep += 1 }
                return true
            case 123:
                state.walkthroughStep = max(0, state.walkthroughStep - 1)
                return true
            default:
                return true
            }
        }

        // Prompt picker: Return asks.
        if state.activeOverlay == .prompt && mods.isEmpty && (keyCode == 36 || keyCode == 76) {
            Task { await state.runPrompt() }
            return true
        }

        // Password change screen owns all other keys
        if state.pwMode == .changeOld || state.pwMode == .changeNew {
            return false
        }

        // F1 toggles shortcuts help
        if keyCode == 122 && mods.isEmpty {
            state.toggleShortcuts()
            return true
        }

        // Calendar panel with a search query: the field owns the keys (↑↓ ↩ handled there).
        if state.activeOverlay == .calendar && !state.panelQuery.isEmpty {
            return false
        }

        // Calendar keyboard navigation (other keys type into the panel's search field)
        if state.activeOverlay == .calendar && !mods.contains(.command) {
            switch keyCode {
            case 123: state.moveCalendar(days: -1); return true // Left
            case 124: state.moveCalendar(days: 1); return true  // Right
            case 126: state.moveCalendar(days: -7); return true // Up
            case 125: state.moveCalendar(days: 7); return true  // Down
            case 116: state.moveCalendar(months: -1); return true // PageUp
            case 121: state.moveCalendar(months: 1); return true  // PageDown
            case 36, 76: // Return / Enter
                state.goTo(state.calendarSelected)
                return true
            default:
                return false
            }
        }

        // Cmd+Return: finish entry and start next (handled even when NSTextView is focused)
        if (keyCode == 36 || keyCode == 76) && mods == .command {
            state.newEntry()
            return true
        }

        // Cmd+PageUp / Cmd+PageDown: step written day
        if keyCode == 116 && mods == .command {
            state.stepWrittenDay(forward: false)
            return true
        }
        if keyCode == 121 && mods == .command {
            state.stepWrittenDay(forward: true)
            return true
        }

        // Cmd+= or Cmd+Shift+= (+) for Larger Text
        if (event.charactersIgnoringModifiers == "=" || event.charactersIgnoringModifiers == "+")
            && mods.contains(.command) && !mods.contains(.option) && !mods.contains(.control)
        {
            state.adjustFontSize(delta: 1)
            return true
        }

        // Option+Left / Option+Right when NOT editing in a text view (e.g. browsing past days)
        if mods == .option && (keyCode == 123 || keyCode == 124) {
            let isEditingText = (NSApp.keyWindow?.firstResponder as? NSTextView)?.isEditable == true
            if !isEditingText {
                state.stepWrittenDay(forward: keyCode == 124)
                return true
            }
        }

        return false
    }
}

struct RootView: View {
    @Bindable var state: AppState

    /// The only thing a window may show while the journal is locked (or a password is changing).
    static func showsLockScreen(_ state: AppState) -> Bool {
        !state.isUnlocked || state.pwMode == .changeOld || state.pwMode == .changeNew
    }

    var body: some View {
        let p = state.palette

        ZStack {
            p.bg.ignoresSafeArea()

            if Self.showsLockScreen(state) {
                LockView(state: state)
                    .transition(.opacity)
            } else {
                DayPageView(state: state)
                    .transition(.opacity)

                if state.activeOverlay != .none {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            state.closeOverlays()
                        }
                }

                switch state.activeOverlay {
                case .none:
                    EmptyView()
                case .calendar:
                    VStack {
                        CalendarOverlayView(state: state)
                        Spacer()
                    }
                    .transition(.opacity)
                case .search:
                    VStack {
                        SearchOverlayView(state: state)
                        Spacer()
                    }
                    .transition(.opacity)
                case .shortcuts:
                    ShortcutsOverlayView(state: state)
                        .transition(.opacity)
                case .walkthrough:
                    WalkthroughView(state: state)
                        .transition(.opacity)
                case .prompt:
                    VStack {
                        PromptPickerView(state: state)
                        Spacer()
                    }
                    .transition(.opacity)
                }
            }

            if let msg = state.statusMessage {
                VStack {
                    Spacer()
                    Text(msg)
                        .font(VersoTypography.monoFont(size: max(11, CGFloat(state.fontSize - 2))))
                        .foregroundStyle(p.muted)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(p.bg)
                        .padding(.bottom, 14)
                }
                .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.12), value: state.isUnlocked)
        .animation(.easeInOut(duration: 0.10), value: state.activeOverlay)
        .preferredColorScheme(state.isDark ? .dark : .light)
        .onChange(of: state.isDark) { _, _ in
            if let win = NSApp.windows.first(where: { $0.title.hasPrefix("Verso") }) {
                win.backgroundColor = state.palette.nsBg
            }
        }
    }
}

@main
struct VersoMacApp: App {
    @NSApplicationDelegateAdaptor(VersoAppDelegate.self) private var appDelegate
    @State private var state: AppState

    init() {
        VersoFontRegistry.registerBundledFonts()
        // Offscreen self-screenshot mode (`VERSO_SNAPSHOT=<outdir>`): renders all views and exits 0
        // before touching any normal AppState or config directory.
        if let shotDir = ProcessInfo.processInfo.environment["VERSO_SNAPSHOT"], !shotDir.isEmpty {
            VersoSnapshotRunner.runAndExit(outputDir: URL(fileURLWithPath: shotDir, isDirectory: true))
        }
        _state = State(initialValue: AppState())
    }

    var body: some Scene {
        Window("Verso", id: "main") {
            RootView(state: state)
                .frame(minWidth: 540, minHeight: 500)
                .background(MainWindowReader { win in
                    appDelegate.state = state
                    appDelegate.watchMainWindow(win)
                })
                .onAppear {
                    appDelegate.state = state
                    appDelegate.configureMainWindowAppearance()
                    appDelegate.syncMenuBarExtra()
                }
                .onChange(of: state.menuBarExtraEnabled) { _, _ in
                    appDelegate.syncMenuBarExtra()
                }
        }
        .defaultSize(width: 900, height: 960)
        .commands {
            // App menu additions (Lock, Change Password)
            CommandGroup(after: .appSettings) {
                Divider()
                Button("Change Password…") {
                    state.startPasswordChange()
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(!state.isUnlocked)

                Button("Lock") {
                    state.lock()
                }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(!state.isUnlocked)
            }

            // File menu
            CommandGroup(replacing: .newItem) {
                Button("New Entry") {
                    state.newEntry()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!state.isUnlocked)

                Button("Attach Photos or Videos…") {
                    VersoFileDialogs.pickMediaToAttach { urls in
                        state.attachFiles(urls)
                    }
                }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(!state.isUnlocked)

                Button("Remove Last Attachment") {
                    state.removeLastAttachment()
                }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
                .disabled(!state.isUnlocked || state.currentDay != .today() || state.draftEntry.media.isEmpty)

                Divider()

                Button("Export to Markdown…") {
                    VersoFileDialogs.pickFolder(title: "Export Journal Into…", prompt: "Export") { folder in
                        state.exportMarkdown(to: folder)
                    }
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(!state.isUnlocked)

                Button("Sync Now") {
                    state.syncNow()
                }
                .disabled(state.syncHost.isEmpty || state.isSyncing)

                Button("Back Up Now") {
                    state.backupNow()
                }
                .disabled(state.backupDir.isEmpty)
            }

            // Edit menu: Find
            CommandGroup(after: .textEditing) {
                Divider()
                Button("Search…") {
                    state.openSearch()
                }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(!state.isUnlocked)
            }

            // Format menu (zero visible markup)
            CommandMenu("Format") {
                Button("Bold") {
                    state.performEditorAction(.toggleInline("bold"))
                }
                .keyboardShortcut("b", modifiers: .command)
                .disabled(!state.isUnlocked || state.currentDay != .today())

                Button("Italic") {
                    state.performEditorAction(.toggleInline("italic"))
                }
                .keyboardShortcut("i", modifiers: .command)
                .disabled(!state.isUnlocked || state.currentDay != .today())

                Button("Strikethrough") {
                    state.performEditorAction(.toggleInline("strike"))
                }
                .keyboardShortcut("x", modifiers: [.command, .shift])
                .disabled(!state.isUnlocked || state.currentDay != .today())

                Button("Code") {
                    state.performEditorAction(.toggleInline("code"))
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(!state.isUnlocked || state.currentDay != .today())

                Divider()

                Button("Heading") {
                    state.performEditorAction(.setBlock("h1"))
                }
                .keyboardShortcut("1", modifiers: .command)
                .disabled(!state.isUnlocked || state.currentDay != .today())

                Button("Subheading") {
                    state.performEditorAction(.setBlock("h2"))
                }
                .keyboardShortcut("2", modifiers: .command)
                .disabled(!state.isUnlocked || state.currentDay != .today())

                Button("Body") {
                    state.performEditorAction(.setBlock(nil))
                }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(!state.isUnlocked || state.currentDay != .today())

                Button("Quote") {
                    state.performEditorAction(.setBlock("quote"))
                }
                .keyboardShortcut("'", modifiers: .command)
                .disabled(!state.isUnlocked || state.currentDay != .today())

                Divider()

                Button("Bullet List") {
                    state.performEditorAction(.toggleBullet)
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(!state.isUnlocked || state.currentDay != .today())

                Button("Divider") {
                    state.performEditorAction(.insertDivider)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(!state.isUnlocked || state.currentDay != .today())

                Button("Keep Section Private") {
                    state.performEditorAction(.togglePrivateSection)
                }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(!state.isUnlocked || state.currentDay != .today())

                Divider()

                Button("Prompt Me…") {
                    state.togglePromptPicker()
                }
                .keyboardShortcut("j", modifiers: [.command, .shift])
                .disabled(!state.isUnlocked)
            }

            // View menu
            CommandMenu("View") {
                Button(state.veilChars == nil ? "Privacy Mode" : "Exit Privacy Mode") {
                    state.toggleVeil()
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(!state.isUnlocked)

                Button("Fewer Privacy Characters") {
                    state.stepVeil(delta: -1)
                }
                .keyboardShortcut("[", modifiers: [.command, .option])
                .disabled(!state.isUnlocked || state.veilChars == nil)

                Button("More Privacy Characters") {
                    state.stepVeil(delta: 1)
                }
                .keyboardShortcut("]", modifiers: [.command, .option])
                .disabled(!state.isUnlocked || state.veilChars == nil)

                Divider()

                Button("Larger Text") {
                    state.adjustFontSize(delta: 1)
                }
                .keyboardShortcut("=", modifiers: .command)

                Button("Smaller Text") {
                    state.adjustFontSize(delta: -1)
                }
                .keyboardShortcut("-", modifiers: .command)

                Button("Reset Text Size") {
                    state.resetFontSize()
                }
                .keyboardShortcut("0", modifiers: [.command, .option])

                Divider()

                Button(state.isDark ? "Switch to Light Appearance" : "Switch to Dark Appearance") {
                    state.toggleDarkMode()
                }
                .keyboardShortcut("d", modifiers: .command)
            }

            // Go menu
            CommandMenu("Go") {
                Button("Today") {
                    state.goTo(.today())
                }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(!state.isUnlocked)

                Button("Previous Written Day") {
                    state.stepWrittenDay(forward: false)
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!state.isUnlocked)

                Button("Next Written Day") {
                    state.stepWrittenDay(forward: true)
                }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!state.isUnlocked)

                Divider()

                Button("Calendar and Totals") {
                    state.toggleCalendar()
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(!state.isUnlocked)
            }

            // Help menu
            CommandGroup(replacing: .help) {
                Button("Welcome to Verso…") {
                    state.openWalkthrough()
                }
                .disabled(!state.isUnlocked)

                Button("Keyboard Shortcuts") {
                    state.toggleShortcuts()
                }
                .keyboardShortcut("/", modifiers: .command)
                .disabled(!state.isUnlocked)
            }
        }

        Settings {
            SettingsView(state: state)
        }
    }
}

/// Hands back the NSWindow hosting the main SwiftUI view as soon as it is attached.
struct MainWindowReader: NSViewRepresentable {
    var onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let v = ReaderView()
        v.onWindow = onWindow
        return v
    }

    func updateNSView(_ nsView: ReaderView, context: Context) {
        nsView.onWindow = onWindow
    }

    final class ReaderView: NSView {
        var onWindow: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }
}
