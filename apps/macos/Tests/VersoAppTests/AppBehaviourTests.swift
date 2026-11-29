import AppKit
import Foundation
import SwiftUI
import Testing
@testable import VersoApp
@testable import VersoCore

/// A throwaway journal + config dir. Never touches a real journal, demo-vault or demo-config.
@MainActor
private final class Sandbox {
    let root: URL
    let vaultDir: URL
    let env: VersoLaunchEnvironment

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("verso-app-test-\(UUID().uuidString)", isDirectory: true)
        vaultDir = root.appendingPathComponent("vault", isDirectory: true)
        let config = root.appendingPathComponent("config", isDirectory: true)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        env = VersoLaunchEnvironment(
            isDemo: true, vaultDir: vaultDir, configDir: config,
            socketPath: root.appendingPathComponent("t.sock")
        )
        env.applyToProcessEnvironment()
    }

    func unlockedState(entries seed: [VersoEntry] = []) throws -> AppState {
        let vault = try VersoVault.create(at: vaultDir, password: "test-password")
        for e in seed { try vault.saveEntry(e) }
        let state = AppState(launchEnv: env, startIPC: false)
        state.completeUnlock(vault: vault, entries: try vault.loadEntries(), password: "test-password")
        return state
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }
}

private func findSubview<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
    if let v = view as? T { return v }
    for s in view.subviews {
        if let f = findSubview(type, in: s) { return f }
    }
    return nil
}

private func offscreenWindow(_ size: NSSize = NSSize(width: 700, height: 600)) -> NSWindow {
    let w = NSWindow(
        contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size),
        styleMask: [.titled, .closable, .resizable],
        backing: .buffered, defer: false
    )
    w.isReleasedWhenClosed = false
    return w
}

private struct StubRunner: VersoPromptRunner {
    final class Box: @unchecked Sendable { var prompts: [String] = [] }
    let box = Box()
    let reply: String
    func run(prompt: String) async throws -> String {
        box.prompts.append(prompt)
        return reply
    }
}

/// Lets the run loop close the current undo group, as it does after every real key press.
@MainActor
private func tick() {
    RunLoop.main.run(until: Date().addingTimeInterval(0.005))
}

private func day(_ offset: Int) -> VersoDayKey { VersoDayKey.today().adding(days: offset) }

private func entry(_ id: String, _ d: VersoDayKey, _ text: String, private p: Bool = false) -> VersoEntry {
    VersoEntry(id: id, created: "\(d.isoString)T08:00:00.000000-08:00", text: text, media: [], private: p)
}

@Suite("App behaviour", .serialized)
@MainActor
struct AppBehaviourTests {
    // MARK: P0 — locking

    @Test("Closing the main window (⌘W) locks; a reopened window builds only the lock screen")
    func windowCloseLocks() throws {
        let box = try Sandbox()
        let state = try box.unlockedState(entries: [entry("a", day(-1), "yesterday's secret words")])
        #expect(state.isUnlocked && !state.entries.isEmpty)

        // The same path the app uses: the delegate watches the real NSWindow hosting RootView.
        let delegate = VersoAppDelegate()
        delegate.state = state
        let win = offscreenWindow()
        win.contentView = NSHostingView(rootView: RootView(state: state))
        delegate.watchMainWindow(win)
        win.performClose(nil) // what ⌘W and the red close button send

        #expect(!state.isUnlocked)
        #expect(state.entries.isEmpty)
        #expect(state.draftEntry.text.isEmpty)
        #expect(state.lastLockReason == .windowClosed)
        #expect(RootView.showsLockScreen(state))

        // Reopen (Dock click / new window): the new window shows the lock UI, not the journal.
        let again = offscreenWindow()
        let host = NSHostingView(rootView: RootView(state: state).frame(width: 700, height: 600))
        again.contentView = host
        delegate.watchMainWindow(again)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        #expect(!state.isUnlocked)
        #expect(findSubview(NSSecureTextField.self, in: host) != nil)
        #expect(findSubview(VersoNSTextView.self, in: host) == nil)
        again.close()
    }

    @Test("A window appearing while no window was open never shows an unlocked journal")
    func staleUnlockedStateLocksOnAppear() throws {
        let box = try Sandbox()
        let state = try box.unlockedState()
        state.mainWindowWillAppear(alreadyOpen: 0)
        #expect(!state.isUnlocked)
        #expect(RootView.showsLockScreen(state))
    }

