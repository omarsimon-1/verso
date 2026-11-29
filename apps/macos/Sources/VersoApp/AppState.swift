import AppKit
import Foundation
import Observation
import VersoCore

public enum PasswordScreenMode: Equatable {
    case unlock
    case create
    case changeOld
    case changeNew
}

/// Why the journal locked. Every reason drops decrypted state the same way.
public enum LockReason: String, Equatable, Sendable {
    case user, windowClosed, hidden, idle, sleep, screenLocked, userSwitched, quit
}

public enum OverlayPanel: Equatable {
    case none
    case search
    case calendar
    case shortcuts
    case walkthrough
    case prompt
}

@MainActor
@Observable
public final class AppState {
    // Launch isolation (normal vs --demo)
    public let launchEnv: VersoLaunchEnvironment
    public var isDemo: Bool { launchEnv.isDemo }

    // Vault & entries
    public var vaultDir: URL
    public private(set) var vault: VersoVault?
    public var entries: [VersoEntry] = []
    public var isUnlocked: Bool { vault != nil }
    public var vaultExists: Bool { VersoVault.exists(at: vaultDir) }
    public var currentVaultID: String? { VersoVault.vaultID(at: vaultDir) }
    public var currentKeychainAccount: String? {
        guard let vid = currentVaultID else { return nil }
        return launchEnv.keychainAccount(vaultID: vid)
    }

    // Lock & password change flow
    public var pwMode: PasswordScreenMode = .unlock
    public var lockMessage: String = ""
    public var isUnlocking: Bool = false
    /// Only used by offscreen snapshot mode to force-render a visible draft caret.
    public var showStaticCaretForSnapshot: Bool = false
    /// Only used by offscreen snapshot mode to show typed bullets in the password field.
    public var snapshotPrefillPassword: String = ""
    /// A correct password was entered: the lock icon is opening; the journal appears next.
    public internal(set) var isRevealingUnlock: Bool = false
    /// How long the lock → lock.open moment lasts before the journal is shown.
    public var unlockRevealDelay: Duration = .milliseconds(420)
    /// Only used by offscreen snapshot mode to render the hover-brightened date header.
    public var forceHeaderHoverForSnapshot: Bool = false

    // Day & draft state
    public var currentDay: VersoDayKey = .today()
    public var draftEntry: VersoEntry = VersoEntry()
    public var draftSaved: Bool = false
    /// The draft began when the previous entry was finished, so it shows its time already.
    public var draftStamped: Bool = false
    /// The entry finished by the last ⌘↩, while the new draft after it is still untouched:
    /// ⌘Z or Backspace at the draft's start brings it back as the live draft.
    public private(set) var recentlyFinished: VersoEntry?
    public var editorReloadToken: UUID = UUID()
    public var focusDraftToken: UUID = UUID()

    // Appearance & typography
    public var isDark: Bool = true
    public var followsSystemAppearance: Bool = true
    public var fontSize: Int = 14
    public var columnWidth: CGFloat { CGFloat(fontSize * 37) }
    public var palette: VersoPalette { VersoPalette(isDark: isDark) }

    // Overlays
    public var activeOverlay: OverlayPanel = .none
    public var calendarMonth: VersoDayKey = VersoDayKey.today().firstOfMonth
    public var calendarSelected: VersoDayKey = .today()
    public var searchQuery: String = ""
    public var searchHits: [VersoSearchHit] = []
    public var searchSelectionIndex: Int = 0

    // Calendar panel search (same search as ⌘F)
    public var panelQuery: String = ""
    public var panelHits: [VersoSearchHit] = []
    public var panelSelection: Int = 0
    public var panelFocusToken = UUID()

    // Writing assistance (all off by default) and first-run walkthrough
    public var writingAssistance = VersoWritingAssistance()
    public var walkthroughStep: Int = 0

    // Reflect
    public var promptBackend: VersoPromptBackend = .claude
    public var promptOllamaModel: String = ""
    public var promptSource: VersoPromptSource = .lastEntry
    public var promptCustomFrom: VersoDayKey = VersoDayKey.today().adding(days: -30)
    public var promptCustomTo: VersoDayKey = VersoDayKey.today().adding(days: -1)
    public var promptStatus: String = ""
    public var isPrompting: Bool = false
    /// Injected in tests so no real model is ever called.
    public var promptRunnerOverride: (any VersoPromptRunner)?

    // Privacy mode (veil)
    public var veilChars: Int? = nil
    public var savedVeilChars: Int = 12
    public var draftPlainTail: String = ""

    // Status toast
    public var statusMessage: String? = nil

    // Settings / sync / backup / Touch ID / menu bar extra
    public var syncHost: String = ""
    public var syncStatus: String = ""
    public var isSyncing: Bool = false
    public var backupDir: String = ""
    public var backupStatus: String = ""
    public var touchIDEnabled: Bool = false
    public var menuBarExtraEnabled: Bool = false
    /// Idle auto-lock in minutes (0 = idle timer off; every other lock trigger stays on).
    public var idleMinutes: Int = 5
    public static let idleChoices = [1, 5, 15, 30, 0]
    /// Seconds Verso may sit in the background (hidden or another app active) before it locks.
    public var hideGraceSeconds: TimeInterval = 20
    public private(set) var inactiveSince: Date?
    public private(set) var lastLockReason: LockReason?
    /// Main windows currently on screen; the journal never stays unlocked with none.
    public private(set) var openWindowCount = 0
    public var cliInstallStatus: String = ""

