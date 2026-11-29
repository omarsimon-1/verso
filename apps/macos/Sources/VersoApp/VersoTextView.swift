import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VersoCore

public enum EditorAction: Sendable {
    case toggleInline(String)
    case setBlock(String?)
    case toggleBullet
    case insertDivider
    case togglePrivateSection
    case insertPrompt(String)
}

/// TextKit 2 AppKit NSTextView tailored for Verso's rich-text-without-visible-markup writing surface.
final class VersoNSTextView: NSTextView {
    var styleConfig: VersoStyleConfig = .defaultConfig()
    var pendingFormat: (location: Int, inline: Set<String>, block: String?)?
    var onMarkdownChanged: ((String, String) -> Void)?
    var onAttachFiles: (([URL]) -> Void)?
    var onAttachImageData: ((Data, String, String) -> Void)?
    var onHeightChanged: ((CGFloat) -> Void)?
    var onRequestTypewriterScroll: ((Bool) -> Void)?
    var onActivity: (() -> Void)?
    /// Backspace at the very start of the draft, or ⌘Z with nothing left to undo: asks the
    /// app to un-finish the entry finished just before. Returns true when it did.
    var onUndoFinish: (() -> Bool)?
    var canUndoFinish: (() -> Bool)?
    /// Text from outside Verso was offered (paste, drop or Services) and refused.
    var onRefusedText: (() -> Void)?
    var drawStaticCaret: Bool = false
    var writingAssistance = VersoWritingAssistance() {
        didSet { if isEditable { writingAssistance.apply(to: self) } }
    }

    private var suppressNotifications = false
    private var lastReportedHeight: CGFloat = 0
    private var applyingOwnEdit = false
    /// The draft keeps its own undo history: it is cleared whenever a different entry loads.
    private let draftUndo = UndoManager()

