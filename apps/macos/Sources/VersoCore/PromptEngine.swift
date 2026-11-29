import Foundation

// MARK: - "Prompt me": a question grounded in past entries

public enum VersoPromptSource: Equatable, Sendable, Hashable {
    case lastEntry
    case lastTwoWeeks
    case monthAgo
    case yearAgo
    case custom(from: VersoDayKey, to: VersoDayKey)

    public static let presets: [VersoPromptSource] = [.lastEntry, .lastTwoWeeks, .monthAgo, .yearAgo]

    public var title: String {
        switch self {
        case .lastEntry: return "Last entry"
        case .lastTwoWeeks: return "Last 2 weeks"
        case .monthAgo: return "1 month ago"
        case .yearAgo: return "1 year ago"
        case .custom: return "Custom range"
        }
    }

    /// What the agent is told the entries are, so the question can name the distance in time.
    var framing: String {
        switch self {
        case .lastEntry: return "my most recent journal entry"
        case .lastTwoWeeks: return "my journal entries from the last two weeks"
        case .monthAgo: return "my journal entries from about a month ago"
        case .yearAgo: return "my journal entries from about a year ago"
        case let .custom(from, to): return "my journal entries from \(from.isoString) to \(to.isoString)"
        }
    }
}

public struct VersoPromptMaterial: Equatable, Sendable {
    /// Public, prompt-free markdown, one block per day, oldest first. Never contains private text.
    public let markdown: String
    public let days: [VersoDayKey]
    public let entryCount: Int
    /// Entries marked private or with only private sections: never sent.
    public let withheldEntries: Int
    /// Private sections removed from otherwise public entries.
    public let withheldSections: Int

    public var isEmpty: Bool { markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public var summary: String {
        if entryCount == 0 && withheldEntries == 0 { return "nothing written" }
        var s = entryCount == 1 ? "1 entry" : "\(entryCount) entries"
        let held = withheldEntries + withheldSections
        if held > 0 { s += " · \(held) private withheld" }
        return s
    }
}

public enum VersoPromptEngine {
    /// The past entries a source covers, oldest first. The live draft never counts.
    public static func entries(
        for source: VersoPromptSource,
        in all: [VersoEntry],
        today: VersoDayKey = .today(),
        excludingID: String? = nil
    ) -> [VersoEntry] {
        let past = all
            .filter { $0.id != excludingID && !$0.id.isEmpty }
            .sorted { $0.created < $1.created }
        func window(_ center: VersoDayKey, _ radius: Int) -> [VersoEntry] {
            let lo = center.adding(days: -radius), hi = center.adding(days: radius)
            return past.filter { $0.dayKey >= lo && $0.dayKey <= hi && $0.dayKey < today }
        }
        func nearest(_ center: VersoDayKey, maxRadius: Int) -> [VersoEntry] {
            // Prefer the exact day ("on this day"), then widen a little at a time.
            for r in [0, 1, 3, maxRadius] {
                let w = window(center, r)
                if w.contains(where: isUsable) { return w }
            }
            return []
        }
        switch source {
        case .lastEntry:
            guard let last = past.last(where: isUsable) else { return [] }
            return [last]
        case .lastTwoWeeks:
            let lo = today.adding(days: -14)
            return past.filter { $0.dayKey >= lo }
        case .monthAgo:
            return nearest(today.adding(months: -1), maxRadius: 5)
        case .yearAgo:
            return nearest(today.adding(months: -12), maxRadius: 7)
        case let .custom(from, to):
            let (lo, hi) = from <= to ? (from, to) : (to, from)
            return past.filter { $0.dayKey >= lo && $0.dayKey <= hi }
        }
    }

