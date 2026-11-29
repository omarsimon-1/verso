import CVersoFFI
import Foundation

public struct VersoError: Error, LocalizedError, Equatable, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

private func takeCString(_ ptr: UnsafeMutablePointer<CChar>?) -> String? {
    guard let ptr else { return nil }
    defer { verso_free_string(ptr) }
    return String(cString: ptr)
}

private func takeError(_ errPtr: UnsafeMutablePointer<CChar>?) -> VersoError {
    VersoError(takeCString(errPtr) ?? "Unknown error")
}

public enum VersoPaths {
    public static func defaultVaultDir() -> URL {
        let path = takeCString(verso_default_dir()) ?? (NSHomeDirectory() + "/.local/share/verso")
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    public static func socketPath() -> URL {
        let path = takeCString(verso_socket_path()) ?? (NSHomeDirectory() + "/Library/Caches/Verso/verso.sock")
        return URL(fileURLWithPath: path)
    }

    public static func configDir() -> URL {
        let path = takeCString(verso_config_dir()) ?? (NSHomeDirectory() + "/.config/verso")
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    public static func mediaTempDir() -> URL {
        socketPath().deletingLastPathComponent().appendingPathComponent("verso-media", isDirectory: true)
    }
}

public enum VersoConfig {
    public static func get(_ name: String) -> String? {
        name.withCString { takeCString(verso_config_get($0)) }
    }

    public static func set(_ name: String, value: String?) {
        name.withCString { cname in
            if let value {
                value.withCString { cval in
                    verso_config_set(cname, cval)
                }
            } else {
                verso_config_set(cname, nil)
            }
        }
    }
}

public enum VersoMediaKind: Equatable, Sendable {
    case image
    case video

    public static func detect(path: String) -> VersoMediaKind? {
        let code = path.withCString { verso_media_kind($0) }
        switch code {
        case 0: return .image
        case 1: return .video
        default: return nil
        }
    }
}

public enum VersoText {
    public static let privateMarkerMD = "<!--private-->"
    public static let privateDisplayText = "private"
    public static let bulletDisplayPrefix = "• "
    public static let hrDisplayText = "────────────"
    public static let promptMarkerMD = "<!--prompt-->"
    /// Shown (never stored) before an agent-written question so it cannot pass for the writer's words.
    public static let promptDisplayLabel = "a question for you · "

    public static func isPromptLine(_ line: Substring) -> Bool {
        line.hasPrefix(promptMarkerMD)
    }

    /// Markdown with every agent-written prompt line removed.
    public static func withoutPrompts(_ md: String) -> String {
        guard md.contains(promptMarkerMD) else { return md }
        return md.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !isPromptLine($0) }
            .joined(separator: "\n")
    }

    /// One readable line for previews and tickers: headings, paragraphs and list items
    /// are separated by " · " so a title never runs into its body; entries by " — ".
    public static func previewLine(_ entries: [VersoEntry], limit: Int = 400) -> String {
        var parts: [String] = []
        for e in entries {
            var lines: [String] = []
            for line in parseMarkdown(e.text) {
                guard case let .text(_, bullet, runs) = line else { continue }
                let t = runs.map(\.text).joined()
                    .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                if !t.isEmpty { lines.append(bullet ? "• " + t : t) }
            }
            if !lines.isEmpty { parts.append(lines.joined(separator: " · ")) }
        }
        let out = parts.joined(separator: "  —  ")
        return out.count > limit ? String(out.prefix(limit)) + "…" : out
    }

    public static func parseMarkdown(_ md: String) -> [VersoMdLine] {
        let json = md.withCString { takeCString(verso_markdown_parse($0)) } ?? "[]"
        guard let data = json.data(using: .utf8),
              let lines = try? JSONDecoder().decode([VersoMdLine].self, from: data)
        else { return [] }
        return lines
    }

    public static func serializeMarkdown(_ lines: [VersoMdLine]) throws -> String {
        let data = try JSONEncoder().encode(lines)
        guard let json = String(data: data, encoding: .utf8) else {
            throw VersoError("Could not encode markdown lines")
        }
        var err: UnsafeMutablePointer<CChar>?
        let out = json.withCString { verso_markdown_serialize($0, &err) }
        if let s = takeCString(out) {
            return s
        }
        throw takeError(err)
    }

    public static func plain(_ md: String) -> String {
        md.withCString { takeCString(verso_plain_text($0)) } ?? ""
    }

    public static func publicText(_ md: String) -> String? {
        md.withCString { takeCString(verso_public_text($0)) }
    }

    public static func dayMarkdown(date: VersoDayKey, entries: [VersoEntry]) throws -> String {
        let data = try JSONEncoder().encode(entries)
        guard let json = String(data: data, encoding: .utf8) else {
            throw VersoError("Could not encode entries")
        }
        var err: UnsafeMutablePointer<CChar>?
        let out = date.isoString.withCString { cdate in
            json.withCString { cjson in
                verso_day_markdown(cdate, cjson, &err)
            }
        }
        if let s = takeCString(out) {
            return s
        }
        throw takeError(err)
    }

    public static func search(entries: [VersoEntry], query: String, limit: Int = 40) throws -> [VersoSearchHit] {
        let data = try JSONEncoder().encode(entries)
        guard let json = String(data: data, encoding: .utf8) else {
            throw VersoError("Could not encode entries")
        }
        var err: UnsafeMutablePointer<CChar>?
        let out = json.withCString { cjson in
            query.withCString { cquery in
                verso_search(cjson, cquery, limit, &err)
            }
        }
        guard let resJson = takeCString(out) else {
            throw takeError(err)
        }
        guard let resData = resJson.data(using: .utf8) else { return [] }
        return try JSONDecoder().decode([VersoSearchHit].self, from: resData)
    }
}

public extension VersoEntry {
    /// True when the writer put something here: words (prompts excluded) or media.
    var hasAuthoredContent: Bool {
        !media.isEmpty || !VersoText.plain(text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public final class VersoVault: @unchecked Sendable {
    private let lock = NSLock()
    fileprivate var handle: OpaquePointer?
    public let directory: URL

    private init(directory: URL, handle: OpaquePointer) {
        self.directory = directory
        self.handle = handle
    }

    deinit {
        close()
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        if let h = handle {
            verso_vault_close(h)
            handle = nil
        }
    }

    public static func exists(at dir: URL) -> Bool {
        dir.path.withCString { verso_vault_exists($0) }
    }

    public static func vaultID(at dir: URL) -> String? {
        dir.path.withCString { takeCString(verso_vault_id($0)) }
    }

    public static func create(at dir: URL, password: String) throws -> VersoVault {
        var err: UnsafeMutablePointer<CChar>?
        let ptr = dir.path.withCString { cdir in
            password.withCString { cpw in
                verso_vault_create(cdir, cpw, &err)
            }
        }
        guard let ptr else { throw takeError(err) }
        return VersoVault(directory: dir, handle: ptr)
    }

    public static func open(at dir: URL, password: String) throws -> VersoVault {
        var err: UnsafeMutablePointer<CChar>?
        let ptr = dir.path.withCString { cdir in
            password.withCString { cpw in
                verso_vault_open(cdir, cpw, &err)
            }
        }
        guard let ptr else { throw takeError(err) }
        return VersoVault(directory: dir, handle: ptr)
    }

    public func changePassword(to newPassword: String) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { throw VersoError("Vault is locked") }
        var err: UnsafeMutablePointer<CChar>?
        let rc = newPassword.withCString { verso_vault_change_password(h, $0, &err) }
        if rc != 0 { throw takeError(err) }
    }

    public func loadEntries() throws -> [VersoEntry] {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { throw VersoError("Vault is locked") }
        var err: UnsafeMutablePointer<CChar>?
        guard let json = takeCString(verso_vault_load_entries(h, &err)) else {
            throw takeError(err)
        }
        guard let data = json.data(using: .utf8) else { return [] }
        return try JSONDecoder().decode([VersoEntry].self, from: data)
    }

    public func saveEntry(_ entry: VersoEntry) throws {
        let data = try JSONEncoder().encode(entry)
        guard let json = String(data: data, encoding: .utf8) else {
            throw VersoError("Could not encode entry")
        }
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { throw VersoError("Vault is locked") }
        var err: UnsafeMutablePointer<CChar>?
        let rc = json.withCString { verso_vault_save_entry(h, $0, &err) }
        if rc != 0 { throw takeError(err) }
    }

    public func deleteEntry(id: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { return }
        id.withCString { verso_vault_delete_entry(h, $0) }
    }

    public func importMedia(from url: URL) throws -> VersoMedia {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { throw VersoError("Vault is locked") }
        var err: UnsafeMutablePointer<CChar>?
        guard let json = url.path.withCString({ takeCString(verso_vault_import_media_path(h, $0, &err)) }) else {
            throw takeError(err)
        }
        guard let data = json.data(using: .utf8) else {
            throw VersoError("Invalid media metadata")
        }
        return try JSONDecoder().decode(VersoMedia.self, from: data)
    }

    public func importMedia(bytes: Data, name: String, ext: String, video: Bool = false) throws -> VersoMedia {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { throw VersoError("Vault is locked") }
        var err: UnsafeMutablePointer<CChar>?
        let json: String? = name.withCString { cname in
            ext.withCString { cext in
                bytes.withUnsafeBytes { raw in
                    let base = raw.bindMemory(to: UInt8.self).baseAddress
                    return takeCString(verso_vault_import_media_bytes(h, cname, cext, video, base, bytes.count, &err))
                }
            }
        }
        guard let json, let data = json.data(using: .utf8) else {
            throw takeError(err)
        }
        return try JSONDecoder().decode(VersoMedia.self, from: data)
    }

    public func readMedia(file: String) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { throw VersoError("Vault is locked") }
        var len: Int = 0
        var err: UnsafeMutablePointer<CChar>?
        let ptr = file.withCString { verso_vault_read_media(h, $0, &len, &err) }
        guard let ptr else { throw takeError(err) }
        defer { verso_free_bytes(ptr, len) }
        return Data(bytes: ptr, count: len)
    }

    public func decryptMedia(file: String, to dest: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { throw VersoError("Vault is locked") }
        var err: UnsafeMutablePointer<CChar>?
        let rc = file.withCString { cf in
            dest.path.withCString { cd in
                verso_vault_decrypt_media_to(h, cf, cd, &err)
            }
        }
        if rc != 0 { throw takeError(err) }
    }

    public func deleteMedia(file: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { return }
        file.withCString { verso_vault_delete_media(h, $0) }
    }

    @discardableResult
    public func export(entries: [VersoEntry], to dest: URL) throws -> Int {
        let data = try JSONEncoder().encode(entries)
        guard let json = String(data: data, encoding: .utf8) else {
            throw VersoError("Could not encode entries")
        }
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { throw VersoError("Vault is locked") }
        var err: UnsafeMutablePointer<CChar>?
        let n = json.withCString { cjson in
            dest.path.withCString { cdest in
                verso_vault_export(h, cjson, cdest, &err)
            }
        }
        if n < 0 { throw takeError(err) }
        return Int(n)
    }

    @discardableResult
    public static func backup(from dir: URL, to dest: URL) throws -> Int {
        var err: UnsafeMutablePointer<CChar>?
        let n = dir.path.withCString { cdir in
            dest.path.withCString { cdest in
                verso_backup(cdir, cdest, &err)
            }
        }
        if n < 0 { throw takeError(err) }
        return Int(n)
    }

    @discardableResult
    public static func sync(dir: URL, host: String) throws -> String {
        var err: UnsafeMutablePointer<CChar>?
        let ptr = dir.path.withCString { cdir in
            host.withCString { chost in
                verso_sync_with(cdir, chost, &err)
            }
        }
        if let s = takeCString(ptr) {
            return s
        }
        throw takeError(err)
    }

    fileprivate func withHandle<T>(_ body: (OpaquePointer?) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(handle)
    }
}

private final class NoteCallbackBox: @unchecked Sendable {
    let handler: @Sendable (String) -> Void
    init(_ handler: @escaping @Sendable (String) -> Void) {
        self.handler = handler
    }
}

private func versoNoteTrampoline(_ msg: UnsafePointer<CChar>?, _ userdata: UnsafeMutableRawPointer?) {
    guard let msg, let userdata else { return }
    let box = Unmanaged<NoteCallbackBox>.fromOpaque(userdata).takeUnretainedValue()
    box.handler(String(cString: msg))
}

public final class VersoIpcServer: @unchecked Sendable {
    private let lock = NSLock()
    private var handle: OpaquePointer?
    private var callbackRef: Unmanaged<NoteCallbackBox>?

