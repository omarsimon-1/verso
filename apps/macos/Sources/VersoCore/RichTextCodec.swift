import AppKit
import Foundation

public extension NSAttributedString.Key {
    static let versoInline = NSAttributedString.Key("app.verso.inline")
    static let versoBlock = NSAttributedString.Key("app.verso.block")
    static let versoHR = NSAttributedString.Key("app.verso.hr")
    static let versoPrivateMark = NSAttributedString.Key("app.verso.privmark")
    /// "label" or "text": an agent-written question line, styled apart from the writer's words.
    static let versoPrompt = NSAttributedString.Key("app.verso.prompt")
}

public struct VersoStyleConfig: Sendable {
    public let fontSize: CGFloat
    public let fgColor: NSColor
    public let mutedColor: NSColor
    public let ruleColor: NSColor

    public init(fontSize: CGFloat, fgColor: NSColor, mutedColor: NSColor, ruleColor: NSColor) {
        self.fontSize = fontSize
        self.fgColor = fgColor
        self.mutedColor = mutedColor
        self.ruleColor = ruleColor
    }

    public static func defaultConfig(fontSize: CGFloat = 14, isDark: Bool = false) -> VersoStyleConfig {
        let fg = isDark
            ? NSColor(srgbRed: 0xCF / 255.0, green: 0xCF / 255.0, blue: 0xCF / 255.0, alpha: 1)
            : NSColor(srgbRed: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1C / 255.0, alpha: 1)
        let muted = isDark
            ? NSColor(srgbRed: 0x6E / 255.0, green: 0x6E / 255.0, blue: 0x6E / 255.0, alpha: 1)
            : NSColor(srgbRed: 0x8C / 255.0, green: 0x8C / 255.0, blue: 0x8C / 255.0, alpha: 1)
        let rule = isDark
            ? NSColor(srgbRed: 0x2A / 255.0, green: 0x2A / 255.0, blue: 0x2A / 255.0, alpha: 1)
            : NSColor(srgbRed: 0xE2 / 255.0, green: 0xE2 / 255.0, blue: 0xE2 / 255.0, alpha: 1)
        return VersoStyleConfig(fontSize: fontSize, fgColor: fg, mutedColor: muted, ruleColor: rule)
    }

    public func proseFont(size: CGFloat, bold: Bool = false, italic: Bool = false) -> NSFont {
        let families = ["Georgia", "Gelasio", "Times New Roman"]
        for family in families {
            var traits: NSFontTraitMask = []
            if bold { traits.insert(.boldFontMask) }
            if italic { traits.insert(.italicFontMask) }
            if let f = NSFontManager.shared.font(
                withFamily: family,
                traits: traits,
                weight: bold ? 9 : 5,
                size: size
            ) {
                return f
            }
            if let base = NSFont(name: family, size: size) {
                var result = base
                if bold { result = NSFontManager.shared.convert(result, toHaveTrait: .boldFontMask) }
                if italic { result = NSFontManager.shared.convert(result, toHaveTrait: .italicFontMask) }
                return result
            }
        }
        return NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
    }

    public func monoFont(size: CGFloat) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    public func attributes(
        inline: Set<String> = [],
        block: String? = nil,
        isHR: Bool = false,
        isPrivateMark: Bool = false,
        prompt: String? = nil
    ) -> [NSAttributedString.Key: Any] {
        let para = NSMutableParagraphStyle()
        para.lineHeightMultiple = 1.55
        para.lineBreakMode = .byWordWrapping

        if let prompt {
            para.lineHeightMultiple = 1.4
            para.paragraphSpacing = fontSize * 0.5
            let isLabel = prompt == "label"
            return [
                .font: monoFont(size: fontSize * (isLabel ? 0.74 : 0.86)),
                .foregroundColor: isLabel ? mutedColor.withAlphaComponent(0.75) : mutedColor,
                .paragraphStyle: para,
                .versoPrompt: prompt,
            ]
        }

        if isPrivateMark {
            return [
                .font: monoFont(size: fontSize * 0.8),
                .foregroundColor: fgColor,
                .paragraphStyle: para,
                .versoPrivateMark: true,
            ]
        }

        if isHR {
            para.alignment = .center
            return [
                .font: proseFont(size: fontSize),
                .foregroundColor: mutedColor,
                .paragraphStyle: para,
                .versoHR: true,
            ]
        }

        var bold = inline.contains("bold")
        var italic = inline.contains("italic")
        var size = fontSize
        switch block {
        case "h1":
            size = fontSize * 1.3
            bold = true
        case "h2":
            size = fontSize * 1.12
            bold = true
        case "quote":
            italic = true
            para.headIndent = 18
            para.firstLineHeadIndent = 18
        default:
            break
        }

        let font: NSFont = inline.contains("code")
            ? monoFont(size: size * 0.88)
            : proseFont(size: size, bold: bold, italic: italic)

        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: fgColor,
            .paragraphStyle: para,
        ]
        if inline.contains("strike") {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            attrs[.strikethroughColor] = fgColor
        }
        if !inline.isEmpty {
            attrs[.versoInline] = inline
        }
        if let block {
            attrs[.versoBlock] = block
        }
        return attrs
    }
}