    /// An entry that still says something once private parts and prompts are removed.
    static func isUsable(_ e: VersoEntry) -> Bool {
        guard !e.private, let pub = VersoText.publicText(e.text) else { return false }
        return !VersoText.plain(VersoText.withoutPrompts(pub)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Withholds exactly what the agent socket withholds (private entries and sections) and
    /// also drops earlier agent prompts, so only the writer's own public words remain.
    public static func material(from entries: [VersoEntry]) -> VersoPromptMaterial {
        var withheldEntries = 0, withheldSections = 0, count = 0
        var byDay: [VersoDayKey: [VersoEntry]] = [:]
        for e in entries {
            if e.private {
                withheldEntries += 1
                continue
            }
            guard let pub = VersoText.publicText(e.text) else {
                withheldEntries += 1
                continue
            }
            let marks = e.text.split(separator: "\n", omittingEmptySubsequences: false)
                .filter { $0 == VersoText.privateMarkerMD }.count
            withheldSections += marks
            let own = VersoText.withoutPrompts(pub)
            guard !VersoText.plain(own).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            var clean = e
            clean.text = own
            clean.media = []
            byDay[e.dayKey, default: []].append(clean)
            count += 1
        }
        let days = byDay.keys.sorted()
        let md = days.compactMap { d in try? VersoText.dayMarkdown(date: d, entries: byDay[d] ?? []) }
            .joined(separator: "\n\n")
        return VersoPromptMaterial(
            markdown: md,
            days: days,
            entryCount: count,
            withheldEntries: withheldEntries,
            withheldSections: withheldSections
        )
    }

    public static func instructions(for source: VersoPromptSource, today: VersoDayKey = .today()) -> String {
        """
        You are helping me keep a private daily journal. Today is \(today.headerTitle). \
        Below is \(source.framing). Write ONE short, warm, specific question (at most 40 words) \
        that invites me to reflect on how I have changed or grown since then, for example: \
        "A year ago you wrote that you felt X — how do you feel about that now?" \
        Refer to something I actually wrote. Address me as "you". Do not give advice, do not \
        summarise, do not use any tools. Reply with the question only, on one line.
        """
    }

    /// The full text handed to a backend on standard input (never on a command line).
    public static func prompt(source: VersoPromptSource, material: VersoPromptMaterial, today: VersoDayKey = .today()) -> String {
        instructions(for: source, today: today) + "\n\n" + material.markdown
    }

    /// Reduces a model reply to one clean question line.
    public static func cleanReply(_ reply: String) -> String {
        let firstPara = reply
            .replacingOccurrences(of: "\r", with: "")
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        var s = firstPara.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let quotes: Set<Character> = ["\"", "“", "”", "'", "*", "`"]
        while let f = s.first, quotes.contains(f) { s.removeFirst() }
        while let l = s.last, quotes.contains(l) { s.removeLast() }
        if s.lowercased().hasPrefix("question:") { s = String(s.dropFirst(9)).trimmingCharacters(in: .whitespaces) }
        if s.count > 320 { s = String(s.prefix(320)) + "…" }
        return s
    }
}

// MARK: - Backends

public enum VersoPromptBackend: String, CaseIterable, Sendable, Identifiable {
    case claude
    case codex
    case gemini
    case ollama

    public var id: String { rawValue }
    public static let configKey = "prompt-backend"
    public static let ollamaModelKey = "prompt-ollama-model"

    public var title: String {
        switch self {
        case .claude: return "Claude Code (claude)"
        case .codex: return "Codex (codex)"
        case .gemini: return "Gemini CLI (gemini)"
        case .ollama: return "Ollama (local model)"
        }
    }

    public var shortName: String {
        self == .ollama ? "ollama" : rawValue
    }

    public var detail: String {
        switch self {
        case .claude, .codex, .gemini:
            return "Uses the \(rawValue) command already signed in on this Mac. Entries go on its standard input, never on its command line."
        case .ollama:
            return "Runs on this Mac through Ollama at 127.0.0.1:11434. Nothing leaves the machine."
        }
    }

    /// Arguments for a one-off, non-interactive question read from standard input
    /// (matching `verso ask` in src/ipc.rs).
    public var cliArguments: [String] {
        switch self {
        case .claude: return ["-p"]
        case .codex: return ["exec", "--skip-git-repo-check", "-"]
        case .gemini: return ["-p", "Follow the instructions given on standard input."]
        case .ollama: return []
        }
    }

    public static func load(get: (String) -> String? = VersoConfig.get) -> VersoPromptBackend {
        get(configKey).flatMap(VersoPromptBackend.init(rawValue:)) ?? .claude
    }
}

public protocol VersoPromptRunner: Sendable {
    func run(prompt: String) async throws -> String
}

/// Finds agent CLIs the way a login shell would, since apps launched from Finder get a bare PATH.
public enum VersoCLILocator {
    public static func searchDirs(home: String = NSHomeDirectory(), env: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        var dirs = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        dirs += [
            "\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin",
            "\(home)/.npm-global/bin", "\(home)/.bun/bin", "\(home)/.volta/bin", "\(home)/.cargo/bin",
            "/usr/bin",
        ]
        let nvm = "\(home)/.nvm/versions/node"
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvm) {
            dirs += versions.sorted().reversed().map { "\(nvm)/\($0)/bin" }
        }
        var seen = Set<String>()
        return dirs.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public static func locate(_ name: String, dirs: [String] = searchDirs()) -> URL? {
        for d in dirs {
            let p = URL(fileURLWithPath: d).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: p.path) { return p }
        }
        return nil
    }
}

public struct VersoCLIPromptRunner: VersoPromptRunner {
    public let backend: VersoPromptBackend
    public let executable: URL
    public var timeout: TimeInterval = 180