    @Test("Hidden or in the background past the grace period locks; coming back in time does not")
    func hideGrace() throws {
        let box = try Sandbox()
        let state = try box.unlockedState()
        state.idleMinutes = 0
        let t0 = Date()
        state.appDidResignActive(at: t0)
        state.checkAutoLock(now: t0.addingTimeInterval(state.hideGraceSeconds - 1))
        #expect(state.isUnlocked)
        state.appDidBecomeActive()
        state.checkAutoLock(now: t0.addingTimeInterval(state.hideGraceSeconds * 10))
        #expect(state.isUnlocked)

        state.appDidResignActive(at: t0)
        state.checkAutoLock(now: t0.addingTimeInterval(state.hideGraceSeconds))
        #expect(!state.isUnlocked)
        #expect(state.lastLockReason == .hidden)
    }

    @Test("Idle timeout locks after the chosen minutes; off only disables the idle timer")
    func idleTimeout() throws {
        let box = try Sandbox()
        let state = try box.unlockedState()
        state.setIdleMinutes(5)
        #expect(VersoConfig.get("idle-minutes") == "5")
        let t = state.lastActivity
        state.checkAutoLock(now: t.addingTimeInterval(4 * 60))
        #expect(state.isUnlocked)
        state.setIdleMinutes(0)
        state.checkAutoLock(now: t.addingTimeInterval(3600))
        #expect(state.isUnlocked)
        state.setIdleMinutes(1)
        state.checkAutoLock(now: t.addingTimeInterval(61))
        #expect(!state.isUnlocked)
        #expect(state.lastLockReason == .idle)
    }

