import AppKit
import Foundation
import Testing
@testable import VersoCore

private func entry(_ id: String, _ day: VersoDayKey, _ text: String, private isPrivate: Bool = false) -> VersoEntry {
    VersoEntry(id: id, created: "\(day.isoString)T09:00:00.000000-08:00", text: text, media: [], private: isPrivate)
}

private func testPasteboard() -> NSPasteboard {
    NSPasteboard(name: NSPasteboard.Name("app.verso.test-\(UUID().uuidString)"))
}

@Suite("Round 2 core: prompts, previews, writing policy")
struct Round2CoreTests {
    let style = VersoStyleConfig.defaultConfig(fontSize: 14, isDark: false)

    @Test("Prompt marker round-trips through Rust markdown and the rich-text codec")
    func promptMarkerRoundTrip() throws {
        let md = "<!--prompt--> A year ago you felt *stuck*; how is it now?\nBetter, **mostly**."
        let lines = VersoText.parseMarkdown(md)
        #expect(lines.first == .prompt("A year ago you felt *stuck*; how is it now?"))
        #expect(try VersoText.serializeMarkdown(lines) == md)

        let attr = VersoRichText.attributedString(fromMarkdown: md, style: style)
        #expect(attr.string.hasPrefix(VersoText.promptDisplayLabel + "A year ago"))
        #expect(attr.attribute(.versoPrompt, at: 0, effectiveRange: nil) as? String == "label")
        #expect(VersoRichText.markdown(from: attr) == md)
        // Displayed in monospace, not the writer's Georgia body text.
        let font = attr.attribute(.font, at: VersoText.promptDisplayLabel.count + 2, effectiveRange: nil) as? NSFont
        #expect(font?.isFixedPitch == true)
    }

    @Test("Prompts are not the writer's words: stats, streaks and authored content exclude them")
    func promptsExcludedFromStats() {
        let today = VersoDayKey(year: 2026, month: 11, day: 28)
        let promptOnly = entry("a", today, "<!--prompt--> How do you feel about the move now?")
        let answered = entry("b", today.adding(days: -1), "<!--prompt--> What changed?\nfour words written here")
        #expect(!promptOnly.hasAuthoredContent)
        #expect(answered.hasAuthoredContent)
        let stats = VersoJournalStats.compute(entries: [promptOnly, answered], month: today.firstOfMonth, today: today)
        #expect(stats.totalWords == 4)
        #expect(stats.totalDays == 1)
        // A prompt-only day does not extend the streak.
        #expect(stats.currentStreak == 1)
        #expect(!VersoText.plain(promptOnly.text).contains("move"))
        #expect((try? VersoText.search(entries: [promptOnly], query: "move"))?.isEmpty == true)
    }

    @Test("Prompt me withholds private entries, private sections and earlier prompts")
    func promptSourceWithholding() {
        let today = VersoDayKey(year: 2026, month: 11, day: 28)
        let all = [
            entry("1", today.adding(days: -9), "harbour walk with Sam"),
            entry("2", today.adding(days: -5), "the secret diagnosis", private: true),
            entry("3", today.adding(days: -3), "work was calm\n***\n<!--private-->\nthe hidden thing\n***\ndinner at Ana's"),
            entry("4", today.adding(days: -1), "<!--prompt--> What did the harbour teach you?\nthe tide is patient"),
            entry("5", today.adding(days: -40), "far too old"),
        ]
        let picked = VersoPromptEngine.entries(for: .lastTwoWeeks, in: all, today: today)
        #expect(picked.map(\.id) == ["1", "2", "3", "4"])
        let m = VersoPromptEngine.material(from: picked)
        #expect(m.entryCount == 3)
        #expect(m.withheldEntries == 1)
        #expect(m.withheldSections == 1)
        let sent = VersoPromptEngine.prompt(source: .lastTwoWeeks, material: m, today: today)
        for secret in ["secret diagnosis", "hidden thing", "What did the harbour teach", "far too old"] {
            #expect(!sent.contains(secret), "leaked: \(secret)")
        }
        for kept in ["harbour walk", "work was calm", "dinner at Ana", "the tide is patient"] {
            #expect(sent.contains(kept), "missing: \(kept)")
        }

        // Last entry skips what cannot be shared; a source with only private text is empty.
        #expect(VersoPromptEngine.entries(for: .lastEntry, in: all, today: today).map(\.id) == ["4"])
        let onlyPrivate = [entry("p", today.adding(days: -2), "<!--private-->\nall mine")]
        let empty = VersoPromptEngine.material(from: VersoPromptEngine.entries(for: .lastTwoWeeks, in: onlyPrivate, today: today))
        #expect(empty.isEmpty)
        #expect(empty.withheldEntries == 1)
        #expect(VersoPromptEngine.entries(for: .lastEntry, in: onlyPrivate, today: today).isEmpty)
    }