    public init(backend: VersoPromptBackend, executable: URL) {
        self.backend = backend
        self.executable = executable
    }

    public func run(prompt: String) async throws -> String {
        let exe = executable, args = backend.cliArguments, name = backend.rawValue, limit = timeout
        return try await Task.detached(priority: .userInitiated) {
            let proc = Process()
            proc.executableURL = exe
            proc.arguments = args
            proc.currentDirectoryURL = FileManager.default.temporaryDirectory
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = VersoCLILocator.searchDirs().joined(separator: ":")
            proc.environment = env
            let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
            proc.standardInput = inPipe
            proc.standardOutput = outPipe
            proc.standardError = errPipe
            do { try proc.run() } catch { throw VersoError("\(name) could not be started.") }
            // Journal text goes on standard input only.
            inPipe.fileHandleForWriting.write(Data(prompt.utf8))
            try? inPipe.fileHandleForWriting.close()
            let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: killer)
            let out = outPipe.fileHandleForReading.readDataToEndOfFile()
            let err = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            killer.cancel()
            guard proc.terminationStatus == 0 else {
                let msg = String(data: err, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                throw VersoError("\(name) failed\(msg.isEmpty ? "" : ": " + String(msg.prefix(200)))")
            }
            return String(data: out, encoding: .utf8) ?? ""
        }.value
    }
}

public struct VersoOllamaPromptRunner: VersoPromptRunner {
    public let model: String?
    public let address: String

    public init(model: String?, address: String = ProcessInfo.processInfo.environment["VERSO_OLLAMA"] ?? "127.0.0.1:11434") {
        self.model = model
        self.address = address
    }

    public func run(prompt: String) async throws -> String {
        let base = URL(string: "http://\(address)")!
        let session = URLSession(configuration: .ephemeral)
        var chosen = model?.trimmingCharacters(in: .whitespaces) ?? ""
        if chosen.isEmpty {
            do {
                let (data, _) = try await session.data(from: base.appendingPathComponent("api/tags"))
                let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                let models = obj?["models"] as? [[String: Any]] ?? []
                chosen = models.first?["name"] as? String ?? ""
            } catch {
                throw VersoError("No local model server at \(address). Install Ollama and pull a model first.")
            }
            guard !chosen.isEmpty else { throw VersoError("Ollama has no models yet. Try: ollama pull llama3.2") }
        }
        var req = URLRequest(url: base.appendingPathComponent("api/generate"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 180
        req.httpBody = try JSONSerialization.data(withJSONObject: ["model": chosen, "prompt": prompt, "stream": false])
        let data: Data
        do {
            (data, _) = try await session.data(for: req)
        } catch {
            throw VersoError("No local model server at \(address). Install Ollama and pull a model first.")
        }
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let e = obj?["error"] as? String { throw VersoError("Ollama: \(e)") }
        return obj?["response"] as? String ?? ""
    }
}
