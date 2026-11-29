import AppKit
import Foundation
import Testing
@testable import VersoCore

private func makeTempDir(_ name: String) throws -> URL {
    let base = FileManager.default.temporaryDirectory
        .appendingPathComponent("verso-swift-test-\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    return base
}

private func repoRoot() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // VersoCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // macos
        .deletingLastPathComponent() // apps
        .deletingLastPathComponent() // repo root
}

private func runCLI(_ args: [String], env: [String: String]) throws -> (status: Int32, stdout: String, stderr: String) {
    let bin = repoRoot().appendingPathComponent("target/aarch64-apple-darwin/release/verso")
    let proc = Process()
    proc.executableURL = bin
    proc.arguments = args
    var fullEnv = ProcessInfo.processInfo.environment
    for (k, v) in env { fullEnv[k] = v }
    proc.environment = fullEnv
    let outPipe = Pipe()
    let errPipe = Pipe()
    proc.standardOutput = outPipe
    proc.standardError = errPipe
    try proc.run()
    proc.waitUntilExit()
    let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    return (proc.terminationStatus, out, err)
}

@Suite("VersoCore FFI & Interop")
struct VersoCoreTests {
    @Test("Vault round-trip, media byte identity, wrong password, password change, vault ID preserved")
    func vaultInteropAndRoundtrip() throws {
        let dir = try makeTempDir("vault")
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(!VersoVault.exists(at: dir))

        let vault = try VersoVault.create(at: dir, password: "alpha-password")
        #expect(VersoVault.exists(at: dir))
        let originalID = try #require(VersoVault.vaultID(at: dir))
        #expect(!originalID.isEmpty)

        // Import an image (bytes) and a >1 MiB video file (multi-chunk STREAM)
        let imgBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4, 5])
        let imgMedia = try vault.importMedia(bytes: imgBytes, name: "harbour.png", ext: "png", video: false)
        #expect(!imgMedia.video)

        let videoSize = (1 << 20) + 4097 // > 1 MiB chunk boundary
        var videoBytes = Data(count: videoSize)
        for i in 0..<videoSize { videoBytes[i] = UInt8(i % 251) }
        let videoSrc = dir.appendingPathComponent("boats.mp4")
        try videoBytes.write(to: videoSrc)
        let vidMedia = try vault.importMedia(from: videoSrc)
        try FileManager.default.removeItem(at: videoSrc)
        #expect(vidMedia.video)

        let entry = VersoEntry(
            id: "20261128T091500123",
            created: "2026-11-28T09:15:00.123000-08:00",
            text: "# Morning\nCoffee by the **harbour** and *quiet* water.\n***\n<!--private-->\nSecret thought",
            media: [imgMedia, vidMedia],
            private: false
        )
        try vault.saveEntry(entry)

        // Verify ciphertext on disk does not contain plaintext
        let rawEnc = try Data(contentsOf: dir.appendingPathComponent("entries/\(entry.id).enc"))
        #expect(rawEnc.range(of: Data("harbour".utf8)) == nil)
        vault.close()

        // Wrong password must fail
        #expect(throws: VersoError.self) {
            _ = try VersoVault.open(at: dir, password: "wrong-password")
        }

        // Reopen with original password and verify byte-identical round-trip
        let reopened = try VersoVault.open(at: dir, password: "alpha-password")
        let loaded = try reopened.loadEntries()
        #expect(loaded.count == 1)
        #expect(loaded[0].id == entry.id)
        #expect(loaded[0].text == entry.text)
        #expect(loaded[0].media == entry.media)
        #expect(loaded[0].timeLabel == "9:15 AM")
        #expect(loaded[0].dayKey == VersoDayKey(year: 2026, month: 11, day: 28))

        let gotImg = try reopened.readMedia(file: imgMedia.file)
        #expect(gotImg == imgBytes)

        let gotVid = try reopened.readMedia(file: vidMedia.file)
        #expect(gotVid == videoBytes)

        let decryptedVidPath = dir.appendingPathComponent("decrypted.mp4")
        try reopened.decryptMedia(file: vidMedia.file, to: decryptedVidPath)
        #expect(try Data(contentsOf: decryptedVidPath) == videoBytes)
        try FileManager.default.removeItem(at: decryptedVidPath)

        // Change password: keeps entries and preserves vault ID
        try reopened.changePassword(to: "beta-password")
        reopened.close()

        #expect(VersoVault.vaultID(at: dir) == originalID)
        #expect(throws: VersoError.self) {
            _ = try VersoVault.open(at: dir, password: "alpha-password")
        }
        let afterChange = try VersoVault.open(at: dir, password: "beta-password")
        #expect(try afterChange.loadEntries().first?.text == entry.text)
        #expect(try afterChange.readMedia(file: vidMedia.file) == videoBytes)

        // Export + incremental backup
        let exportDir = dir.appendingPathComponent("export", isDirectory: true)
        let exportedDays = try afterChange.export(entries: loaded, to: exportDir)
        #expect(exportedDays == 1)
        let mdOut = try String(contentsOf: exportDir.appendingPathComponent("2026-11-28.md"), encoding: .utf8)
        #expect(mdOut.contains("Saturday, November 28, 2026"))
        #expect(mdOut.contains("media/\(imgMedia.file)"))
        #expect(try Data(contentsOf: exportDir.appendingPathComponent("media/\(vidMedia.file)")) == videoBytes)

        afterChange.close()

        let backupDir = dir.appendingPathComponent("backup", isDirectory: true)
        let firstCopy = try VersoVault.backup(from: dir, to: backupDir)
        #expect(firstCopy == 4) // vault.json + 1 entry + 2 media
        let secondCopy = try VersoVault.backup(from: dir, to: backupDir)
        #expect(secondCopy == 0)

        // Verify Rust CLI backup command also recognizes the Swift-created vault
        let cliBackupDir = dir.appendingPathComponent("cli-backup", isDirectory: true)
        let cliRes = try runCLI(
            ["backup", cliBackupDir.path],
            env: ["VERSO_DIR": dir.path, "VERSO_CONFIG_DIR": dir.appendingPathComponent("cfg").path]
        )
        #expect(cliRes.status == 0)
        #expect(cliRes.stdout.contains("Backed up 4 file(s)"))
        #expect(VersoVault.vaultID(at: cliBackupDir) == originalID)
        let fromCliBackup = try VersoVault.open(at: cliBackupDir, password: "beta-password")
        #expect(try fromCliBackup.loadEntries().count == 1)
        fromCliBackup.close()
    }

    @Test("Markdown golden round-trips match Rust parser/serializer")
    func markdownGoldenRoundtrips() throws {
        let samples = [
            "plain text",
            "some **bold** and *italic* and ~~gone~~ and `code`",
            "**bold *both* bold**",
            "# Title\n## Sub\n> quoted *line*\n- one\n- **two**\n\nlast",
            "literal \\* star and \\\\ slash",
            "above\n***\nbelow",
            "open\n***\n<!--private-->\nsecret\n***\nopen again",
            "",
        ]
        for md in samples {
            let parsed = VersoText.parseMarkdown(md)
            let serialized = try VersoText.serializeMarkdown(parsed)
            #expect(serialized == md)
        }
    }

    @Test("Private section withholding and search")
    func privateSectionsAndSearch() throws {
        #expect(VersoText.publicText("all open") == "all open")
        #expect(VersoText.publicText("<!--private-->\nsecret") == nil)
        #expect(VersoText.publicText("life\n***\n<!--private-->\nsecret plan\n***\nwork") == "life\n***\nwork")
        #expect(!VersoText.plain("<!--private-->\nhello").contains("private"))

        let entries = [
            VersoEntry(id: "e1", created: "2025-11-11T08:00:00-08:00", text: "First frost on the road."),
            VersoEntry(id: "e2", created: "2026-11-28T13:15:00-08:00", text: "Walked by the **harbour**."),
        ]
        let wordHits = try VersoText.search(entries: entries, query: "harbour")
        #expect(wordHits.count == 1)
        #expect(wordHits[0].id == "e2")

        let dateHits = try VersoText.search(entries: entries, query: "2025-11")
        #expect(dateHits.count == 1)
        #expect(dateHits[0].date == "2025-11-11")
    }

    @Test("IPC Unix socket server interoperates with bundled Rust verso CLI and withholds private sections")
    func ipcServerWithRustCLI() throws {
        let dir = try makeTempDir("ipc")
        defer { try? FileManager.default.removeItem(at: dir) }

        let shortID = String(UUID().uuidString.prefix(8))
        let sock = URL(fileURLWithPath: "/tmp/verso-test-\(shortID).sock")
        defer { try? FileManager.default.removeItem(at: sock) }
        setenv("VERSO_SOCKET", sock.path, 1)
        defer { unsetenv("VERSO_SOCKET") }

        let vault = try VersoVault.create(at: dir, password: "pw")
        let e1 = VersoEntry(
            id: "e1",
            created: "2026-11-28T07:40:00-08:00",
            text: "Public harbour note\n***\n<!--private-->\nTop secret diary line"
        )
        let e2 = VersoEntry(
            id: "e2",
            created: "2026-11-28T09:00:00-08:00",
            text: "Entirely private entry",
            private: true
        )
        try vault.saveEntry(e1)
        try vault.saveEntry(e2)

        final class NotesCollector: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [String] = []
            func append(_ s: String) {
                lock.lock()
                items.append(s)
                lock.unlock()
            }
            var values: [String] {
                lock.lock()
                defer { lock.unlock() }
                return items
            }
        }
        let notes = NotesCollector()
        let server = try VersoIpcServer { note in
            notes.append(note)
        }
        defer { server.stop() }

        let env = ["VERSO_SOCKET": sock.path, "VERSO_DIR": dir.path]

        // Locked status
        let lockedStatus = try runCLI(["status"], env: env)
        #expect(lockedStatus.status == 0)
        #expect(lockedStatus.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "locked")

        // Unlocked state
        try server.updateState(vault: vault, entries: [e1, e2])

        let unlockedStatus = try runCLI(["status"], env: env)
        #expect(unlockedStatus.status == 0)
        #expect(unlockedStatus.stdout.contains("unlocked, 1 entries"))

        let readRes = try runCLI(["read", "--all"], env: env)
        #expect(readRes.status == 0)
        #expect(readRes.stdout.contains("Public harbour note"))
        #expect(!readRes.stdout.contains("Top secret diary line"))
        #expect(!readRes.stdout.contains("Entirely private entry"))

        let searchSecret = try runCLI(["search", "secret"], env: env)
        #expect(searchSecret.status == 0)
        #expect(searchSecret.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        let searchPublic = try runCLI(["search", "harbour"], env: env)
        #expect(searchPublic.status == 0)
        #expect(searchPublic.stdout.contains("Public harbour note"))

        // Verify `verso mcp` stdio JSON-RPC against live socket server
        let mcpBin = repoRoot().appendingPathComponent("target/aarch64-apple-darwin/release/verso")
        let mcpProc = Process()
        mcpProc.executableURL = mcpBin
        mcpProc.arguments = ["mcp"]
        var mcpEnv = ProcessInfo.processInfo.environment
        for (k, v) in env { mcpEnv[k] = v }
        mcpProc.environment = mcpEnv
        let inPipe = Pipe()
        let outPipe = Pipe()
        mcpProc.standardInput = inPipe
        mcpProc.standardOutput = outPipe
        try mcpProc.run()
        let reqs = """
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}
        {"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}
        {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"journal_search","arguments":{"query":"harbour"}}}
        {"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"journal_search","arguments":{"query":"secret"}}}
        """ + "\n"
        inPipe.fileHandleForWriting.write(Data(reqs.utf8))
        inPipe.fileHandleForWriting.closeFile()
        mcpProc.waitUntilExit()
        let mcpOut = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(mcpProc.terminationStatus == 0)
        #expect(mcpOut.contains("\"journal_search\""))
        #expect(mcpOut.contains("Public harbour note"))
        #expect(!mcpOut.contains("Top secret diary line"))

        // Lock clears state
        try server.updateState(vault: nil, entries: [])
        let relocked = try runCLI(["status"], env: env)
        #expect(relocked.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "locked")

        vault.close()
    }

    @Test("Streaks and monthly/all-time stats")
    func statsComputation() {
        let today = VersoDayKey(year: 2026, month: 11, day: 28)
        let entries = [
            VersoEntry(id: "1", created: "2026-10-30T10:00:00-08:00", text: "one two"),
            VersoEntry(id: "2", created: "2026-10-31T10:00:00-08:00", text: "three four five"),
            VersoEntry(id: "3", created: "2026-11-01T10:00:00-08:00", text: "six"),
            VersoEntry(id: "4", created: "2026-11-27T10:00:00-08:00", text: "**seven** eight"),
            VersoEntry(id: "5", created: "2026-11-28T10:00:00-08:00", text: "nine"),
        ]
        let stats = VersoJournalStats.compute(entries: entries, month: today.firstOfMonth, today: today)
        #expect(stats.monthDays == 3)
        #expect(stats.monthWords == 4) // six, seven, eight, nine
        #expect(stats.totalDays == 5)
        #expect(stats.totalWords == 9)
        #expect(stats.currentStreak == 2) // Nov 27, 28
        #expect(stats.longestStreak == 3) // Oct 30, 31, Nov 1
    }

    @Test("RichText NSAttributedString golden round-trips match Linux markup")
    func richTextGoldenRoundtrips() {
        let style = VersoStyleConfig.defaultConfig(fontSize: 14, isDark: false)
        let samples = [
            "plain text",
            "some **bold** and *italic* and ~~gone~~ and `code`",
            "**bold *both* bold**",
            "# Title\n## Sub\n> quoted *line*\n- one\n- **two**\n\nlast",
            "literal \\* star and \\\\ slash",
            "above\n***\nbelow",
            "open\n***\n<!--private-->\nsecret\n***\nopen again",
            "",
        ]
        for md in samples {
            let attr = VersoRichText.attributedString(fromMarkdown: md, style: style)
            let out = VersoRichText.markdown(from: attr)
            #expect(out == md)
        }
    }

    @Test("RichText formatting shortcuts mirror Linux markdown.rs Fmt tests")
    func richTextTypingFollowsShortcuts() {
        let style = VersoStyleConfig.defaultConfig(fontSize: 14, isDark: false)
        let storage = NSTextStorage()
        var pending: (location: Int, inline: Set<String>, block: String?)? = nil
        var sel = NSRange(location: 0, length: 0)

        func type(_ s: String) {
            let (inline, block) = VersoRichText.activeFormat(in: storage, at: sel.location, pending: pending)
            let attrs = style.attributes(inline: inline, block: block)
            storage.replaceCharacters(in: sel, with: NSAttributedString(string: s, attributes: attrs))
            sel = NSRange(location: sel.location + (s as NSString).length, length: 0)
            if s.contains("\n") {
                pending = nil
            } else if var p = pending {
                p.location = sel.location
                pending = p
            }
        }

        type("plain ")
        _ = VersoRichText.toggleInline("bold", in: storage, selection: sel, style: style, pending: &pending)
        type("bold ")
        type("more")
        _ = VersoRichText.toggleInline("bold", in: storage, selection: sel, style: style, pending: &pending)
        type(" done")
        #expect(VersoRichText.markdown(from: storage) == "plain **bold more** done")

        type("\n")
        _ = VersoRichText.setBlock("h1", in: storage, selection: sel, style: style, pending: &pending)
        type("Heading")
        type("\n")
        type("body")
        sel = VersoRichText.toggleBullet(in: storage, selection: sel, style: style)
        let nextSel = VersoRichText.handleReturn(in: storage, selection: sel, style: style)
        #expect(nextSel != nil)
        sel = nextSel!
        type("next")
        #expect(VersoRichText.markdown(from: storage) == "plain **bold more** done\n# Heading\n- body\n- next")

        // Block format chosen on empty line is undone by same shortcut
        type("\n")
        _ = VersoRichText.setBlock("h2", in: storage, selection: sel, style: style, pending: &pending)
        _ = VersoRichText.setBlock("h2", in: storage, selection: sel, style: style, pending: &pending)
        type("plain again")
        sel = VersoRichText.insertDivider(in: storage, selection: sel, style: style)
        type("after")
        #expect(VersoRichText.markdown(from: storage).hasSuffix("- next\nplain again\n***\nafter"))

        // Private marks only section under cursor, and toggles off again
        sel = VersoRichText.togglePrivateSection(in: storage, selection: sel, style: style)
        #expect(VersoRichText.markdown(from: storage).hasSuffix("plain again\n***\n<!--private-->\nafter"))
        type(" more")
        #expect(VersoRichText.markdown(from: storage).hasSuffix("***\n<!--private-->\nafter more"))
        sel = VersoRichText.togglePrivateSection(in: storage, selection: sel, style: style)
        #expect(VersoRichText.markdown(from: storage).hasSuffix("plain again\n***\nafter more"))
    }

    @Test("Demo mode isolates vault, config dir, socket path, and Keychain account from real journal")
    func demoEnvironmentIsolation() throws {
        let fakeHome = "/tmp/verso-fake-home-\(UUID().uuidString)"
        let normal = VersoLaunchEnvironment.resolve(
            arguments: ["Verso"],
            environment: [:],
            homeDir: fakeHome
        )
        let demo = VersoLaunchEnvironment.resolve(
            arguments: ["Verso", "--demo"],
            environment: [:],
            homeDir: fakeHome
        )

        #expect(!normal.isDemo)
        #expect(demo.isDemo)

        #expect(normal.vaultDir.path == "\(fakeHome)/.local/share/verso")
        #expect(demo.vaultDir.path == "\(fakeHome)/Sites/verso/demo-vault")
        #expect(normal.vaultDir != demo.vaultDir)

        #expect(normal.configDir.path == "\(fakeHome)/.config/verso")
        #expect(demo.configDir.path == "\(fakeHome)/Sites/verso/demo-config")
        #expect(normal.configDir != demo.configDir)

        #expect(normal.socketPath.lastPathComponent == "verso.sock")
        #expect(demo.socketPath.lastPathComponent == "verso-demo.sock")
        #expect(normal.socketPath != demo.socketPath)

        #expect(normal.keychainAccount(vaultID: "abc123") == "abc123")
        #expect(demo.keychainAccount(vaultID: "abc123") == "demo-abc123")
        #expect(normal.keychainAccount(vaultID: "abc123") != demo.keychainAccount(vaultID: "abc123"))

        // End-to-end Rust FFI config isolation check using temp dirs
        let realCfg = try makeTempDir("real-cfg")
        let demoCfg = try makeTempDir("demo-cfg")
        defer {
            try? FileManager.default.removeItem(at: realCfg)
            try? FileManager.default.removeItem(at: demoCfg)
        }
        let prevCfg = ProcessInfo.processInfo.environment["VERSO_CONFIG_DIR"]
        defer {
            if let prevCfg { setenv("VERSO_CONFIG_DIR", prevCfg, 1) } else { unsetenv("VERSO_CONFIG_DIR") }
        }

        setenv("VERSO_CONFIG_DIR", demoCfg.path, 1)
        VersoConfig.set("font-size", value: "18")
        #expect(VersoConfig.get("font-size") == "18")
        #expect(VersoConfig.get("sync-host") == nil)
        #expect(VersoConfig.get("backup-dir") == nil)
        #expect(!FileManager.default.fileExists(atPath: realCfg.appendingPathComponent("font-size").path))
    }
}