public enum VersoRichText {
    public static let inlineTagNames: Set<String> = ["bold", "italic", "strike", "code"]
    public static let blockTagNames: Set<String> = ["h1", "h2", "quote"]

    public static func attributedString(fromMarkdown md: String, style: VersoStyleConfig) -> NSAttributedString {
        let lines = VersoText.parseMarkdown(md)
        let out = NSMutableAttributedString()
        let newlineAttrs = style.attributes()

        for (idx, line) in lines.enumerated() {
            if idx > 0 {
                out.append(NSAttributedString(string: "\n", attributes: newlineAttrs))
            }
            switch line {
            case .privateMark:
                out.append(NSAttributedString(
                    string: VersoText.privateDisplayText,
                    attributes: style.attributes(isPrivateMark: true)
                ))
            case .hr:
                out.append(NSAttributedString(
                    string: VersoText.hrDisplayText,
                    attributes: style.attributes(isHR: true)
                ))
            case let .prompt(text):
                out.append(promptLine(text, style: style))
            case let .text(block, bullet, runs):
                if bullet {
                    out.append(NSAttributedString(
                        string: VersoText.bulletDisplayPrefix,
                        attributes: style.attributes(block: block)
                    ))
                }
                for run in runs {
                    let inlineSet = Set(run.tags.filter { inlineTagNames.contains($0) })
                    out.append(NSAttributedString(
                        string: run.text,
                        attributes: style.attributes(inline: inlineSet, block: block)
                    ))
                }
            }
        }
        return out
    }

    /// The display form of an agent-written question: a quiet label, then the question.
    public static func promptLine(_ text: String, style: VersoStyleConfig) -> NSAttributedString {
        let out = NSMutableAttributedString(
            string: VersoText.promptDisplayLabel,
            attributes: style.attributes(prompt: "label")
        )
        out.append(NSAttributedString(string: text, attributes: style.attributes(prompt: "text")))
        return out
    }