    // Internal timers & IPC
    public var lastActivity: Date = Date()
    private var saveTask: Task<Void, Never>?
    private var statusTask: Task<Void, Never>?
    private var idleTimer: Timer?
    private var ipcServer: VersoIpcServer?
    private var lastUnlockPassword: String? // kept only transiently if user opts into Touch ID during session
    public var showSettingsRequested: Bool = false
    public var editorActionHandler: ((EditorAction) -> Void)?

    public func performEditorAction(_ action: EditorAction) {
        guard isUnlocked, currentDay == .today() else { return }
        editorActionHandler?(action)
    }

    public init(launchEnv: VersoLaunchEnvironment? = nil, vaultDir: URL? = nil, startIPC: Bool = true) {
        let resolved = launchEnv ?? VersoLaunchEnvironment.resolve()
        self.launchEnv = resolved
        resolved.applyToProcessEnvironment()
        self.vaultDir = vaultDir ?? resolved.vaultDir

        // Load persisted preferences from active config dir (~/.config/verso or demo-config)
        if let f = VersoConfig.get("font-size").flatMap(Int.init) {
            self.fontSize = min(30, max(10, f))
        }
        if let v = VersoConfig.get("veil-chars").flatMap(Int.init) {
            self.savedVeilChars = min(80, max(1, v))
        }
        self.syncHost = VersoConfig.get("sync-host") ?? ""
        self.backupDir = VersoConfig.get("backup-dir") ?? ""
        self.menuBarExtraEnabled = VersoConfig.get("menubar-extra") == "1"
        self.writingAssistance = VersoWritingAssistance.load()
        self.promptBackend = VersoPromptBackend.load()
        self.promptOllamaModel = VersoConfig.get(VersoPromptBackend.ollamaModelKey) ?? ""
        if let m = VersoConfig.get("idle-minutes").flatMap(Int.init), m >= 0 {
            self.idleMinutes = m
        }
        if let idleEnv = ProcessInfo.processInfo.environment["VERSO_IDLE_MINUTES"], let m = Int(idleEnv) {
            self.idleMinutes = max(0, m)
        }
        if let vid = VersoVault.vaultID(at: self.vaultDir) {
            let acct = resolved.keychainAccount(vaultID: vid)
            self.touchIDEnabled = VersoConfig.get("touch-id") == "1" && TouchIDStore.hasStoredPassword(account: acct)
        }

        self.isDark = Self.detectSystemDark()
        self.pwMode = VersoVault.exists(at: self.vaultDir) ? .unlock : .create
        if self.pwMode == .create {
            self.lockMessage = "new password, twice · it cannot be recovered"
        }

        if startIPC {
            startIPCServer()
        }
        startIdleWatchdog()
        observeSystemEvents()
    }

    public static func detectSystemDark() -> Bool {
        let appearance = NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()
        return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    public func syncSystemAppearance() {
        guard followsSystemAppearance else { return }
        isDark = Self.detectSystemDark()
    }

    public func toggleDarkMode() {
        followsSystemAppearance = false
        isDark.toggle()
    }

    public func recordActivity() {
        lastActivity = Date()
    }

    public func setStatus(_ msg: String) {
        statusMessage = msg
        statusTask?.cancel()
        statusTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.statusMessage = nil
        }
    }

    // MARK: - Lock / Unlock / Password Change / Touch ID

    public var canOfferTouchIDUnlock: Bool {
        pwMode == .unlock
            && touchIDEnabled
            && TouchIDStore.isBiometryAvailable
            && (currentKeychainAccount.map { TouchIDStore.hasStoredPassword(account: $0) } ?? false)
    }