    @Test("A year ago prefers the exact day, a month ago widens to a small window")
    func promptSourceWindows() {
        let today = VersoDayKey(year: 2026, month: 11, day: 28)
        let all = [
            entry("y", VersoDayKey(year: 2025, month: 11, day: 28), "on this day last year"),
            entry("y2", VersoDayKey(year: 2025, month: 11, day: 30), "two days later"),
            entry("m", VersoDayKey(year: 2026, month: 10, day: 26), "near a month ago"),
        ]
        #expect(VersoPromptEngine.entries(for: .yearAgo, in: all, today: today).map(\.id) == ["y"])
        #expect(VersoPromptEngine.entries(for: .monthAgo, in: all, today: today).map(\.id) == ["m"])
        let custom = VersoPromptSource.custom(from: VersoDayKey(year: 2025, month: 11, day: 29), to: VersoDayKey(year: 2025, month: 12, day: 1))
        #expect(VersoPromptEngine.entries(for: custom, in: all, today: today).map(\.id) == ["y2"])
    }

    @Test("Model replies are reduced to one clean question line")
    func cleanReply() {
        #expect(VersoPromptEngine.cleanReply("\n\"A year ago you were nervous. How is it now?\"\n\nExtra notes") == "A year ago you were nervous. How is it now?")
        #expect(VersoPromptEngine.cleanReply("Question: what  changed?\n") == "what changed?")
    }

    @Test("Previews separate headings from body and entries from each other")
    func previewSeparators() {
        let d = VersoDayKey(year: 2026, month: 11, day: 27)
        let line = VersoText.previewLine([
            entry("1", d, "# Morning Coffee\non the porch, *slowly*\n- toast"),
            entry("2", d, "<!--prompt--> machine words\n## Evening\nquiet"),
        ])
        #expect(line == "Morning Coffee · on the porch, slowly · • toast  —  Evening · quiet")
    }

    @Test("External text paste is refused, Verso-marked text and images are accepted")
    func pastePolicy() {
        let pb = testPasteboard()
        defer { pb.releaseGlobally() }

        pb.clearContents()
        pb.setString("words from a web page", forType: .string)
        #expect(VersoPastePolicy.decide(pb) == .refusedText)

        pb.clearContents()
        pb.setString("a line I wrote in Verso", forType: .string)
        VersoTypedTextMarker.mark(pb)
        #expect(VersoPastePolicy.decide(pb) == .versoText("a line I wrote in Verso"))

        // A forged or stale mark does not match.
        pb.clearContents()
        pb.setString("swapped text", forType: .string)
        pb.setData(VersoTypedTextMarker.seal("a line I wrote in Verso"), forType: VersoTypedTextMarker.pasteboardType)
        #expect(VersoPastePolicy.decide(pb) == .refusedText)

        pb.clearContents()
        pb.setString("<b>rich</b>", forType: .html)
        #expect(VersoPastePolicy.decide(pb) == .refusedText)

        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        pb.clearContents()
        pb.setData(rep.representation(using: .png, properties: [:])!, forType: .png)
        #expect(VersoPastePolicy.decide(pb) == .media)
        // An image copied from a browser also carries its address as text: still a photo.
        pb.setString("https://example.com/photo.png", forType: .string)
        #expect(VersoPastePolicy.decide(pb) == .media)
    }

    @Test("Writing assistance defaults off, persists as plain files and flips NSTextView flags")
    @MainActor
    func writingAssistance() {
        var store: [String: String] = [:]
        var wa = VersoWritingAssistance.load(get: { store[$0] })
        #expect(wa == VersoWritingAssistance())
        #expect(!wa.spellCheck && !wa.autocorrect && !wa.capitalizeSentences && !wa.capitalizeI)

        let tv = NSTextView()
        tv.isContinuousSpellCheckingEnabled = true
        tv.isAutomaticSpellingCorrectionEnabled = true
        wa.apply(to: tv)
        #expect(!tv.isContinuousSpellCheckingEnabled)
        #expect(!tv.isAutomaticSpellingCorrectionEnabled)
        #expect(!tv.isAutomaticTextReplacementEnabled)
        #expect(tv.inlinePredictionType == .no)

        wa.spellCheck = true
        wa.autocorrect = true
        wa.capitalizeI = true
        wa.save(set: { k, v in store[k] = v })
        #expect(store["spell-check"] == "1" && store["autocorrect"] == "1" && store["capitalize-i"] == "1")
        #expect(store["auto-capitalize"] == nil)
        let again = VersoWritingAssistance.load(get: { store[$0] })
        #expect(again == wa)
        again.apply(to: tv)
        #expect(tv.isContinuousSpellCheckingEnabled)
        #expect(tv.isAutomaticSpellingCorrectionEnabled)
        #expect(!tv.isAutomaticTextReplacementEnabled)
    }