    public static func markdown(from attributed: NSAttributedString) -> String {
        let ns = attributed.string as NSString
        let totalLen = ns.length
        if totalLen == 0 {
            return ""
        }

        // Split into exact line ranges separated by '\n' (matching Rust split('\n')).
        var lineRanges: [NSRange] = []
        var pos = 0
        while pos <= totalLen {
            let searchRange = NSRange(location: pos, length: totalLen - pos)
            let nl = ns.range(of: "\n", options: [], range: searchRange)
            if nl.location == NSNotFound {
                lineRanges.append(NSRange(location: pos, length: totalLen - pos))
                break
            } else {
                lineRanges.append(NSRange(location: pos, length: nl.location - pos))
                pos = nl.location + 1
                if pos == totalLen {
                    lineRanges.append(NSRange(location: totalLen, length: 0))
                    break
                }
            }
        }

        var mdLines: [VersoMdLine] = []
        mdLines.reserveCapacity(lineRanges.count)

        for range in lineRanges {
            if range.length == 0 {
                mdLines.append(.text(block: nil, bullet: false, runs: []))
                continue
            }

            if lineHasFlag(attributed, in: range, key: .versoPrivateMark) {
                mdLines.append(.privateMark)
                continue
            }
            if attributed.attribute(.versoPrompt, at: range.location, effectiveRange: nil) != nil {
                var text = ""
                attributed.enumerateAttribute(.versoPrompt, in: range, options: []) { val, r, _ in
                    if (val as? String) == "text" { text += ns.substring(with: r) }
                }
                mdLines.append(.prompt(text))
                continue
            }
            if (attributed.attribute(.versoHR, at: range.location, effectiveRange: nil) as? Bool) == true {
                mdLines.append(.hr)
                continue
            }

            let block = attributed.attribute(.versoBlock, at: range.location, effectiveRange: nil) as? String
            let lineStr = ns.substring(with: range)
            var scanRange = range
            var bullet = false
            if lineStr.hasPrefix(VersoText.bulletDisplayPrefix) {
                let prefixLen = (VersoText.bulletDisplayPrefix as NSString).length
                bullet = true
                scanRange = NSRange(location: range.location + prefixLen, length: range.length - prefixLen)
            }

            var runs: [VersoMdRun] = []
            if scanRange.length > 0 {
                var loc = scanRange.location
                let end = NSMaxRange(scanRange)
                while loc < end {
                    var eff = NSRange(location: 0, length: 0)
                    let inlineSet = attributed.attribute(.versoInline, at: loc, longestEffectiveRange: &eff, in: NSRange(location: loc, length: end - loc)) as? Set<String> ?? []
                    let segLen = min(NSMaxRange(eff), end) - loc
                    let segRange = NSRange(location: loc, length: max(1, segLen))
                    let segText = ns.substring(with: segRange)
                    runs.append(VersoMdRun(text: segText, tags: Array(inlineSet).sorted()))
                    loc = NSMaxRange(segRange)
                }
            }
            mdLines.append(.text(block: block, bullet: bullet, runs: runs))
        }

        return (try? VersoText.serializeMarkdown(mdLines)) ?? attributed.string
    }

    /// Re-applies visual fonts/colors/paragraph styles to the entire storage after theme/size change.
    public static func restyle(storage: NSTextStorage, style: VersoStyleConfig) {
        let full = NSRange(location: 0, length: storage.length)
        guard full.length > 0 else { return }
        storage.beginEditing()
        defer { storage.endEditing() }
        var loc = 0
        while loc < full.length {
            var eff = NSRange(location: 0, length: 0)
            let attrs = storage.attributes(at: loc, longestEffectiveRange: &eff, in: NSRange(location: loc, length: full.length - loc))
            let isPriv = (attrs[.versoPrivateMark] as? Bool) == true
            let isHR = (attrs[.versoHR] as? Bool) == true
            let inline = attrs[.versoInline] as? Set<String> ?? []
            let block = attrs[.versoBlock] as? String
            let prompt = attrs[.versoPrompt] as? String
            let fresh = style.attributes(inline: inline, block: block, isHR: isHR, isPrivateMark: isPriv, prompt: prompt)
            storage.setAttributes(fresh, range: eff)
            loc = NSMaxRange(eff)
        }
    }

    // MARK: - Formatting Operations (port of src/markdown.rs Fmt)

    public static func inheritedFormat(in storage: NSAttributedString, at location: Int) -> (inline: Set<String>, block: String?) {
        let ns = storage.string as NSString
        let len = ns.length
        let clamped = min(max(0, location), len)
        let lineRange = ns.lineRange(for: NSRange(location: clamped, length: 0))
        if clamped == lineRange.location {
            // Start of line: only inherit block if there is existing content on this line
            let contentEnd = lineContentEnd(ns: ns, lineRange: lineRange)
            if clamped >= contentEnd {
                return ([], nil)
            }
            let block = storage.attribute(.versoBlock, at: clamped, effectiveRange: nil) as? String
            return ([], block)
        }
        let prev = clamped - 1
        let isPriv = (storage.attribute(.versoPrivateMark, at: prev, effectiveRange: nil) as? Bool) == true
        let isHR = (storage.attribute(.versoHR, at: prev, effectiveRange: nil) as? Bool) == true
        let isPrompt = storage.attribute(.versoPrompt, at: prev, effectiveRange: nil) != nil
        if isPriv || isHR || isPrompt {
            return ([], nil)
        }
        let inline = storage.attribute(.versoInline, at: prev, effectiveRange: nil) as? Set<String> ?? []
        let block = storage.attribute(.versoBlock, at: prev, effectiveRange: nil) as? String
        return (inline, block)
    }