    init(editable: Bool) {
        // Explicitly opt into TextKit 2 via NSTextView(usingTextLayoutManager: true)
        let container = NSTextContainer(size: NSSize(width: 520, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        let layoutManager = NSTextLayoutManager()
        layoutManager.textContainer = container
        let contentStorage = NSTextContentStorage()
        contentStorage.addTextLayoutManager(layoutManager)

        super.init(frame: .zero, textContainer: container)

        self.isEditable = editable
        self.isSelectable = true
        self.isRichText = true
        self.allowsUndo = editable
        self.drawsBackground = false
        self.backgroundColor = .clear
        self.textContainerInset = NSSize(width: 0, height: 2)
        self.isVerticallyResizable = true
        self.isHorizontallyResizable = false
        self.autoresizingMask = [.width]
        self.isAutomaticQuoteSubstitutionEnabled = false
        self.isAutomaticDashSubstitutionEnabled = false
        self.isAutomaticTextReplacementEnabled = false
        self.isAutomaticLinkDetectionEnabled = false
        self.isAutomaticDataDetectionEnabled = false
        self.smartInsertDeleteEnabled = false
        self.usesFindBar = false
        self.usesInspectorBar = false
        self.importsGraphics = false
        self.isAutomaticTextCompletionEnabled = false
        self.inlinePredictionType = .no
        self.writingToolsBehavior = .none
        if editable {
            writingAssistance.apply(to: self)
            registerForDraggedTypes([.fileURL, .png, .tiff, VersoTypedTextMarker.pasteboardType, .string])
        } else {
            self.isContinuousSpellCheckingEnabled = false
            self.isAutomaticSpellingCorrectionEnabled = false
        }
    }

    override var undoManager: UndoManager? {
        isEditable ? draftUndo : super.undoManager
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) not implemented")
    }

    override var acceptsFirstResponder: Bool {
        true
    }

    func applyStyleConfig(_ config: VersoStyleConfig, palette: VersoPalette) {
        self.styleConfig = config
        self.insertionPointColor = palette.nsAccent
        self.selectedTextAttributes = [
            .backgroundColor: palette.nsSelection,
            .foregroundColor: palette.nsFg,
        ]
        if let storage = textStorage {
            suppressNotifications = true
            VersoRichText.restyle(storage: storage, style: config)
            suppressNotifications = false
        }
        syncTypingAttributes()
        recomputeHeight()
    }

    func loadMarkdown(_ md: String) {
        guard let storage = textStorage else { return }
        suppressNotifications = true
        let attr = VersoRichText.attributedString(fromMarkdown: md, style: styleConfig)
        storage.setAttributedString(attr)
        draftUndo.removeAllActions()
        pendingFormat = nil
        if isEditable {
            setSelectedRange(NSRange(location: storage.length, length: 0))
        }
        suppressNotifications = false
        syncTypingAttributes()
        recomputeHeight()
    }

    func currentMarkdown() -> String {
        guard let storage = textStorage else { return "" }
        return VersoRichText.markdown(from: storage)
    }

    func performEditorAction(_ action: EditorAction) {
        guard isEditable, let storage = textStorage else { return }
        let sel = selectedRange()
        var newSel = sel
        var newTyping: [NSAttributedString.Key: Any]?
        breakUndoCoalescing()
        let before = NSAttributedString(attributedString: storage)

        switch action {
        case .toggleInline(let tag):
            newTyping = VersoRichText.toggleInline(tag, in: storage, selection: sel, style: styleConfig, pending: &pendingFormat)
        case .setBlock(let block):
            newTyping = VersoRichText.setBlock(block, in: storage, selection: sel, style: styleConfig, pending: &pendingFormat)
        case .toggleBullet:
            newSel = VersoRichText.toggleBullet(in: storage, selection: sel, style: styleConfig)
            pendingFormat = nil
        case .insertDivider:
            newSel = VersoRichText.insertDivider(in: storage, selection: sel, style: styleConfig)
            pendingFormat = nil
        case .togglePrivateSection:
            newSel = VersoRichText.togglePrivateSection(in: storage, selection: sel, style: styleConfig)
            pendingFormat = nil
        case .insertPrompt(let question):
            newSel = VersoRichText.insertPrompt(question, in: storage, selection: sel, style: styleConfig)
            pendingFormat = nil
        }
        registerSnapshotUndo(
            restoring: before, selection: sel,
            redo: NSAttributedString(attributedString: storage), redoSelection: newSel,
            name: action.undoName
        )

        if newSel != sel {
            setSelectedRange(newSel)
        }
        if let newTyping {
            typingAttributes = newTyping
        } else {
            syncTypingAttributes()
        }
        notifyChange()
    }

    /// Undo for edits Verso makes itself (formatting, dividers, private marks, prompts and
    /// whole-unit deletions): restores the full text and selection, and offers redo.
    private func registerSnapshotUndo(
        restoring old: NSAttributedString, selection oldSel: NSRange,
        redo new: NSAttributedString, redoSelection newSel: NSRange,
        name: String
    ) {
        draftUndo.registerUndo(withTarget: self) { tv in
            tv.applySnapshot(old, selection: oldSel)
            tv.registerSnapshotUndo(restoring: new, selection: newSel, redo: old, redoSelection: oldSel, name: name)
        }
        draftUndo.setActionName(name)
    }

    private func applySnapshot(_ snap: NSAttributedString, selection: NSRange) {
        guard let storage = textStorage else { return }
        suppressNotifications = true
        storage.setAttributedString(snap)
        suppressNotifications = false
        pendingFormat = nil
        setSelectedRange(NSRange(location: min(selection.location, storage.length), length: 0))
        syncTypingAttributes()
        notifyChange()
    }

    /// Replaces `range` with `text` as one undoable step, outside NSTextView's own typing.
    private func replaceAsUnit(_ range: NSRange, with text: String, name: String) {
        guard let storage = textStorage else { return }
        breakUndoCoalescing()
        let before = NSAttributedString(attributedString: storage)
        let oldSel = selectedRange()
        applyingOwnEdit = true
        storage.beginEditing()
        storage.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: typingAttributes))
        storage.endEditing()
        applyingOwnEdit = false
        let newSel = NSRange(location: range.location + (text as NSString).length, length: 0)
        registerSnapshotUndo(restoring: before, selection: oldSel, redo: NSAttributedString(attributedString: storage), redoSelection: newSel, name: name)
        setSelectedRange(newSel)
        pendingFormat = nil
        syncTypingAttributes()
        notifyChange()
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard isEditable, !applyingOwnEdit, let storage = textStorage, let rep = replacementString else {
            return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
        }
        if affectedCharRange.length > 0 {
            let whole = VersoRichText.normalizedDeletion(in: storage, range: affectedCharRange)
            if whole != affectedCharRange {
                replaceAsUnit(whole, with: rep, name: rep.isEmpty ? "Delete" : "Typing")
                return false
            }
        } else if !rep.isEmpty {
            if VersoRichText.isInsideAtomicLine(storage, at: affectedCharRange.location) {
                NSSound.beep()
                return false
            }
            let adjusted = VersoRichText.adjustedInsertion(rep, in: storage, at: affectedCharRange.location)
            if adjusted != rep {
                replaceAsUnit(affectedCharRange, with: adjusted, name: "Typing")
                return false
            }
        }
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    // MARK: - Undo, and un-finishing the entry finished a moment ago