    @Test("Auto-capitalisation of sentences and the pronoun I")
    func autoCapitalize() {
        #expect(VersoAutoCapitalize.adjust(typed: "t", before: "", sentences: true, pronounI: false)?.text == "T")
        #expect(VersoAutoCapitalize.adjust(typed: "t", before: "Done. ", sentences: true, pronounI: false)?.text == "T")
        #expect(VersoAutoCapitalize.adjust(typed: "t", before: "Done.\" ", sentences: true, pronounI: false)?.text == "T")
        #expect(VersoAutoCapitalize.adjust(typed: "t", before: "and ", sentences: true, pronounI: false) == nil)
        #expect(VersoAutoCapitalize.adjust(typed: "t", before: "", sentences: false, pronounI: true) == nil)
        let i = VersoAutoCapitalize.adjust(typed: " ", before: "then i", sentences: false, pronounI: true)
        #expect(i?.replaceBack == 1 && i?.text == "I ")
        #expect(VersoAutoCapitalize.adjust(typed: "'", before: "i", sentences: false, pronounI: true)?.text == "I'")
        #expect(VersoAutoCapitalize.adjust(typed: " ", before: "hi", sentences: false, pronounI: true) == nil)
        #expect(VersoAutoCapitalize.adjust(typed: " ", before: "then i", sentences: true, pronounI: false) == nil)
    }

    @Test("Dividers, private marks and prompts are deleted whole")
    func atomicDeletion() {
        let md = "first line\n***\nsecond line"
        let attr = VersoRichText.attributedString(fromMarkdown: md, style: style)
        let ns = attr.string as NSString
        let rule = ns.range(of: VersoText.hrDisplayText)
        let after = NSMaxRange(rule) + 1 // start of "second line"

        func delete(_ r: NSRange) -> String {
            let m = NSMutableAttributedString(attributedString: attr)
            m.deleteCharacters(in: VersoRichText.normalizedDeletion(in: m, range: r))
            return VersoRichText.markdown(from: m)
        }
        // Backspace at the start of the following line.
        #expect(delete(NSRange(location: after - 1, length: 1)) == "first line\nsecond line")
        // Backspace / forward delete on the rule itself.
        #expect(delete(NSRange(location: rule.location + 3, length: 1)) == "first line\nsecond line")
        #expect(delete(NSRange(location: rule.location - 1, length: 1)) == "first line\nsecond line")
        // A selection that covers part of the rule.
        #expect(delete(NSRange(location: 6, length: rule.location - 6 + 2)) == "first second line")
        // A selection ending just before the rule keeps the rule on its own line.
        #expect(delete(NSRange(location: 5, length: 6)) == "first\n***\nsecond line")

        let p = VersoRichText.attributedString(fromMarkdown: "<!--prompt--> How now?\nmine", style: style)
        let m = NSMutableAttributedString(attributedString: p)
        let nl = (p.string as NSString).range(of: "\n")
        m.deleteCharacters(in: VersoRichText.normalizedDeletion(in: m, range: NSRange(location: nl.location, length: 1)))
        #expect(VersoRichText.markdown(from: m) == "mine")

        // Typing right after a rule moves to its own line instead of joining the rule.
        #expect(VersoRichText.adjustedInsertion("x", in: attr, at: NSMaxRange(rule)) == "\nx")
        #expect(VersoRichText.isInsideAtomicLine(attr, at: rule.location + 2))
    }

    @Test("Inserting a prompt puts it on its own line with the cursor ready below")
    func insertPrompt() {
        let storage = NSTextStorage(attributedString: VersoRichText.attributedString(fromMarkdown: "", style: style))
        let sel = VersoRichText.insertPrompt("How do you  feel\nnow?", in: storage, selection: NSRange(location: 0, length: 0), style: style)
        #expect(sel.location == storage.length)
        storage.append(NSAttributedString(string: "Honestly, better.", attributes: style.attributes()))
        #expect(VersoRichText.markdown(from: storage) == "<!--prompt--> How do you feel now?\nHonestly, better.")
    }
}
