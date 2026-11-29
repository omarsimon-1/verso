import AppKit
import CryptoKit
import Foundation
import UniformTypeIdentifiers

// MARK: - Human-only text: every word in Verso was typed by you

/// A private pasteboard type Verso adds whenever it copies, cuts or drags text out of one of
/// its own text views. Its value is an HMAC of the copied string under a key that exists only
/// in this process, so another app cannot forge it and a stale mark never matches new text.
public enum VersoTypedTextMarker {
    public static let pasteboardType = NSPasteboard.PasteboardType("app.verso.typed-text")
    private static let key = SymmetricKey(size: .bits256)

    public static func seal(_ text: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: key))
    }

    public static func isGenuine(_ text: String, mark: Data?) -> Bool {
        guard let mark else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(mark, authenticating: Data(text.utf8), using: key)
    }

    /// Adds the mark for whatever plain string is already on `pb`.
    public static func mark(_ pb: NSPasteboard) {
        guard let str = pb.string(forType: .string) else { return }
        pb.addTypes([pasteboardType], owner: nil)
        pb.setData(seal(str), forType: pasteboardType)
    }

    public static func isGenuine(_ pb: NSPasteboard) -> Bool {
        guard let str = pb.string(forType: .string) else { return false }
        return isGenuine(str, mark: pb.data(forType: pasteboardType))
    }
}

public enum VersoPasteDecision: Equatable, Sendable {
    /// Photos or videos (files or image data): attach them as today.
    case media
    /// Text Verso itself copied: insert it as plain text.
    case versoText(String)
    /// Text from somewhere else: refused, because every word here is typed by the writer.
    case refusedText
    case nothing
}

public enum VersoPastePolicy {
    public static let imageTypes: [NSPasteboard.PasteboardType] = [
        .png, .tiff,
        NSPasteboard.PasteboardType(UTType.jpeg.identifier),
        NSPasteboard.PasteboardType(UTType.heic.identifier),
        NSPasteboard.PasteboardType(UTType.image.identifier),
    ]

    /// Every pasteboard flavour that carries words rather than pictures.
    public static let textTypes: [NSPasteboard.PasteboardType] = [
        .string, .rtf, .rtfd, .html, .tabularText, .URL,
        NSPasteboard.PasteboardType(UTType.utf8PlainText.identifier),
        NSPasteboard.PasteboardType(UTType.plainText.identifier),
        NSPasteboard.PasteboardType(UTType.text.identifier),
        NSPasteboard.PasteboardType("NSStringPboardType"),
    ]

    public static func isTextType(_ type: NSPasteboard.PasteboardType) -> Bool {
        textTypes.contains(type) || (UTType(type.rawValue)?.conforms(to: .text) ?? false)
    }

    public static func mediaFileURLs(_ pb: NSPasteboard) -> [URL] {
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { VersoMediaKind.detect(path: $0.path) != nil }
    }

    public static func hasImageData(_ pb: NSPasteboard) -> Bool {
        pb.availableType(from: imageTypes) != nil
    }

    public static func decide(_ pb: NSPasteboard) -> VersoPasteDecision {
        if !mediaFileURLs(pb).isEmpty { return .media }
        if let str = pb.string(forType: .string), VersoTypedTextMarker.isGenuine(str, mark: pb.data(forType: VersoTypedTextMarker.pasteboardType)) {
            return .versoText(str)
        }
        if hasImageData(pb) { return .media }
        if pb.availableType(from: textTypes) != nil { return .refusedText }
        return .nothing
    }
}

// MARK: - Writing assistance (all off by default)

/// Spell check, autocorrect and auto-capitalisation for the live draft. Every switch starts
/// off and is stored as its own plain file in the active config dir ("1" = on).
public struct VersoWritingAssistance: Equatable, Sendable {
    public var spellCheck: Bool = false
    public var autocorrect: Bool = false
    public var capitalizeSentences: Bool = false
    public var capitalizeI: Bool = false

    public static let spellCheckKey = "spell-check"
    public static let autocorrectKey = "autocorrect"
    public static let capitalizeSentencesKey = "auto-capitalize"
    public static let capitalizeIKey = "capitalize-i"

    public init(spellCheck: Bool = false, autocorrect: Bool = false, capitalizeSentences: Bool = false, capitalizeI: Bool = false) {
        self.spellCheck = spellCheck
        self.autocorrect = autocorrect
        self.capitalizeSentences = capitalizeSentences
        self.capitalizeI = capitalizeI
    }

    public static func load(get: (String) -> String? = VersoConfig.get) -> VersoWritingAssistance {
        VersoWritingAssistance(
            spellCheck: get(spellCheckKey) == "1",
            autocorrect: get(autocorrectKey) == "1",
            capitalizeSentences: get(capitalizeSentencesKey) == "1",
            capitalizeI: get(capitalizeIKey) == "1"
        )
    }

    public func save(set: (String, String?) -> Void = { VersoConfig.set($0, value: $1) }) {
        set(Self.spellCheckKey, spellCheck ? "1" : nil)
        set(Self.autocorrectKey, autocorrect ? "1" : nil)
        set(Self.capitalizeSentencesKey, capitalizeSentences ? "1" : nil)
        set(Self.capitalizeIKey, capitalizeI ? "1" : nil)
    }

    /// Applies the switches to a text view. Capitalisation is done by Verso itself (see
    /// `VersoAutoCapitalize`); AppKit's own correction is only active when autocorrect is on.
    @MainActor
    public func apply(to tv: NSTextView) {
        tv.isContinuousSpellCheckingEnabled = spellCheck
        tv.isGrammarCheckingEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = autocorrect
        // Never on: these insert text the writer did not type.
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticTextCompletionEnabled = false
        tv.inlinePredictionType = .no
        tv.writingToolsBehavior = .none
    }
}

public enum VersoAutoCapitalize {
    private static let pronounBoundaries: Set<Character> = [" ", "\n", "\t", ",", ".", ";", ":", "!", "?", "'", "’", ")"]
    private static let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]"]

    /// What to insert when `typed` is typed after `before`. `replaceBack` characters before
    /// the cursor are replaced too (the lone "i" that becomes "I"). Nil leaves typing alone.
    public static func adjust(
        typed: String,
        before: String,
        sentences: Bool,
        pronounI: Bool
    ) -> (replaceBack: Int, text: String)? {
        guard typed.count == 1, let ch = typed.first else { return nil }
        if pronounI, pronounBoundaries.contains(ch), before.hasSuffix("i") {
            let rest = before.dropLast()
            if let prev = rest.last {
                if prev.isWhitespace || prev == "(" || prev == "\"" || prev == "“" || prev == "—" {
                    return (1, "I" + typed)
                }
            } else {
                return (1, "I" + typed)
            }
        }
        if sentences, ch.isLetter, ch.isLowercase, startsSentence(before) {
            return (0, typed.uppercased())
        }
        return nil
    }

    static func startsSentence(_ before: String) -> Bool {
        let line = before.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        if line.isEmpty || line == VersoText.bulletDisplayPrefix { return true }
        guard line.last?.isWhitespace == true else { return false }
        var s = line[...]
        while let l = s.last, l.isWhitespace { s = s.dropLast() }
        while let l = s.last, closers.contains(l) { s = s.dropLast() }
        guard let end = s.last else { return true }
        return end == "." || end == "!" || end == "?"
    }
}
