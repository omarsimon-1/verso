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
    var drawStaticCaret: Bool = false

    private var suppressNotifications = false
    private var lastReportedHeight: CGFloat = 0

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
        if editable {
            registerForDraggedTypes([.fileURL, .png, .tiff])
        }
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
        }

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

    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        let pb = NSPasteboard.general
        if handleMediaPasteboard(pb) {
            return
        }
        // Always paste text as plain text so external fonts/colors never leak into Verso
        if let str = pb.string(forType: .string) {
            insertText(str, replacementRange: selectedRange())
        }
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
        // Only intercept raw image paste when no plain string is on the pasteboard
        if pb.string(forType: .string) == nil {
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
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    override func readSelection(from pboard: NSPasteboard) -> Bool {
        guard isEditable else { return super.readSelection(from: pboard) }
        if handleMediaPasteboard(pboard) {
            return true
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
        if sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard isEditable else { return false }
        if handleMediaPasteboard(sender.draggingPasteboard) {
            return true
        }
        return super.performDragOperation(sender)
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
            let lineH = max(styleConfig.fontSize * 1.25, rect.height)
            let bar = NSRect(
                x: rect.minX + textContainerOrigin.x + 0.5,
                y: rect.minY + textContainerOrigin.y + max(0, (rect.height - lineH) / 2),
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