    public static func toggleInline(
        _ tag: String,
        in storage: NSTextStorage,
        selection: NSRange,
        style: VersoStyleConfig,
        pending: inout (location: Int, inline: Set<String>, block: String?)?
    ) -> [NSAttributedString.Key: Any] {
        if selection.length > 0 {
            let startInline = storage.attribute(.versoInline, at: selection.location, effectiveRange: nil) as? Set<String> ?? []
            let remove = startInline.contains(tag)
            storage.beginEditing()
            var loc = selection.location
            let end = NSMaxRange(selection)
            while loc < end {
                var eff = NSRange(location: 0, length: 0)
                let attrs = storage.attributes(at: loc, longestEffectiveRange: &eff, in: NSRange(location: loc, length: end - loc))
                let isPriv = (attrs[.versoPrivateMark] as? Bool) == true
                let isHR = (attrs[.versoHR] as? Bool) == true
                if !isPriv && !isHR && attrs[.versoPrompt] == nil {
                    var inline = attrs[.versoInline] as? Set<String> ?? []
                    if remove { inline.remove(tag) } else { inline.insert(tag) }
                    let block = attrs[.versoBlock] as? String
                    storage.setAttributes(style.attributes(inline: inline, block: block), range: eff)
                }
                loc = NSMaxRange(eff)
            }
            storage.endEditing()
            pending = nil
            let after = inheritedFormat(in: storage, at: NSMaxRange(selection))
            return style.attributes(inline: after.inline, block: after.block)
        }

        var (inline, block) = activeFormat(in: storage, at: selection.location, pending: pending)
        if inline.contains(tag) {
            inline.remove(tag)
        } else {
            inline.insert(tag)
        }
        pending = (selection.location, inline, block)
        return style.attributes(inline: inline, block: block)
    }

    public static func setBlock(
        _ blockName: String?,
        in storage: NSTextStorage,
        selection: NSRange,
        style: VersoStyleConfig,
        pending: inout (location: Int, inline: Set<String>, block: String?)?
    ) -> [NSAttributedString.Key: Any] {
        let ns = storage.string as NSString
        let lines = selectedLineContentRanges(ns: ns, selection: selection)

        storage.beginEditing()
        for lineRange in lines {
            if lineRange.length == 0 {
                if lines.count == 1 {
                    let (inline, currentBlock) = activeFormat(in: storage, at: selection.location, pending: pending)
                    let nextBlock: String? = (blockName != nil && currentBlock == blockName) ? nil : blockName
                    pending = (selection.location, inline, nextBlock)
                }
                continue
            }
            let isPriv = lineHasFlag(storage, in: lineRange, key: .versoPrivateMark)
            let isHR = (storage.attribute(.versoHR, at: lineRange.location, effectiveRange: nil) as? Bool) == true
            let isPrompt = storage.attribute(.versoPrompt, at: lineRange.location, effectiveRange: nil) != nil
            if isPriv || isHR || isPrompt { continue }

            let had = blockName != nil && (storage.attribute(.versoBlock, at: lineRange.location, effectiveRange: nil) as? String) == blockName
            let targetBlock = had ? nil : blockName

            var loc = lineRange.location
            let end = NSMaxRange(lineRange)
            while loc < end {
                var eff = NSRange(location: 0, length: 0)
                let attrs = storage.attributes(at: loc, longestEffectiveRange: &eff, in: NSRange(location: loc, length: end - loc))
                let inline = attrs[.versoInline] as? Set<String> ?? []
                storage.setAttributes(style.attributes(inline: inline, block: targetBlock), range: eff)
                loc = NSMaxRange(eff)
            }
        }
        storage.endEditing()

        let (inline, block) = activeFormat(in: storage, at: selection.location, pending: pending)
        return style.attributes(inline: inline, block: block)
    }