    public func submitPassword(primary: String, confirm: String) {
        guard !primary.isEmpty, !isUnlocking else { return }
        recordActivity()

        switch pwMode {
        case .create:
            guard primary == confirm else {
                lockMessage = "Those don't match."
                return
            }
            openOrCreate(create: true, password: primary)

        case .unlock:
            openOrCreate(create: false, password: primary)

        case .changeOld:
            let dir = vaultDir
            isUnlocking = true
            Task.detached(priority: .userInitiated) {
                let res = Result { try VersoVault.open(at: dir, password: primary) }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isUnlocking = false
                    switch res {
                    case .success(let v):
                        v.close()
                        self.pwMode = .changeNew
                        self.lockMessage = "new password, twice · it cannot be recovered"
                    case .failure:
                        self.lockMessage = "Wrong password"
                    }
                }
            }

        case .changeNew:
            guard primary == confirm else {
                lockMessage = "Those don't match."
                return
            }
            guard let v = vault else {
                cancelPasswordChange()
                return
            }
            isUnlocking = true
            let account = currentKeychainAccount
            Task.detached(priority: .userInitiated) {
                let res = Result { try v.changePassword(to: primary) }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isUnlocking = false
                    switch res {
                    case .success:
                        // Security rule: clear Touch ID Keychain item whenever password changes.
                        if let account { TouchIDStore.deletePassword(account: account) }
                        self.touchIDEnabled = false
                        VersoConfig.set("touch-id", value: nil)
                        self.lastUnlockPassword = primary
                        self.endPasswordChange(note: "Password changed")
                    case .failure:
                        self.endPasswordChange(note: "Could not change the password")
                    }
                }
            }
        }
    }

    private func openOrCreate(create: Bool, password: String) {
        let dir = vaultDir
        isUnlocking = true
        lockMessage = ""
        Task.detached(priority: .userInitiated) {
            let res: Result<(VersoVault, [VersoEntry]), Error> = Result {
                let v = create ? try VersoVault.create(at: dir, password: password)
                               : try VersoVault.open(at: dir, password: password)
                let es = try v.loadEntries()
                return (v, es)
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isUnlocking = false
                switch res {
                case .success(let (v, es)):
                    self.revealThenUnlock(vault: v, entries: es, password: password, created: create)
                case .failure(let err):
                    self.lockMessage = err.localizedDescription
                }
            }
        }
    }

    /// Opens the lock icon, then shows the journal. Locking meanwhile (sleep, window close)
    /// discards the opened vault, so nothing decrypted outlives the lock screen.
    public func revealThenUnlock(vault: VersoVault, entries: [VersoEntry], password: String?, created: Bool) {
        isRevealingUnlock = true
        let generation = UUID()
        revealGeneration = generation
        let delay = unlockRevealDelay
        Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard let self else { vault.close(); return }
            self.isRevealingUnlock = false
            guard self.revealGeneration == generation else {
                vault.close()
                return
            }
            self.revealGeneration = nil
            self.completeUnlock(vault: vault, entries: entries, password: password)
            if created && !self.walkthroughSeen {
                self.openWalkthrough()
            }
        }
    }

    private var revealGeneration: UUID?

    public func completeUnlock(vault: VersoVault, entries: [VersoEntry], password: String? = nil) {
        self.vault = vault
        self.entries = entries
        self.lastUnlockPassword = password
        self.pwMode = .unlock
        self.lockMessage = ""
        self.currentDay = .today()
        self.draftEntry = VersoEntry()
        self.draftSaved = false
        self.draftStamped = false
        self.recentlyFinished = nil
        self.draftPlainTail = ""
        self.veilChars = nil
        self.activeOverlay = .none
        self.lastActivity = Date()
        cleanTempMedia()
        if let account = currentKeychainAccount {
            self.touchIDEnabled = VersoConfig.get("touch-id") == "1" && TouchIDStore.hasStoredPassword(account: account)
        }
        pushIPCState()
        editorReloadToken = UUID()
        focusDraftToken = UUID()
        syncInBackgroundIfConfigured()
    }

    public func unlockWithTouchID() {
        guard canOfferTouchIDUnlock, let account = currentKeychainAccount else { return }
        isUnlocking = true
        lockMessage = ""
        Task { [weak self] in
            let pw = await TouchIDStore.authenticateAndLoadPassword(account: account)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isUnlocking = false
                if let pw {
                    self.openOrCreate(create: false, password: pw)
                } else {
                    // Graceful fallback to password entry
                    self.lockMessage = ""
                }
            }
        }
    }

    public func setTouchIDEnabled(_ enabled: Bool) {
        guard let account = currentKeychainAccount else {
            touchIDEnabled = false
            return
        }
        if !enabled {
            TouchIDStore.deletePassword(account: account)
            VersoConfig.set("touch-id", value: nil)
            touchIDEnabled = false
            setStatus("Touch ID disabled")
            return
        }
        guard TouchIDStore.isBiometryAvailable else {
            touchIDEnabled = false
            setStatus("Touch ID is not available on this Mac")
            return
        }
        guard let pw = lastUnlockPassword, !pw.isEmpty else {
            touchIDEnabled = false
            setStatus("Unlock with your password once before enabling Touch ID")
            return
        }
        if TouchIDStore.savePassword(pw, account: account) {
            VersoConfig.set("touch-id", value: "1")
            touchIDEnabled = true
            setStatus("Touch ID enabled for this journal")
        } else {
            touchIDEnabled = false
            setStatus("Could not save to Keychain")
        }
    }

    public func startPasswordChange() {
        guard isUnlocked else { return }
        saveDraftNow()
        closeOverlays()
        pwMode = .changeOld
        lockMessage = "current password"
    }

    public func cancelPasswordChange() {
        endPasswordChange(note: "")
    }

    private func endPasswordChange(note: String) {
        pwMode = .unlock
        lockMessage = ""
        focusDraftToken = UUID()
        if !note.isEmpty {
            setStatus(note)
        }
    }

    public func lock(reason: LockReason = .user) {
        inactiveSince = nil
        // A reveal in progress is abandoned: its vault is closed instead of shown.
        revealGeneration = nil
        isRevealingUnlock = false
        guard isUnlocked else { return }
        lastLockReason = reason
        saveDraftNow()
        saveTask?.cancel()
        saveTask = nil

        vault?.close()
        vault = nil
        entries = []
        draftEntry = VersoEntry()
        draftSaved = false
        draftStamped = false
        recentlyFinished = nil
        draftPlainTail = ""
        panelQuery = ""
        panelHits = []
        lastUnlockPassword = nil
        veilChars = nil
        activeOverlay = .none
        searchQuery = ""
        searchHits = []
        editorActionHandler = nil
        currentDay = .today()
        editorReloadToken = UUID()
        pwMode = vaultExists ? .unlock : .create
        lockMessage = pwMode == .create ? "new password, twice · it cannot be recovered" : ""

        pushIPCState()
        cleanTempMedia()
        runAfterLockTasks()
    }

    // MARK: - Font size & Privacy Mode

    public func adjustFontSize(delta: Int) {
        let next = min(30, max(10, fontSize + delta))
        guard next != fontSize else { return }
        fontSize = next
        VersoConfig.set("font-size", value: String(next))
    }

    public func resetFontSize() {
        fontSize = 14
        VersoConfig.set("font-size", value: "14")
    }

    public func toggleVeil() {
        guard isUnlocked else { return }
        if veilChars != nil {
            veilChars = nil
        } else {
            veilChars = savedVeilChars
            if currentDay != .today() {
                goTo(.today())
            }
        }
        focusDraftToken = UUID()
    }

    public func stepVeil(delta: Int) {
        guard let cur = veilChars else { return }
        let next = min(80, max(1, cur + delta))
        veilChars = next
        savedVeilChars = next
        VersoConfig.set("veil-chars", value: String(next))
    }

    public func setSavedVeilChars(_ chars: Int) {
        let clamped = min(80, max(1, chars))
        savedVeilChars = clamped
        VersoConfig.set("veil-chars", value: String(clamped))
        if veilChars != nil {
            veilChars = clamped
        }
    }

    // MARK: - Day entries, Draft & Navigation

    public var finishedEntriesForCurrentDay: [VersoEntry] {
        entries.filter { $0.dayKey == currentDay && $0.id != draftEntry.id }
    }

    public var onThisDayItems: [(date: VersoDayKey, snippet: String)] {
        var seen: [(VersoDayKey, String)] = []
        for e in entries {
            let d = e.dayKey
            guard d.month == currentDay.month && d.day == currentDay.day && d.year < currentDay.year else { continue }
            if seen.last?.0 != d {
                let text = VersoText.previewLine(entries.filter { $0.dayKey == d }, limit: 90)
                guard !text.isEmpty else { continue }
                seen.append((d, text))
            }
        }
        return seen.reversed()
    }

    public func updateDraftText(_ markdown: String, plainText: String? = nil) {
        if markdown != draftEntry.text { recentlyFinished = nil }
        draftEntry.text = markdown
        if let plainText {
            draftPlainTail = plainText
        } else {
            draftPlainTail = VersoText.plain(markdown)
        }
        recordActivity()
        scheduleDraftSave()
    }

    public func scheduleDraftSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.saveDraftNow()
        }
    }

    public func saveDraftNow() {
        saveTask?.cancel()
        saveTask = nil
        guard let vault else { return }
        let isEmpty = VersoText.plain(draftEntry.text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && draftEntry.media.isEmpty
            && !draftEntry.text.contains(VersoText.promptMarkerMD)
        if isEmpty {
            if draftSaved && !draftEntry.id.isEmpty {
                vault.deleteEntry(id: draftEntry.id)
                entries.removeAll { $0.id == draftEntry.id }
                draftSaved = false
                pushIPCState()
            }
            draftEntry.id = ""
            return
        }
        if draftEntry.id.isEmpty {
            let now = Date()
            if draftStamped, let started = VersoEntry.parseRFC3339(draftEntry.created) {
                // Keep the time the entry began (when the previous one was finished).
                draftEntry.id = VersoEntry.makeEntryID(from: started)
            } else {
                draftEntry.created = VersoEntry.formatLocalRFC3339(now)
                draftEntry.id = VersoEntry.makeEntryID(from: now)
            }
        }
        let snapshot = draftEntry
        do {
            try vault.saveEntry(snapshot)
            draftSaved = true
            if let idx = entries.firstIndex(where: { $0.id == snapshot.id }) {
                entries[idx] = snapshot
            } else {
                entries.append(snapshot)
                entries.sort { $0.created < $1.created }
            }
            pushIPCState()
        } catch {
            setStatus("Could not save: \(error.localizedDescription)")
        }
    }

    public func newEntry() {
        guard isUnlocked else { return }
        saveDraftNow()
        let today = VersoDayKey.today()
        if currentDay != today {
            currentDay = today
        } else if !draftSaved {
            return
        } else {
            recentlyFinished = draftEntry
            let now = Date()
            draftEntry = VersoEntry(created: VersoEntry.formatLocalRFC3339(now))
            draftSaved = false
            draftStamped = true
            draftPlainTail = ""
        }
        editorReloadToken = UUID()
        focusDraftToken = UUID()
    }

    /// The small time line above the live draft: shown at once for an entry started by ⌘↩.
    public var draftStampLabel: String {
        if draftEntry.id.isEmpty && draftStamped {
            return draftEntry.private ? "\(draftEntry.timeLabel) · private" : draftEntry.timeLabel
        }
        return draftEntry.stampLabel
    }

    public var canUndoFinish: Bool {
        guard let prev = recentlyFinished, isUnlocked, currentDay == .today(), prev.dayKey == .today() else { return false }
        return draftEntry.media.isEmpty && !draftSaved
    }

    /// Un-finishes the entry finished a moment ago: the hairline goes and it is the live draft
    /// again, with anything already typed in the new draft joined on after it. Older entries
    /// stay append-only.
    @discardableResult
    public func undoFinishEntry(currentMarkdown: String? = nil) -> Bool {
        guard canUndoFinish, var prev = recentlyFinished else { return false }
        let extra = currentMarkdown ?? draftEntry.text
        if !VersoText.plain(extra).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || extra.contains(VersoText.promptMarkerMD) {
            prev.text = prev.text.isEmpty ? extra : prev.text + "\n" + extra
        }
        recentlyFinished = nil
        draftEntry = prev
        draftSaved = entries.contains { $0.id == prev.id }
        draftStamped = false
        draftPlainTail = VersoText.plain(prev.text)
        saveDraftNow()
        editorReloadToken = UUID()
        focusDraftToken = UUID()
        return true
    }

    public func goTo(_ day: VersoDayKey) {
        guard isUnlocked else { return }
        saveDraftNow()
        if day != currentDay { recentlyFinished = nil }
        currentDay = day
        activeOverlay = .none
        editorReloadToken = UUID()
        if day == .today() {
            focusDraftToken = UUID()
        }
    }

    public func stepWrittenDay(forward: Bool) {
        guard isUnlocked else { return }
        var days = Set(entries.map(\.dayKey))
        days.insert(.today())
        let sorted = days.sorted()
        let target: VersoDayKey? = forward
            ? sorted.first(where: { $0 > currentDay })
            : sorted.last(where: { $0 < currentDay })
        if let target {
            goTo(target)
        }
    }

    // MARK: - Media

    public func attachFiles(_ urls: [URL]) {
        guard let vault else { return }
        if currentDay != .today() {
            goTo(.today())
        }
        for url in urls {
            guard VersoMediaKind.detect(path: url.path) != nil else {
                setStatus("Only photos and videos can be attached.")
                continue
            }
            setStatus("Attaching…")
            Task.detached(priority: .userInitiated) {
                let res = Result { try vault.importMedia(from: url) }
                await MainActor.run { [weak self] in
                    self?.attachFinished(res)
                }
            }
        }
    }

    public func attachImageData(_ data: Data, name: String = "pasted image.png", ext: String = "png") {
        guard let vault else { return }
        if currentDay != .today() {
            goTo(.today())
        }
        setStatus("Attaching…")
        Task.detached(priority: .userInitiated) {
            let res = Result { try vault.importMedia(bytes: data, name: name, ext: ext, video: false) }
            await MainActor.run { [weak self] in
                self?.attachFinished(res)
            }
        }
    }

    private func attachFinished(_ res: Result<VersoMedia, Error>) {
        guard let vault else { return }
        switch res {
        case .success(let media):
            if currentDay == .today() {
                draftEntry.media.append(media)
                saveDraftNow()
            } else {
                vault.deleteMedia(file: media.file)
            }
        case .failure(let err):
            setStatus("Could not attach: \(err.localizedDescription)")
        }
    }

    public func removeLastAttachment() {
        guard let vault, currentDay == .today(), let media = draftEntry.media.popLast() else { return }
        vault.deleteMedia(file: media.file)
        saveDraftNow()
    }

    public func readMediaData(file: String) -> Data? {
        try? vault?.readMedia(file: file)
    }

    public func decryptVideoToTemp(file: String) async throws -> URL {
        guard let vault else { throw VersoError("Vault is locked") }
        let dir = VersoPaths.mediaTempDir()
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let dest = dir.appendingPathComponent(file)
        try await Task.detached(priority: .userInitiated) {
            try vault.decryptMedia(file: file, to: dest)
        }.value
        return dest
    }

    // MARK: - Overlays (Search, Calendar, Shortcuts)

    public func closeOverlays() {
        activeOverlay = .none
        focusDraftToken = UUID()
    }

    public func toggleCalendar() {
        guard isUnlocked else { return }
        if activeOverlay == .calendar {
            closeOverlays()
        } else {
            saveDraftNow()
            calendarSelected = currentDay
            calendarMonth = currentDay.firstOfMonth
            activeOverlay = .calendar
        }
    }

    public func moveCalendar(days: Int = 0, months: Int = 0) {
        var next = calendarSelected
        if days != 0 { next = next.adding(days: days) }
        if months != 0 { next = next.adding(months: months) }
        let today = VersoDayKey.today()
        if next > today { next = today }
        calendarSelected = next
        calendarMonth = next.firstOfMonth
    }

    public func openSearch() {
        guard isUnlocked else { return }
        saveDraftNow()
        searchQuery = ""
        searchHits = []
        searchSelectionIndex = 0
        activeOverlay = .search
    }

    public func updateSearch(query: String) {
        searchQuery = query
        searchHits = (try? VersoText.search(entries: entries, query: query, limit: 40)) ?? []
        searchSelectionIndex = 0
    }

    public func openSearchHit(at index: Int) {
        guard searchHits.indices.contains(index), let day = searchHits[index].dayKey else { return }
        goTo(day)
    }

    // MARK: - Calendar panel search

    public func updatePanelSearch(query: String) {
        panelQuery = query
        panelHits = (try? VersoText.search(entries: entries, query: query, limit: 30)) ?? []
        panelSelection = 0
    }

    public func movePanelSelection(_ delta: Int) {
        guard !panelHits.isEmpty else { return }
        panelSelection = min(max(0, panelSelection + delta), panelHits.count - 1)
    }

    public func openPanelHit(at index: Int) {
        guard panelHits.indices.contains(index), let day = panelHits[index].dayKey else { return }
        panelQuery = ""
        panelHits = []
        goTo(day)
    }

    /// Selected-day text for the ticker under the calendar, with what it is.
    public var calendarPreview: (label: String, text: String) {
        let sel = calendarSelected
        let today = VersoDayKey.today()
        let own = entries.filter { $0.dayKey == sel }
        let text = VersoText.previewLine(own)
        let name = sel == today ? "today" : sel.shortDateTitle.lowercased()
        if !text.isEmpty { return (name, text) }
        let earlier = entries.filter { $0.dayKey.month == sel.month && $0.dayKey.day == sel.day && $0.dayKey.year < sel.year }
        if let latest = earlier.map(\.dayKey.year).max() {
            let t = VersoText.previewLine(earlier.filter { $0.dayKey.year == latest })
            if !t.isEmpty { return ("on this day · \(latest)", t) }
        }
        return (name, "")
    }

    // MARK: - Writing assistance & walkthrough

    public func setWritingAssistance(_ wa: VersoWritingAssistance) {
        writingAssistance = wa
        wa.save()
    }

    public var walkthroughSeen: Bool {
        VersoConfig.get("walkthrough-seen") == "1"
    }

    public func openWalkthrough() {
        guard isUnlocked else { return }
        walkthroughStep = 0
        activeOverlay = .walkthrough
    }

    public func finishWalkthrough() {
        VersoConfig.set("walkthrough-seen", value: "1")
        closeOverlays()
    }

    // MARK: - Reflect

    public func setPromptBackend(_ b: VersoPromptBackend) {
        promptBackend = b
        VersoConfig.set(VersoPromptBackend.configKey, value: b.rawValue)
    }

    public func setPromptOllamaModel(_ m: String) {
        let t = m.trimmingCharacters(in: .whitespacesAndNewlines)
        promptOllamaModel = t
        VersoConfig.set(VersoPromptBackend.ollamaModelKey, value: t.isEmpty ? nil : t)
    }

    public func backendExecutable(_ b: VersoPromptBackend) -> URL? {
        b == .ollama ? nil : VersoCLILocator.locate(b.rawValue)
    }

    /// What is missing before the chosen backend can run, or nil when it looks ready.
    public func backendProblem(_ b: VersoPromptBackend) -> String? {
        if promptRunnerOverride != nil || b == .ollama { return nil }
        return backendExecutable(b) == nil
            ? "\(b.rawValue) is not installed (looked in your PATH, ~/.local/bin, /opt/homebrew/bin). Install it and sign in, or pick another backend in Settings → Agents."
            : nil
    }

    public var resolvedPromptSource: VersoPromptSource {
        if case .custom = promptSource { return .custom(from: promptCustomFrom, to: promptCustomTo) }
        return promptSource
    }

    public func promptMaterial(for source: VersoPromptSource) -> VersoPromptMaterial {
        let picked = VersoPromptEngine.entries(for: source, in: entries, excludingID: draftEntry.id.isEmpty ? nil : draftEntry.id)
        return VersoPromptEngine.material(from: picked)
    }

    public func togglePromptPicker() {
        guard isUnlocked else { return }
        if activeOverlay == .prompt {
            closeOverlays()
        } else {
            if currentDay != .today() { goTo(.today()) }
            saveDraftNow()
            promptStatus = ""
            activeOverlay = .prompt
        }
    }

    /// Asks the chosen backend for one question grounded in the chosen past entries and
    /// writes it into today's draft as a marked prompt line.
    public func runPrompt() async {
        guard isUnlocked, !isPrompting else { return }
        let source = resolvedPromptSource
        let material = promptMaterial(for: source)
        if material.isEmpty {
            promptStatus = material.withheldEntries + material.withheldSections > 0
                ? "Only private writing there, and private writing is never sent. Nothing was asked."
                : "Nothing written for \(source.title.lowercased()) yet. Nothing was asked."
            return
        }
        let runner: any VersoPromptRunner
        if let o = promptRunnerOverride {
            runner = o
        } else if promptBackend == .ollama {
            runner = VersoOllamaPromptRunner(model: promptOllamaModel.isEmpty ? nil : promptOllamaModel)
        } else if let exe = backendExecutable(promptBackend) {
            runner = VersoCLIPromptRunner(backend: promptBackend, executable: exe)
        } else {
            promptStatus = backendProblem(promptBackend) ?? "Backend unavailable."
            return
        }
        isPrompting = true
        promptStatus = "Asking \(promptBackend.shortName)… (\(material.summary))"
        defer { isPrompting = false }
        do {
            let reply = try await runner.run(prompt: VersoPromptEngine.prompt(source: source, material: material))
            let q = VersoPromptEngine.cleanReply(reply)
            guard !q.isEmpty else {
                promptStatus = "\(promptBackend.shortName) gave no question back."
                return
            }
            insertPrompt(q)
        } catch {
            promptStatus = error.localizedDescription
        }
    }

    /// Writes a prompt line into today's draft (through the editor, so it is undoable).
    public func insertPrompt(_ question: String) {
        guard isUnlocked else { return }
        if currentDay != .today() { goTo(.today()) }
        activeOverlay = .none
        promptStatus = ""
        if let handler = editorActionHandler {
            handler(.insertPrompt(question))
        } else {
            let line = "\(VersoText.promptMarkerMD) \(question.split(whereSeparator: { $0.isWhitespace }).joined(separator: " "))"
            updateDraftText(draftEntry.text.isEmpty ? line + "\n" : draftEntry.text + "\n" + line + "\n")
            editorReloadToken = UUID()
        }
        focusDraftToken = UUID()
    }

    public func toggleShortcuts() {
        guard isUnlocked else { return }
        if activeOverlay == .shortcuts {
            closeOverlays()
        } else {
            activeOverlay = .shortcuts
        }
    }

    // MARK: - Export, Backup, Sync, CLI Install

    public func exportMarkdown(to parentFolder: URL) {
        guard let vault else { return }
        saveDraftNow()
        let dest = parentFolder.appendingPathComponent("Journal", isDirectory: true)
        let snapshot = entries
        setStatus("Exporting…")
        Task.detached(priority: .userInitiated) {
            let res = Result { try vault.export(entries: snapshot, to: dest) }
            await MainActor.run { [weak self] in
                switch res {
                case .success(let n):
                    self?.setStatus("Exported \(n) day(s) to \(dest.path)")
                case .failure(let err):
                    self?.setStatus("Export failed: \(err.localizedDescription)")
                }
            }
        }
    }

    public func updateSyncHost(_ host: String) {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        syncHost = trimmed
        VersoConfig.set("sync-host", value: trimmed.isEmpty ? nil : trimmed)
    }

    public func updateBackupDir(_ path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        backupDir = trimmed
        VersoConfig.set("backup-dir", value: trimmed.isEmpty ? nil : trimmed)
    }

    public func setMenuBarExtraEnabled(_ on: Bool) {
        menuBarExtraEnabled = on
        VersoConfig.set("menubar-extra", value: on ? "1" : nil)
    }

    public func syncNow() {
        let host = syncHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            syncStatus = "Set a sync host first."
            return
        }
        guard !isSyncing else { return }
        isSyncing = true
        syncStatus = "Syncing…"
        let dir = vaultDir
        Task.detached(priority: .userInitiated) {
            let res = Result { try VersoVault.sync(dir: dir, host: host) }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isSyncing = false
                switch res {
                case .success(let msg):
                    self.syncStatus = msg
                    self.setStatus(msg)
                    self.reloadEntriesAfterSync()
                case .failure(let err):
                    self.syncStatus = err.localizedDescription
                    self.setStatus("Sync: \(err.localizedDescription)")
                }
            }
        }
    }

    private func syncInBackgroundIfConfigured() {
        let host = syncHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return }
        let dir = vaultDir
        Task.detached(priority: .utility) {
            let res = Result { try VersoVault.sync(dir: dir, host: host) }
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch res {
                case .success(let msg):
                    self.syncStatus = msg
                    self.reloadEntriesAfterSync()
                case .failure(let err):
                    self.syncStatus = err.localizedDescription
                    self.setStatus("Sync: \(err.localizedDescription)")
                }
            }
        }
    }

    private func reloadEntriesAfterSync() {
        guard let vault else { return }
        guard let fresh = try? vault.loadEntries() else { return }
        let changed = fresh.count != entries.count
        entries = fresh
        pushIPCState()
        if changed && !(currentDay == .today() && draftSaved) {
            editorReloadToken = UUID()
        }
    }

    public func backupNow() {
        let path = backupDir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else {
            backupStatus = "Choose a backup folder first."
            return
        }
        let dir = vaultDir
        let dest = URL(fileURLWithPath: path, isDirectory: true)
        backupStatus = "Backing up…"
        Task.detached(priority: .userInitiated) {
            let res = Result { try VersoVault.backup(from: dir, to: dest) }
            await MainActor.run { [weak self] in
                switch res {
                case .success(let n):
                    let msg = "Backed up \(n) file(s)"
                    self?.backupStatus = msg
                    self?.setStatus(msg)
                case .failure(let err):
                    self?.backupStatus = err.localizedDescription
                    self?.setStatus("Backup failed: \(err.localizedDescription)")
                }
            }
        }
    }

    private func runAfterLockTasks() {
        let bPath = backupDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = syncHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bPath.isEmpty || !host.isEmpty else { return }
        let dir = vaultDir
        let cfgDir = launchEnv.configDir
        // Prefer bundled `verso _after-lock` so it finishes even if the app quits.
        if let cli = bundledCLIURL() {
            let proc = Process()
            proc.executableURL = cli
            proc.arguments = ["_after-lock"]
            var env = ProcessInfo.processInfo.environment
            env["VERSO_DIR"] = dir.path
            env["VERSO_CONFIG_DIR"] = cfgDir.path
            proc.environment = env
            try? proc.run()
            return
        }
        Task.detached(priority: .utility) {
            if !bPath.isEmpty {
                _ = try? VersoVault.backup(from: dir, to: URL(fileURLWithPath: bPath, isDirectory: true))
            }
            if !host.isEmpty {
                _ = try? VersoVault.sync(dir: dir, host: host)
            }
        }
    }

    public func bundledCLIURL() -> URL? {
        if let res = Bundle.main.resourceURL {
            let candidate = res.appendingPathComponent("bin/verso")
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    public func installCommandLineTool() {
        guard let src = bundledCLIURL() else {
            cliInstallStatus = "Run Verso from Verso.app to install the command-line tool."
            return
        }
        let binDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".local/bin", isDirectory: true)
        let dest = binDir.appendingPathComponent("verso")
        do {
            try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: dest.path) || (try? FileManager.default.attributesOfItem(atPath: dest.path)) != nil {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.createSymbolicLink(at: dest, withDestinationURL: src)
            cliInstallStatus = "Linked ~/.local/bin/verso → \(src.path)"
            setStatus("Installed verso command-line tool")
        } catch {
            cliInstallStatus = "Install failed: \(error.localizedDescription)"
        }
    }

    // MARK: - IPC & Lifecycle

    private func startIPCServer() {
        do {
            ipcServer = try VersoIpcServer { [weak self] note in
                Task { @MainActor [weak self] in
                    self?.setStatus(note)
                }
            }
        } catch {
            // Non-fatal if another instance holds the socket
        }
    }

    private func pushIPCState() {
        try? ipcServer?.updateState(vault: vault, entries: entries)
    }

    public func cleanTempMedia() {
        try? FileManager.default.removeItem(at: VersoPaths.mediaTempDir())
    }

    public func shutdown() {
        lock(reason: .quit)
        ipcServer?.stop()
        ipcServer = nil
        idleTimer?.invalidate()
        idleTimer = nil
        cleanTempMedia()
    }

    // MARK: - Auto-lock: window close, background grace, idle

    public func setIdleMinutes(_ m: Int) {
        idleMinutes = max(0, m)
        VersoConfig.set("idle-minutes", value: String(idleMinutes))
    }

    /// A main window closed (⌘W, the close button, or the last window going away).
    /// `remaining` is how many main windows are still open; with none, the journal locks.
    public func mainWindowDidClose(remaining: Int) {
        openWindowCount = max(0, remaining)
        if openWindowCount == 0 {
            lock(reason: .windowClosed)
        }
    }

    /// A main window is about to show while `alreadyOpen` others are open. With none open the
    /// journal must not be readable: locking here guarantees a reopened window only ever
    /// builds the lock screen.
    public func mainWindowWillAppear(alreadyOpen: Int) {
        if alreadyOpen == 0 && isUnlocked {
            lock(reason: .windowClosed)
        }
        openWindowCount = alreadyOpen + 1
    }

    public func appDidResignActive(at now: Date = Date()) {
        if inactiveSince == nil { inactiveSince = now }
        let grace = hideGraceSeconds
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(grace + 0.5))
            self?.checkAutoLock()
        }
    }

    public func appDidBecomeActive() {
        inactiveSince = nil
    }

    /// Runs the background-grace and idle rules against `now` (injectable for tests).
    public func checkAutoLock(now: Date = Date()) {
        guard isUnlocked else { return }
        if let since = inactiveSince, now.timeIntervalSince(since) >= hideGraceSeconds {
            lock(reason: .hidden)
            return
        }
        if idleMinutes > 0, now.timeIntervalSince(lastActivity) > TimeInterval(idleMinutes * 60) {
            lock(reason: .idle)
        }
    }

    private func startIdleWatchdog() {
        idleTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkAutoLock()
            }
        }
    }

    private func observeSystemEvents() {
        let ws = NSWorkspace.shared.notificationCenter
        let lockNames: [(NSNotification.Name, LockReason)] = [
            (NSWorkspace.willSleepNotification, .sleep),
            (NSWorkspace.screensDidSleepNotification, .sleep),
            (NSWorkspace.sessionDidResignActiveNotification, .userSwitched),
        ]
        for (name, reason) in lockNames {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.lock(reason: reason)
                }
            }
        }
        let dnc = DistributedNotificationCenter.default()
        for name in [
            NSNotification.Name("com.apple.screenIsLocked"),
            NSNotification.Name("com.apple.screensaver.didstart"),
        ] {
            dnc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.lock(reason: .screenLocked)
                }
            }
        }
        let nc = NotificationCenter.default
        for name in [NSApplication.didResignActiveNotification, NSApplication.didHideNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.appDidResignActive()
                }
            }
        }
        nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkAutoLock()
                self?.appDidBecomeActive()
            }
        }
        dnc.addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncSystemAppearance()
            }
        }
    }
}