    @objc func undo(_ sender: Any?) {
        if draftUndo.canUndo {
            draftUndo.undo()
        } else if onUndoFinish?() == true {
            return
        } else {
            NSSound.beep()
        }
    }

    @objc func redo(_ sender: Any?) {
        if draftUndo.canRedo { draftUndo.redo() } else { NSSound.beep() }
    }

    override func deleteBackward(_ sender: Any?) {
        if isEditable, selectedRange() == NSRange(location: 0, length: 0), onUndoFinish?() == true {
            return
        }
        super.deleteBackward(sender)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)):
            return isEditable && (draftUndo.canUndo || canUndoFinish?() == true)
        case #selector(redo(_:)):
            return isEditable && draftUndo.canRedo
        case #selector(paste(_:)), #selector(pasteAsPlainText(_:)), #selector(pasteAsRichText(_:)):
            guard isEditable else { return false }
            switch VersoPastePolicy.decide(.general) {
            case .media, .versoText: return true
            case .refusedText, .nothing: return false
            }
        default:
            return super.validateUserInterfaceItem(item)
        }
    }

    // MARK: - Typing (and opt-in auto-capitalisation)

    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard isEditable, let typed = (string as? String) ?? (string as? NSAttributedString)?.string,
              writingAssistance.capitalizeSentences || writingAssistance.capitalizeI,
              !hasMarkedText()
        else {
            super.insertText(string, replacementRange: replacementRange)
            return
        }
        let target = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
        let ns = self.string as NSString
        let before = ns.substring(to: min(target.location, ns.length))
        if target.length == 0, let fix = VersoAutoCapitalize.adjust(
            typed: typed,
            before: before,
            sentences: writingAssistance.capitalizeSentences,
            pronounI: writingAssistance.capitalizeI
        ) {
            let r = NSRange(location: target.location - fix.replaceBack, length: fix.replaceBack)
            super.insertText(fix.text, replacementRange: r)
            return
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    func syncTypingAttributes() {
        guard isEditable, let storage = textStorage else { return }
        let loc = selectedRange().location
        if let pending = pendingFormat, pending.location != loc {
            pendingFormat = nil
        }
        let (inline, block) = VersoRichText.activeFormat(in: storage, at: loc, pending: pendingFormat)
        typingAttributes = styleConfig.attributes(inline: inline, block: block)
    }

    override func insertNewline(_ sender: Any?) {
        guard isEditable, let storage = textStorage else {
            super.insertNewline(sender)
            return
        }
        if let nextSel = VersoRichText.handleReturn(in: storage, selection: selectedRange(), style: styleConfig) {
            setSelectedRange(nextSel)
            pendingFormat = nil
            syncTypingAttributes()
            notifyChange()
            return
        }
        pendingFormat = nil
        super.insertNewline(sender)
        syncTypingAttributes()
    }

    override func didChangeText() {
        super.didChangeText()
        guard !suppressNotifications else { return }
        // Advance pending format location if user typed while pending was active
        let loc = selectedRange().location
        if var p = pendingFormat {
            if loc > p.location, let storage = textStorage {
                let insertedRange = NSRange(location: p.location, length: loc - p.location)
                let insertedStr = (storage.string as NSString).substring(with: insertedRange)
                if insertedStr.contains("\n") {
                    pendingFormat = nil
                } else {
                    storage.setAttributes(styleConfig.attributes(inline: p.inline, block: p.block), range: insertedRange)
                    p.location = loc
                    pendingFormat = p
                }
            } else {
                pendingFormat = nil
            }
        }
        syncTypingAttributes()
        notifyChange()
    }

    override func setSelectedRange(_ charRange: NSRange, affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
        super.setSelectedRange(charRange, affinity: affinity, stillSelecting: stillSelectingFlag)
        guard !suppressNotifications, !stillSelectingFlag else { return }
        if let p = pendingFormat, p.location != charRange.location {
            pendingFormat = nil
        }
        syncTypingAttributes()
        if isEditable {
            onActivity?()
            onRequestTypewriterScroll?(false)
        }
    }

    // MARK: - Paste & Continuity Camera

    // Every word in Verso is typed by the writer: text from other apps is refused on every
    // inbound path (paste, drag, Services). Photos and videos still paste and drop, and text
    // Verso copied itself (marked with `VersoTypedTextMarker`) pastes back as plain text.

    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        pasteFrom(.general)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        guard isEditable else { return }
        pasteFrom(.general)
    }

    override func pasteAsRichText(_ sender: Any?) {
        guard isEditable else { return }
        pasteFrom(.general)
    }

    @discardableResult
    func pasteFrom(_ pb: NSPasteboard) -> Bool {
        switch VersoPastePolicy.decide(pb) {
        case .media:
            return handleMediaPasteboard(pb)
        case .versoText(let str):
            // Plain text only, so stray fonts or colours never come along.
            insertText(str, replacementRange: selectedRange())
            return true
        case .refusedText:
            onRefusedText?()
            NSSound.beep()
            return false
        case .nothing:
            return false
        }
    }

    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        let ok = super.writeSelection(to: pboard, types: types)
        if ok { VersoTypedTextMarker.mark(pboard) }
        return ok
    }

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if isEditable, VersoPastePolicy.isTextType(type), !VersoTypedTextMarker.isGenuine(pboard) {
            onRefusedText?()
            return false
        }
        return super.readSelection(from: pboard, type: type)
    }

    @discardableResult
    private func handleMediaPasteboard(_ pb: NSPasteboard) -> Bool {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
        ]) as? [URL], !urls.isEmpty {
            let mediaURLs = urls.filter { VersoMediaKind.detect(path: $0.path) != nil }
            if !mediaURLs.isEmpty {
                onAttachFiles?(mediaURLs)
                return true
            }
        }
        // Image data wins over any address or caption text that came along with it.
        if VersoPastePolicy.hasImageData(pb) {
            if let png = pb.data(forType: .png) {
                onAttachImageData?(png, "pasted image.png", "png")
                return true
            }
            let heicType = NSPasteboard.PasteboardType(UTType.heic.identifier)
            if let heic = pb.data(forType: heicType) {
                onAttachImageData?(heic, "photo.heic", "heic")
                return true
            }
            if let jpeg = pb.data(forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier)) {
                onAttachImageData?(jpeg, "photo.jpg", "jpg")
                return true
            }
            if let tiff = pb.data(forType: .tiff),
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                onAttachImageData?(png, "pasted image.png", "png")
                return true
            }
        }
        return false
    }

    // Continuity Camera / "Import from iPhone or iPad"
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        guard isEditable else { return super.validRequestor(forSendType: sendType, returnType: returnType) }
        let supported: Set<NSPasteboard.PasteboardType> = [
            .png, .tiff,
            NSPasteboard.PasteboardType(UTType.jpeg.identifier),
            NSPasteboard.PasteboardType(UTType.heic.identifier),
            NSPasteboard.PasteboardType(UTType.image.identifier),
        ]
        if let returnType, supported.contains(returnType) {
            return self
        }
        // Services that would type text into the journal are not offered.
        if let returnType, VersoPastePolicy.isTextType(returnType) {
            return nil
        }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    override func readSelection(from pboard: NSPasteboard) -> Bool {
        guard isEditable else { return super.readSelection(from: pboard) }
        if !VersoPastePolicy.mediaFileURLs(pboard).isEmpty || VersoPastePolicy.hasImageData(pboard),
           handleMediaPasteboard(pboard) {
            return true
        }
        if !VersoPastePolicy.hasImageData(pboard) {
            return false
        }
        if let img = NSImage(pasteboard: pboard),
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            onAttachImageData?(png, "iPhone photo.png", "png")
            return true
        }
        return super.readSelection(from: pboard)
    }

    // MARK: - Drag & Drop on TextView

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard isEditable else { return [] }
        switch VersoPastePolicy.decide(sender.draggingPasteboard) {
        case .media: return .copy
        case .versoText: return super.draggingEntered(sender)
        case .refusedText, .nothing: return []
        }
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard isEditable else { return [] }
        switch VersoPastePolicy.decide(sender.draggingPasteboard) {
        case .media: return .copy
        case .versoText: return super.draggingUpdated(sender)
        case .refusedText, .nothing: return []
        }
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard isEditable else { return false }
        switch VersoPastePolicy.decide(sender.draggingPasteboard) {
        case .media: return handleMediaPasteboard(sender.draggingPasteboard)
        case .versoText: return super.performDragOperation(sender)
        case .refusedText:
            onRefusedText?()
            return false
        case .nothing: return false
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        // AutoFill (contacts, passwords) would insert text that was not typed.
        for item in menu.items where item.title.localizedCaseInsensitiveContains("AutoFill") {
            menu.removeItem(item)
        }
        return menu
    }

    // MARK: - Layout & Typewriter Scroll

    override func setFrameSize(_ newSize: NSSize) {
        let oldWidth = frame.width
        super.setFrameSize(newSize)
        if abs(oldWidth - newSize.width) > 0.5 {
            recomputeHeight()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard drawStaticCaret, isEditable else { return }
        let sel = selectedRange()
        guard let tlm = textLayoutManager, let tcs = textContentStorage else { return }
        let endLoc = tcs.location(tcs.documentRange.location, offsetBy: min(sel.location, string.utf16.count))
            ?? tcs.documentRange.endLocation
        tlm.ensureLayout(for: tlm.documentRange)
        var caretRect: CGRect?
        tlm.enumerateTextSegments(in: NSTextRange(location: endLoc), type: .selection, options: []) { _, rect, _, _ in
            caretRect = rect
            return false
        }
        if let rect = caretRect {
            let lineH = styleConfig.fontSize * 1.22
            let bar = NSRect(
                x: rect.minX + textContainerOrigin.x + 0.5,
                y: rect.maxY + textContainerOrigin.y - lineH - 2.0,
                width: 1.5,
                height: lineH
            )
            insertionPointColor.setFill()
            bar.fill()
        }
    }

    func recomputeHeight() {
        guard let tc = textContainer else { return }
        let width = max(120, bounds.width > 0 ? bounds.width : tc.containerSize.width)
        tc.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)

        var measured: CGFloat = styleConfig.fontSize * 1.6 + 6
        if let tlm = textLayoutManager {
            tlm.ensureLayout(for: tlm.documentRange)
            let usage = tlm.usageBoundsForTextContainer
            measured = max(measured, ceil(usage.height) + textContainerInset.height * 2 + 4)
        } else if let lm = layoutManager {
            lm.ensureLayout(for: tc)
            let used = lm.usedRect(for: tc)
            measured = max(measured, ceil(used.height) + textContainerInset.height * 2 + 4)
        }
        if abs(measured - lastReportedHeight) > 0.5 {
            lastReportedHeight = measured
            onHeightChanged?(measured)
        }
    }

    /// Typewriter scrolling: keeps the active line around 45% viewport height when it drifts.
    func scrollCaretToTypewriterBand(force: Bool) {
        guard isEditable, let scrollView = enclosingScrollView, let docView = scrollView.documentView else { return }
        let sel = selectedRange()
        let caretRectScreen = firstRect(forCharacterRange: sel, actualRange: nil)
        guard let win = window, caretRectScreen != .zero else { return }
        let winRect = win.convertFromScreen(caretRectScreen)
        let localInDoc = docView.convert(winRect, from: nil)

        let clipBounds = scrollView.contentView.bounds
        let viewportHeight = clipBounds.height
        guard viewportHeight > 100 else { return }

        let y = localInDoc.midY
        let seen = y - clipBounds.minY
        if force || seen > viewportHeight * 0.62 || seen < 40 {
            let maxY = max(0, docView.bounds.height - viewportHeight)
            let targetY = min(max(0, y - viewportHeight * 0.45), maxY)
            scrollView.contentView.scroll(to: NSPoint(x: clipBounds.minX, y: targetY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    private func notifyChange() {
        recomputeHeight()
        let md = currentMarkdown()
        let plain = string
        onActivity?()
        onMarkdownChanged?(md, plain)
        onRequestTypewriterScroll?(false)
    }
}

struct VersoTextEditorView: NSViewRepresentable {
    var markdown: String
    var editable: Bool
    var fontSize: Int
    var palette: VersoPalette
    var columnWidth: CGFloat
    var reloadToken: UUID
    var focusToken: UUID
    var drawStaticCaret: Bool = false
    var onRegisterActionHandler: ((((EditorAction) -> Void)?) -> Void)?
    var onMarkdownChanged: ((String, String) -> Void)?
    var onAttachFiles: (([URL]) -> Void)?
    var onAttachImageData: ((Data, String, String) -> Void)?
    var onActivity: (() -> Void)?
    var writingAssistance = VersoWritingAssistance()
    var onUndoFinish: (() -> Bool)?
    var canUndoFinish: (() -> Bool)?
    var onRefusedText: (() -> Void)?
    @Binding var measuredHeight: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> VersoNSTextView {
        let tv = VersoNSTextView(editable: editable)
        tv.drawStaticCaret = drawStaticCaret
        context.coordinator.textView = tv
        let config = styleConfig()
        tv.applyStyleConfig(config, palette: palette)
        tv.onHeightChanged = { [weak coord = context.coordinator] h in
            DispatchQueue.main.async {
                coord?.parent.measuredHeight = h
            }
        }
        tv.onMarkdownChanged = { [weak coord = context.coordinator] md, plain in
            coord?.lastEmittedMarkdown = md
            coord?.parent.onMarkdownChanged?(md, plain)
        }
        tv.onAttachFiles = { [weak coord = context.coordinator] urls in
            coord?.parent.onAttachFiles?(urls)
        }
        tv.onAttachImageData = { [weak coord = context.coordinator] data, name, ext in
            coord?.parent.onAttachImageData?(data, name, ext)
        }
        tv.onActivity = { [weak coord = context.coordinator] in
            coord?.parent.onActivity?()
        }
        tv.onUndoFinish = { [weak coord = context.coordinator] in
            coord?.parent.onUndoFinish?() ?? false
        }
        tv.canUndoFinish = { [weak coord = context.coordinator] in
            coord?.parent.canUndoFinish?() ?? false
        }
        tv.onRefusedText = { [weak coord = context.coordinator] in
            coord?.parent.onRefusedText?()
        }
        if editable {
            tv.writingAssistance = writingAssistance
        }
        tv.onRequestTypewriterScroll = { [weak tv] force in
            DispatchQueue.main.async {
                tv?.scrollCaretToTypewriterBand(force: force)
            }
        }
        tv.loadMarkdown(markdown)
        context.coordinator.lastReloadToken = reloadToken
        context.coordinator.lastFocusToken = focusToken
        context.coordinator.lastFontSize = fontSize
        context.coordinator.lastIsDark = palette.isDark
        context.coordinator.lastEmittedMarkdown = markdown

        if editable {
            onRegisterActionHandler? { [weak tv] action in
                tv?.performEditorAction(action)
            }
            DispatchQueue.main.async {
                tv.window?.makeFirstResponder(tv)
                tv.scrollCaretToTypewriterBand(force: true)
            }
        }
        return tv
    }

    func updateNSView(_ nsView: VersoNSTextView, context: Context) {
        context.coordinator.parent = self
        if editable && nsView.writingAssistance != writingAssistance {
            nsView.writingAssistance = writingAssistance
        }
        if nsView.drawStaticCaret != drawStaticCaret {
            nsView.drawStaticCaret = drawStaticCaret
            nsView.needsDisplay = true
        }
        if editable {
            onRegisterActionHandler? { [weak nsView] action in
                nsView?.performEditorAction(action)
            }
        }

        if context.coordinator.lastFontSize != fontSize || context.coordinator.lastIsDark != palette.isDark {
            context.coordinator.lastFontSize = fontSize
            context.coordinator.lastIsDark = palette.isDark
            nsView.applyStyleConfig(styleConfig(), palette: palette)
        }

        if context.coordinator.lastReloadToken != reloadToken
            || (!editable && context.coordinator.lastEmittedMarkdown != markdown)
        {
            context.coordinator.lastReloadToken = reloadToken
            context.coordinator.lastEmittedMarkdown = markdown
            nsView.loadMarkdown(markdown)
            if editable {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                    nsView.scrollCaretToTypewriterBand(force: true)
                }
            }
        }

        if editable && context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async {
                nsView.window?.makeFirstResponder(nsView)
                nsView.scrollCaretToTypewriterBand(force: true)
            }
        }
    }

    static func dismantleNSView(_ nsView: VersoNSTextView, coordinator: Coordinator) {
        if coordinator.parent.editable {
            coordinator.parent.onRegisterActionHandler?(nil)
        }
    }

    private func styleConfig() -> VersoStyleConfig {
        VersoStyleConfig(
            fontSize: CGFloat(fontSize),
            fgColor: palette.nsFg,
            mutedColor: palette.nsMuted,
            ruleColor: palette.nsRule
        )
    }

    final class Coordinator {
        var parent: VersoTextEditorView
        weak var textView: VersoNSTextView?
        var lastReloadToken: UUID = UUID()
        var lastFocusToken: UUID = UUID()
        var lastFontSize: Int = 14
        var lastIsDark: Bool = false
        var lastEmittedMarkdown: String = ""

        init(_ parent: VersoTextEditorView) {
            self.parent = parent
        }
    }
}

extension EditorAction {
    var undoName: String {
        switch self {
        case .toggleInline: return "Format"
        case .setBlock: return "Format"
        case .toggleBullet: return "Bullet List"
        case .insertDivider: return "Divider"
        case .togglePrivateSection: return "Private Section"
        case .insertPrompt: return "Prompt"
        }
    }
}