    public static func toggleBullet(
        in storage: NSTextStorage,
        selection: NSRange,
        style: VersoStyleConfig
    ) -> NSRange {
        let ns = storage.string as NSString
        let lines = selectedLineContentRanges(ns: ns, selection: selection)
        let prefixLen = (VersoText.bulletDisplayPrefix as NSString).length
        var newSel = selection

        storage.beginEditing()
        // Iterate in reverse so earlier offsets stay valid
        for lineRange in lines.reversed() {
            let currentNS = storage.string as NSString
            let text = currentNS.substring(with: lineRange)
            if text.hasPrefix(VersoText.bulletDisplayPrefix) {
                storage.deleteCharacters(in: NSRange(location: lineRange.location, length: prefixLen))
                if newSel.location > lineRange.location {
                    newSel.location = max(lineRange.location, newSel.location - prefixLen)
                } else if NSMaxRange(newSel) > lineRange.location {
                    newSel.length = max(0, newSel.length - prefixLen)
                }
            } else {
                let block = lineRange.length > 0
                    ? (storage.attribute(.versoBlock, at: lineRange.location, effectiveRange: nil) as? String)
                    : nil
                let attrStr = NSAttributedString(
                    string: VersoText.bulletDisplayPrefix,
                    attributes: style.attributes(block: block)
                )
                storage.insert(attrStr, at: lineRange.location)
                if newSel.location >= lineRange.location {
                    newSel.location += prefixLen
                } else if NSMaxRange(newSel) > lineRange.location {
                    newSel.length += prefixLen
                }
            }
        }
        storage.endEditing()
        return newSel
    }

    /// Continues or ends a bullet list on Return. Returns new selection if handled, nil otherwise.
    public static func handleReturn(
        in storage: NSTextStorage,
        selection: NSRange,
        style: VersoStyleConfig
    ) -> NSRange? {
        guard selection.length == 0 else { return nil }
        let ns = storage.string as NSString
        let lineRange = lineContentRange(ns: ns, at: selection.location)
        let lineText = ns.substring(with: lineRange)
        guard lineText.hasPrefix(VersoText.bulletDisplayPrefix) else { return nil }

        storage.beginEditing()
        defer { storage.endEditing() }
        if lineText == VersoText.bulletDisplayPrefix {
            storage.deleteCharacters(in: lineRange)
            return NSRange(location: lineRange.location, length: 0)
        } else {
            let insertStr = "\n" + VersoText.bulletDisplayPrefix
            storage.insert(NSAttributedString(string: insertStr, attributes: style.attributes()), at: selection.location)
            return NSRange(location: selection.location + (insertStr as NSString).length, length: 0)
        }
    }

    public static func insertDivider(
        in storage: NSTextStorage,
        selection: NSRange,
        style: VersoStyleConfig
    ) -> NSRange {
        let ns = storage.string as NSString
        let lineRange = ns.lineRange(for: NSRange(location: selection.location, length: 0))
        let atStartOfLine = selection.location == lineRange.location

        let piece = NSMutableAttributedString()
        if !atStartOfLine {
            piece.append(NSAttributedString(string: "\n", attributes: style.attributes()))
        }
        piece.append(NSAttributedString(string: VersoText.hrDisplayText, attributes: style.attributes(isHR: true)))
        piece.append(NSAttributedString(string: "\n", attributes: style.attributes()))

        storage.beginEditing()
        storage.replaceCharacters(in: selection, with: piece)
        storage.endEditing()
        return NSRange(location: selection.location + piece.length, length: 0)
    }