    public init(onNote: @escaping @Sendable (String) -> Void) throws {
        let box = NoteCallbackBox(onNote)
        let ref = Unmanaged.passRetained(box)
        var err: UnsafeMutablePointer<CChar>?
        let ptr = verso_ipc_start(versoNoteTrampoline, ref.toOpaque(), &err)
        guard let ptr else {
            ref.release()
            throw takeError(err)
        }
        self.handle = ptr
        self.callbackRef = ref
    }

    deinit {
        stop()
    }

    public func updateState(vault: VersoVault?, entries: [VersoEntry]) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { return }
        guard let vault else {
            var err: UnsafeMutablePointer<CChar>?
            let rc = verso_ipc_set_state(h, nil, nil, &err)
            if rc != 0 { throw takeError(err) }
            return
        }
        let data = try JSONEncoder().encode(entries)
        guard let json = String(data: data, encoding: .utf8) else {
            throw VersoError("Could not encode entries")
        }
        try vault.withHandle { vh in
            var err: UnsafeMutablePointer<CChar>?
            let rc = json.withCString { cjson in
                verso_ipc_set_state(h, vh, cjson, &err)
            }
            if rc != 0 { throw takeError(err) }
        }
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        if let h = handle {
            verso_ipc_stop(h)
            handle = nil
        }
        if let ref = callbackRef {
            ref.release()
            callbackRef = nil
        }
    }
}