    @Test("A correct password opens the lock first, then the journal; locking mid-reveal keeps it locked")
    func unlockReveal() async throws {
        let box = try Sandbox()
        let vault = try VersoVault.create(at: box.vaultDir, password: "test-password")
        let state = AppState(launchEnv: box.env, startIPC: false)
        state.unlockRevealDelay = .milliseconds(60)

        state.revealThenUnlock(vault: vault, entries: [], password: "test-password", created: false)
        #expect(state.isRevealingUnlock)
        #expect(!state.isUnlocked)
        #expect(RootView.showsLockScreen(state))
        try await Task.sleep(for: .milliseconds(200))
        #expect(!state.isRevealingUnlock)
        #expect(state.isUnlocked)

        state.lock()
        let again = try VersoVault.open(at: box.vaultDir, password: "test-password")
        state.revealThenUnlock(vault: again, entries: [], password: "test-password", created: false)
        state.lock(reason: .sleep)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!state.isUnlocked)
        #expect(!state.isRevealingUnlock)
    }

    // MARK: 2A — dividers and prompts delete whole, with undo

    @Test("A mid-entry divider deletes as one unit by Backspace or selection, and ⌘Z / ⇧⌘Z undo and redo it")
    func dividerDeleteAndUndo() {
        let tv = VersoNSTextView(editable: true)
        tv.loadMarkdown("first\nsecond")
        tv.setSelectedRange(NSRange(location: 6, length: 0))
        tv.performEditorAction(.insertDivider)
        tick()
        #expect(tv.currentMarkdown() == "first\n***\nsecond")

        // Backspace from the start of the following line removes the whole rule.
        let ns = tv.string as NSString
        let second = ns.range(of: "second").location
        tv.setSelectedRange(NSRange(location: second, length: 0))
        tv.deleteBackward(nil)
        tick()
        #expect(tv.currentMarkdown() == "first\nsecond")
        #expect(!tv.string.contains("─"))

        tv.undo(nil)

        tick()
        #expect(tv.currentMarkdown() == "first\n***\nsecond")
        tv.redo(nil)
        tick()
        #expect(tv.currentMarkdown() == "first\nsecond")
        tv.undo(nil)
        tick()

        // Selecting part of the rule and deleting removes the rule whole.
        let rule = (tv.string as NSString).range(of: VersoText.hrDisplayText)
        tv.setSelectedRange(NSRange(location: rule.location + 2, length: 4))
        tv.deleteBackward(nil)
        tick()
        #expect(tv.currentMarkdown() == "first\nsecond")
        tv.undo(nil)
        tick()
        #expect(tv.currentMarkdown() == "first\n***\nsecond")

        // Forward Delete on the rule.
        tv.setSelectedRange(NSRange(location: rule.location, length: 0))
        tv.deleteForward(nil)
        tick()
        #expect(tv.currentMarkdown() == "first\nsecond")
    }

    @Test("A prompt block and a private mark also delete whole and undo")
    func promptAndPrivateDelete() {
        let tv = VersoNSTextView(editable: true)
        tv.loadMarkdown("")
        tv.performEditorAction(.insertPrompt("How do you feel about the move now?"))
        tick()
        tv.insertText("Settled.", replacementRange: tv.selectedRange())
        #expect(tv.currentMarkdown() == "<!--prompt--> How do you feel about the move now?\nSettled.")
        let start = (tv.string as NSString).range(of: "Settled").location
        tv.setSelectedRange(NSRange(location: start, length: 0))
        tv.deleteBackward(nil)
        tick()
        #expect(tv.currentMarkdown() == "Settled.")
        tv.undo(nil)
        tick()
        #expect(tv.currentMarkdown().hasPrefix("<!--prompt--> How do you feel"))

        let pv = VersoNSTextView(editable: true)
        pv.loadMarkdown("open\n***\nsecret")
        pv.setSelectedRange(NSRange(location: (pv.string as NSString).length, length: 0))
        pv.performEditorAction(.togglePrivateSection)
        tick()
        #expect(pv.currentMarkdown() == "open\n***\n<!--private-->\nsecret")
        let s = (pv.string as NSString).range(of: "secret").location
        pv.setSelectedRange(NSRange(location: s, length: 0))
        pv.deleteBackward(nil)
        tick()
        #expect(pv.currentMarkdown() == "open\n***\nsecret")
        pv.undo(nil)
        tick()
        #expect(pv.currentMarkdown() == "open\n***\n<!--private-->\nsecret")
    }

    // MARK: 2B + 3 — finishing an entry

    @Test("⌘↩ starts a timestamped entry at once; ⌘Z or Backspace at its start un-finishes it")
    func finishEntryUndoAndTimestamp() throws {
        let box = try Sandbox()
        let state = try box.unlockedState()
        state.updateDraftText("Morning pages, first entry.")
        state.saveDraftNow()
        let firstID = state.draftEntry.id
        #expect(state.draftSaved)

        let before = Date()
        state.newEntry()
        #expect(state.draftEntry.text.isEmpty)
        #expect(state.finishedEntriesForCurrentDay.map(\.id) == [firstID])
        let created = try #require(VersoEntry.parseRFC3339(state.draftEntry.created))
        #expect(abs(created.timeIntervalSince(before)) < 2)
        #expect(!state.draftStampLabel.isEmpty)
        #expect(state.draftStampLabel == state.draftEntry.timeLabel)
        #expect(state.canUndoFinish)

        // ⌘Z in the editor with nothing to undo there un-finishes the entry.
        let tv = VersoNSTextView(editable: true)
        tv.loadMarkdown(state.draftEntry.text)
        tv.onUndoFinish = { state.undoFinishEntry() }
        tv.undo(nil)
        #expect(state.draftEntry.id == firstID)
        #expect(state.draftEntry.text == "Morning pages, first entry.")
        #expect(state.finishedEntriesForCurrentDay.isEmpty)

        // Backspace at the very start of the new draft does the same.
        state.newEntry()
        let tv2 = VersoNSTextView(editable: true)
        tv2.loadMarkdown("")
        tv2.onUndoFinish = { state.undoFinishEntry() }
        tv2.deleteBackward(nil)
        #expect(state.draftEntry.id == firstID)
        #expect(state.finishedEntriesForCurrentDay.isEmpty)

        // Once something is written in the new entry it keeps the time it began.
        state.newEntry()
        let startedAt = state.draftEntry.created
        state.updateDraftText("second thoughts")
        #expect(!state.canUndoFinish)
        state.saveDraftNow()
        #expect(state.draftEntry.created == startedAt)
        #expect(!state.undoFinishEntry())
    }

    // MARK: A — human-only text

    @Test("The editor refuses external text, accepts Verso's own copied text and still takes images")
    func editorPastePolicy() {
        let pb = NSPasteboard(name: NSPasteboard.Name("app.verso.test-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        let tv = VersoNSTextView(editable: true)
        tv.loadMarkdown("mine")
        var refused = 0
        var images = 0
        tv.onRefusedText = { refused += 1 }
        tv.onAttachImageData = { _, _, _ in images += 1 }
        tv.setSelectedRange(NSRange(location: 4, length: 0))

        pb.clearContents()
        pb.setString(" pasted from a website", forType: .string)
        #expect(!tv.pasteFrom(pb))
        #expect(tv.string == "mine")
        #expect(refused == 1)
        // Drag-and-drop and Services both arrive through readSelection.
        #expect(!tv.readSelection(from: pb, type: .string))
        #expect(tv.validRequestor(forSendType: nil, returnType: .string) == nil)

        // Copy from a Verso text view (here a finished, read-only entry) marks the clip.
        let finished = VersoNSTextView(editable: false)
        finished.loadMarkdown(" and quoted from an old entry")
        finished.setSelectedRange(NSRange(location: 0, length: (finished.string as NSString).length))
        pb.clearContents()
        // The same call ⌘C / ⌘X / dragging make.
        #expect(finished.writeSelection(to: pb, types: finished.writablePasteboardTypes))
        #expect(VersoTypedTextMarker.isGenuine(pb))
        #expect(tv.pasteFrom(pb))
        #expect(tv.string == "mine and quoted from an old entry")

        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        pb.clearContents()
        pb.setData(rep.representation(using: .png, properties: [:])!, forType: .png)
        #expect(tv.pasteFrom(pb))
        #expect(images == 1)
    }

    // MARK: 4 — writing assistance

    @Test("Writing assistance is off by default in a fresh config and toggling flips the draft's flags")
    func writingAssistanceOnDraft() throws {
        let box = try Sandbox()
        let state = AppState(launchEnv: box.env, startIPC: false)
        #expect(state.writingAssistance == VersoWritingAssistance())
        let tv = VersoNSTextView(editable: true)
        tv.writingAssistance = state.writingAssistance
        #expect(!tv.isContinuousSpellCheckingEnabled)
        #expect(!tv.isAutomaticSpellingCorrectionEnabled)

        state.setWritingAssistance(VersoWritingAssistance(spellCheck: true, autocorrect: true, capitalizeSentences: true, capitalizeI: true))
        #expect(VersoConfig.get("spell-check") == "1")
        tv.writingAssistance = state.writingAssistance
        #expect(tv.isContinuousSpellCheckingEnabled)
        #expect(tv.isAutomaticSpellingCorrectionEnabled)

        tv.loadMarkdown("")
        for ch in ["s", "o", " ", "i", " ", "w", "o", "n", "."] {
            tv.insertText(ch, replacementRange: tv.selectedRange())
        }
        #expect(tv.string == "So I won.")
        // A read-only finished entry never spell-checks.
        #expect(!VersoNSTextView(editable: false).isContinuousSpellCheckingEnabled)
    }

    // MARK: 1 — lock screen focus

    @Test("Click-anywhere on the lock screen focuses the first empty field, then the active one")
    func lockFocus() {
        let win = offscreenWindow()
        let a = NSSecureTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 22))
        let b = NSSecureTextField(frame: NSRect(x: 10, y: 50, width: 200, height: 22))
        win.contentView?.addSubview(a)
        win.contentView?.addSubview(b)
        let focus = LockFocusController()
        focus.register(a, index: 0)
        focus.register(b, index: 1)

        #expect(focus.focusFirstEmpty() == 0)
        #expect(a.currentEditor() != nil && win.firstResponder === a.currentEditor())
        a.stringValue = "typed"
        #expect(focus.focusFirstEmpty() == 1)
        #expect(win.firstResponder === b.currentEditor())
        b.stringValue = "typed"
        focus.active = 0
        #expect(focus.focusFirstEmpty() == 0)
        win.close()
    }

    // MARK: B — Reflect

    @Test("Reflect sends only public, prompt-free text and inserts a marked question that is not counted")
    func promptMe() async throws {
        let box = try Sandbox()
        let state = try box.unlockedState(entries: [
            entry("1", day(-3), "Walked the harbour and felt *restless* about the job."),
            entry("2", day(-2), "the private diagnosis", private: true),
            entry("3", day(-1), "calm day\n***\n<!--private-->\nhidden worry"),
        ])
        let statsBefore = VersoJournalStats.compute(entries: state.entries, month: VersoDayKey.today().firstOfMonth)
        let stub = StubRunner(reply: "\"Three days ago you felt restless about the job — how does it sit with you now?\"\n")
        state.promptRunnerOverride = stub
        state.promptSource = .lastTwoWeeks
        await state.runPrompt()

        let sent = try #require(stub.box.prompts.first)
        #expect(sent.contains("restless"))
        #expect(sent.contains("calm day"))
        #expect(!sent.contains("diagnosis"))
        #expect(!sent.contains("hidden worry"))
        #expect(state.draftEntry.text.hasPrefix("<!--prompt--> Three days ago you felt restless"))
        state.saveDraftNow()
        let statsAfter = VersoJournalStats.compute(entries: state.entries, month: VersoDayKey.today().firstOfMonth)
        #expect(statsAfter == statsBefore)

        // A later Reflect never sends that question back as if it were the writer's words.
        state.newEntry()
        await state.runPrompt()
        #expect(stub.box.prompts.count == 2)
        #expect(!stub.box.prompts[1].contains("how does it sit with you now"))

        // Nothing public in range: say so, and do not call the model.
        state.promptSource = .custom(from: day(-2), to: day(-2))
        state.promptCustomFrom = day(-2)
        state.promptCustomTo = day(-2)
        await state.runPrompt()
        #expect(stub.box.prompts.count == 2)
        #expect(state.promptStatus.contains("Nothing was asked"))
    }

    @Test("The walkthrough flag lives in the (isolated) config dir")
    func walkthroughFlag() throws {
        let box = try Sandbox()
        let state = try box.unlockedState()
        #expect(!state.walkthroughSeen)
        state.openWalkthrough()
        #expect(state.activeOverlay == .walkthrough)
        state.finishWalkthrough()
        #expect(state.walkthroughSeen)
        #expect(FileManager.default.fileExists(atPath: box.env.configDir.appendingPathComponent("walkthrough-seen").path))
    }
}