    public static func togglePrivateSection(
        in storage: NSTextStorage,
        selection: NSRange,
        style: VersoStyleConfig
    ) -> NSRange {
        let ns = storage.string as NSString
        let lines = allLineContentRanges(ns: ns)
        guard !lines.isEmpty else { return selection }

        let curLineIdx = lineIndex(for: selection.location, in: lines)
        let isRule: (Int) -> Bool = { idx in
            let r = lines[idx]
            return r.length > 0 && (storage.attribute(.versoHR, at: r.location, effectiveRange: nil) as? Bool) == true
        }

        var first = curLineIdx
        if isRule(first) && first + 1 < lines.count {
            first += 1
        } else {
            while first > 0 && !isRule(first - 1) {
                first -= 1
            }
        }
        var last = first
        while last + 1 < lines.count && !isRule(last + 1) {
            last += 1
        }

        let markedIdx = (first...last).first { idx in
            lineHasFlag(storage, in: lines[idx], key: .versoPrivateMark)
        }

        storage.beginEditing()
        defer { storage.endEditing() }
        if let mIdx = markedIdx {
            var delRange = lines[mIdx]
            if NSMaxRange(delRange) < ns.length && ns.character(at: NSMaxRange(delRange)) == 10 {
                delRange.length += 1
            } else if delRange.location > 0 && ns.character(at: delRange.location - 1) == 10 {
                delRange.location -= 1
                delRange.length += 1
            }
            storage.deleteCharacters(in: delRange)
            let newLoc = selection.location >= NSMaxRange(delRange)
                ? selection.location - delRange.length
                : min(selection.location, delRange.location)
            return NSRange(location: max(0, min(newLoc, storage.length)), length: 0)
        } else {
            let insertLoc = lines[first].location
            let piece = NSMutableAttributedString()
            piece.append(NSAttributedString(string: VersoText.privateDisplayText, attributes: style.attributes(isPrivateMark: true)))
            piece.append(NSAttributedString(string: "\n", attributes: style.attributes()))
            storage.insert(piece, at: insertLoc)
            let newLoc = selection.location >= insertLoc ? selection.location + piece.length : selection.location
            return NSRange(location: min(newLoc, storage.length), length: 0)
        }
    }

    // MARK: - Atomic lines (divider, private mark, agent prompt)

    /// Content ranges (without newline) of lines that behave as one unit: a divider,
    /// a private-section mark, or an agent-written prompt.
    public static func atomicLineRanges(in storage: NSAttributedString) -> [NSRange] {
        let ns = storage.string as NSString
        return allLineContentRanges(ns: ns).filter { r in
            guard r.length > 0 else { return false }
            return isAtomic(storage, at: r.location)
        }
    }

    private static func isAtomic(_ storage: NSAttributedString, at loc: Int) -> Bool {
        let a = storage.attributes(at: loc, effectiveRange: nil)
        return (a[.versoHR] as? Bool) == true
            || (a[.versoPrivateMark] as? Bool) == true
            || a[.versoPrompt] != nil
    }

    /// Widens (or trims) a deletion so dividers, private marks and prompts are removed
    /// whole, never leaving broken dashes or merging a rule into a line of text.
    /// Backspace at the start of the line after a unit, Backspace or Forward Delete on
    /// the unit itself, and any selection touching it all remove the unit with one newline.
    public static func normalizedDeletion(in storage: NSAttributedString, range: NSRange) -> NSRange {
        guard range.length > 0 else { return range }
        let ns = storage.string as NSString
        let len = ns.length
        var d = range
        for u in atomicLineRanges(in: storage) {
            let a = u.location
            let b = NSMaxRange(u)
            let hasTrailingNL = b < len && ns.character(at: b) == 10
            let unitWithNL: NSRange = hasTrailingNL
                ? NSRange(location: a, length: b - a + 1)
                : (a > 0 ? NSRange(location: a - 1, length: b - a + 1) : u)
            if d.location < b && NSMaxRange(d) > a {
                // Touches the unit itself.
                d = NSUnionRange(d, unitWithNL)
            } else if d.location == b && hasTrailingNL {
                // Deletes the newline after the unit: Backspace from the next line's start.
                d = NSUnionRange(d, u)
            } else if NSMaxRange(d) == a && a > 0 {
                // Deletes the newline before the unit.
                if d.length == 1 {
                    d = unitWithNL
                } else {
                    let lineStart = ns.lineRange(for: NSRange(location: d.location, length: 0)).location
                    if d.location != lineStart { d.length -= 1 }
                }
            }
        }
        return d
    }

    /// Text typed directly after (or before) a unit on its own line moves to a line of its
    /// own, so it is never swallowed into a divider when stored.
    public static func adjustedInsertion(_ text: String, in storage: NSAttributedString, at loc: Int) -> String {
        guard !text.isEmpty else { return text }
        for u in atomicLineRanges(in: storage) {
            if loc == NSMaxRange(u) && !text.hasPrefix("\n") { return "\n" + text }
            if loc == u.location && !text.hasSuffix("\n") { return text + "\n" }
        }
        return text
    }

