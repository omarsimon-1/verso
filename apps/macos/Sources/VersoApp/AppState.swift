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

public enum OverlayPanel: Equatable {
    case none
    case search
    case calendar
    case shortcuts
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

    // Day & draft state
    public var currentDay: VersoDayKey = .today()
    public var draftEntry: VersoEntry = VersoEntry()
    public var draftSaved: Bool = false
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
    public var idleMinutes: Int = 5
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
                    self.completeUnlock(vault: v, entries: es, password: password)
                case .failure(let err):
                    self.lockMessage = err.localizedDescription
                }
            }
        }
    }

    public func completeUnlock(vault: VersoVault, entries: [VersoEntry], password: String? = nil) {
        self.vault = vault
        self.entries = entries
        self.lastUnlockPassword = password
        self.pwMode = .unlock
        self.lockMessage = ""
        self.currentDay = .today()
        self.draftEntry = VersoEntry()
        self.draftSaved = false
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

    public func lock() {
        guard isUnlocked else { return }
        saveDraftNow()
        saveTask?.cancel()
        saveTask = nil

        vault?.close()
        vault = nil
        entries = []
        draftEntry = VersoEntry()
        draftSaved = false
        draftPlainTail = ""
        lastUnlockPassword = nil
        veilChars = nil
        activeOverlay = .none
        searchQuery = ""
        searchHits = []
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
                let text = VersoText.plain(e.text)
                    .split(whereSeparator: { $0.isWhitespace })
                    .joined(separator: " ")
                seen.append((d, String(text.prefix(70))))
            }
        }
        return seen.reversed()
    }

    public func updateDraftText(_ markdown: String, plainText: String? = nil) {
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
            draftEntry.created = VersoEntry.formatLocalRFC3339(now)
            draftEntry.id = VersoEntry.makeEntryID(from: now)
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
            draftEntry = VersoEntry()
            draftSaved = false
            draftPlainTail = ""
        }
        editorReloadToken = UUID()
        focusDraftToken = UUID()
    }

    public func goTo(_ day: VersoDayKey) {
        guard isUnlocked else { return }
        saveDraftNow()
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
        lock()
        ipcServer?.stop()
        ipcServer = nil
        idleTimer?.invalidate()
        idleTimer = nil
        cleanTempMedia()
    }

    private func startIdleWatchdog() {
        idleTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isUnlocked, self.idleMinutes > 0 else { return }
                let elapsed = Date().timeIntervalSince(self.lastActivity)
                if elapsed > TimeInterval(self.idleMinutes * 60) {
                    self.lock()
                }
            }
        }
    }

    private func observeSystemEvents() {
        let ws = NSWorkspace.shared.notificationCenter
        let lockNames: [NSNotification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ]
        for name in lockNames {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.lock()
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
                    self?.lock()
                }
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