    /// True when `loc` falls strictly inside a unit, where typing is not allowed.
    public static func isInsideAtomicLine(_ storage: NSAttributedString, at loc: Int) -> Bool {
        atomicLineRanges(in: storage).contains { loc > $0.location && loc < NSMaxRange($0) }
    }

    /// Inserts an agent-written question on a line of its own at the cursor's line and
    /// returns the cursor on an empty line just below it, ready for the writer's answer.
    public static func insertPrompt(
        _ question: String,
        in storage: NSTextStorage,
        selection: NSRange,
        style: VersoStyleConfig
    ) -> NSRange {
        let ns = storage.string as NSString
        let clean = question.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let lineRange = lineContentRange(ns: ns, at: selection.location)
        let lineEmpty = lineRange.length == 0
        let insertAt = lineEmpty ? lineRange.location : NSMaxRange(lineRange)
        let piece = NSMutableAttributedString()
        if !lineEmpty {
            piece.append(NSAttributedString(string: "\n", attributes: style.attributes()))
        }
        piece.append(promptLine(clean, style: style))
        piece.append(NSAttributedString(string: "\n", attributes: style.attributes()))
        storage.beginEditing()
        storage.insert(piece, at: insertAt)
        storage.endEditing()
        let cursor = insertAt + piece.length
        return NSRange(location: min(cursor, storage.length), length: 0)
    }

    public static func activeFormat(
        in storage: NSAttributedString,
        at location: Int,
        pending: (location: Int, inline: Set<String>, block: String?)?
    ) -> (inline: Set<String>, block: String?) {
        if let pending, pending.location == location {
            return (pending.inline, pending.block)
        }
        return inheritedFormat(in: storage, at: location)
    }

    // MARK: - Private helpers

    private static func lineHasFlag(_ attributed: NSAttributedString, in range: NSRange, key: NSAttributedString.Key) -> Bool {
        guard range.length > 0 else { return false }
        var found = false
        attributed.enumerateAttribute(key, in: range, options: []) { val, _, stop in
            if (val as? Bool) == true {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    private static func lineContentEnd(ns: NSString, lineRange: NSRange) -> Int {
        var end = NSMaxRange(lineRange)
        while end > lineRange.location {
            let ch = ns.character(at: end - 1)
            if ch == 10 || ch == 13 { end -= 1 } else { break }
        }
        return end
    }

    private static func lineContentRange(ns: NSString, at location: Int) -> NSRange {
        let clamped = min(max(0, location), ns.length)
        let full = ns.lineRange(for: NSRange(location: clamped, length: 0))
        let end = lineContentEnd(ns: ns, lineRange: full)
        return NSRange(location: full.location, length: end - full.location)
    }

    private static func allLineContentRanges(ns: NSString) -> [NSRange] {
        let totalLen = ns.length
        if totalLen == 0 {
            return [NSRange(location: 0, length: 0)]
        }
        var out: [NSRange] = []
        var pos = 0
        while pos <= totalLen {
            let nl = ns.range(of: "\n", options: [], range: NSRange(location: pos, length: totalLen - pos))
            if nl.location == NSNotFound {
                out.append(NSRange(location: pos, length: totalLen - pos))
                break
            } else {
                out.append(NSRange(location: pos, length: nl.location - pos))
                pos = nl.location + 1
                if pos == totalLen {
                    out.append(NSRange(location: totalLen, length: 0))
                    break
                }
            }
        }
        return out
    }

    private static func lineIndex(for location: Int, in lines: [NSRange]) -> Int {
        for (i, r) in lines.enumerated() {
            if location >= r.location && location <= NSMaxRange(r) {
                return i
            }
        }
        return max(0, lines.count - 1)
    }

    private static func selectedLineContentRanges(ns: NSString, selection: NSRange) -> [NSRange] {
        let lines = allLineContentRanges(ns: ns)
        let startIdx = lineIndex(for: selection.location, in: lines)
        let endPos = selection.length > 0 ? max(selection.location, NSMaxRange(selection) - 1) : selection.location
        let endIdx = lineIndex(for: endPos, in: lines)
        return Array(lines[min(startIdx, endIdx)...max(startIdx, endIdx)])
    }
}
