import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VersoCore

struct DayPageView: View {
    @Bindable var state: AppState
    @State private var isHoveringDate: Bool = false
    @State private var isHoveringPrompt: Bool = false
    /// Off-screen snapshots cannot hover; this forces the brightened header.
    var forceHeaderHover: Bool = false
    @State private var isDropTargeted: Bool = false

    var body: some View {
        let p = state.palette
        let px = CGFloat(state.fontSize)
        let col = state.columnWidth
        let finished = state.finishedEntriesForCurrentDay
        let isToday = state.currentDay == .today()
        let isVeiled = state.veilChars != nil

        ZStack(alignment: .top) {
            ScrollView(.vertical) {
                HStack(spacing: 0) {
                    Spacer(minLength: 24)
                    VStack(alignment: .leading, spacing: 0) {
                        if !isVeiled {
                            dateHeader(p: p, px: px)
                            onThisDaySection(p: p, px: px)

                            ForEach(Array(finished.enumerated()), id: \.element.id) { idx, entry in
                                if idx > 0 {
                                    hairlineRule(p: p)
                                }
                                FinishedEntryView(state: state, entry: entry)
                            }

                            if isToday {
                                if !finished.isEmpty {
                                    hairlineRule(p: p)
                                }
                                DraftEntryView(state: state)
                            }

                            Spacer(minLength: 480)
                                .frame(height: 480)
                        } else if isToday {
                            // Keep the real VersoTextEditorView mounted & focused behind the ticker veil
                            DraftEntryView(state: state)
                                .opacity(0.001)
                                .frame(height: 1)
                                .clipped()
                        }
                    }
                    .frame(width: col, alignment: .leading)
                    Spacer(minLength: 24)
                }
            }
            .scrollIndicators(.never)
            .background(p.bg)

            if let veilN = state.veilChars {
                PrivacyTickerOverlay(state: state, visibleChars: veilN)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers)
        }
    }

    @ViewBuilder
    private func dateHeader(p: VersoPalette, px: CGFloat) -> some View {
        let lit = isHoveringDate || isHoveringPrompt || forceHeaderHover || state.forceHeaderHoverForSnapshot
        let showReflect = state.currentDay == .today() && (lit || state.isPrompting)
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    Text(state.currentDay.headerTitle)
                        .font(VersoTypography.monoFont(size: max(11, px - 2)))
                        .foregroundStyle(lit ? p.fg.opacity(0.85) : p.muted)
                    // Always visible; hovering the date row brightens it.
                    Text("≡")
                        .font(VersoTypography.monoFont(size: px, weight: lit ? .semibold : .regular))
                        .foregroundStyle(lit ? p.fg : p.muted)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(isHoveringDate || forceHeaderHover || state.forceHeaderHoverForSnapshot ? p.rowSelected : Color.clear)
                        )
                        .padding(.leading, 6)
                        .help("Calendar, totals and search (⇧⌘M)")
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    state.toggleCalendar()
                }
                // Reflect appears beside ≡ only while the header is hovered.
                reflectButton(p: p)
                    .padding(.leading, 8)
                    .opacity(showReflect ? 1 : 0)
                    .allowsHitTesting(showReflect)
                    .accessibilityHidden(!showReflect)
            }
            .contentShape(Rectangle())
            .onHover { hovering in
                isHoveringDate = hovering
            }
            .animation(.easeInOut(duration: 0.14), value: lit)
            Spacer(minLength: 8)
            if state.isDemo {
                Text("demo journal")
                    .font(VersoTypography.monoFont(size: max(10, px - 3)))
                    .foregroundStyle(p.muted.opacity(0.65))
            }
        }
        .padding(.top, 36)
        .padding(.bottom, 20)
    }

    private func reflectButton(p: VersoPalette) -> some View {
        Button {
            state.togglePromptPicker()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "text.bubble")
                    .font(.system(size: 11, weight: .medium))
                Text(state.isPrompting ? "asking…" : "reflect")
                    .font(VersoTypography.monoFont(size: 11))
            }
            .foregroundStyle(isHoveringPrompt ? p.fg : p.fg.opacity(0.75))
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(Capsule().fill(isHoveringPrompt ? p.rowSelected : Color.clear))
            .overlay(Capsule().strokeBorder(isHoveringPrompt ? p.fg.opacity(0.4) : p.rule, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { isHoveringPrompt = $0 }
        .help("Reflect — a question from your past entries (⌘R)")
    }

    @ViewBuilder
    private func onThisDaySection(p: VersoPalette, px: CGFloat) -> some View {
        let items = state.onThisDayItems
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items, id: \.date) { item in
                    Button {
                        state.goTo(item.date)
                    } label: {
                        Text("\(String(item.date.year)) · \(item.snippet)")
                            .font(VersoTypography.monoFont(size: max(11, px - 2)))
                            .foregroundStyle(p.muted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 14)
        }
    }

    private func hairlineRule(p: VersoPalette) -> some View {
        Rectangle()
            .fill(p.rule)
            .frame(height: 1)
            .padding(.vertical, 20)
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        guard state.isUnlocked else { return false }
        for provider in providers {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let u = item as? URL {
                    url = u
                } else if let str = item as? String {
                    url = URL(string: str)
                }
                if let url {
                    Task { @MainActor in
                        state.attachFiles([url])
                    }
                }
            }
        }
        return true
    }
}

struct FinishedEntryView: View {
    @Bindable var state: AppState
    let entry: VersoEntry
    @State private var height: CGFloat = 28

    var body: some View {
        let p = state.palette
        let px = CGFloat(state.fontSize)

        VStack(alignment: .leading, spacing: 0) {
            if !entry.stampLabel.isEmpty {
                Text(entry.stampLabel)
                    .font(VersoTypography.monoFont(size: max(10, px - 3)))
                    .foregroundStyle(p.muted)
                    .padding(.bottom, 4)
            }

            if !entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VersoTextEditorView(
                    markdown: entry.text,
                    editable: false,
                    fontSize: state.fontSize,
                    palette: p,
                    columnWidth: state.columnWidth,
                    reloadToken: state.editorReloadToken,
                    focusToken: UUID(),
                    measuredHeight: $height
                )
                .frame(width: state.columnWidth, height: max(22, height))
            }

            ForEach(entry.media) { m in
                MediaAttachmentView(state: state, media: m)
            }
        }
    }
}

struct DraftEntryView: View {
    @Bindable var state: AppState
    @State private var height: CGFloat = 34

    var body: some View {
        let p = state.palette
        let px = CGFloat(state.fontSize)

        VStack(alignment: .leading, spacing: 0) {
            if !state.draftStampLabel.isEmpty {
                Text(state.draftStampLabel)
                    .font(VersoTypography.monoFont(size: max(10, px - 3)))
                    .foregroundStyle(p.muted)
                    .padding(.bottom, 4)
            }

            VersoTextEditorView(
                markdown: state.draftEntry.text,
                editable: true,
                fontSize: state.fontSize,
                palette: p,
                columnWidth: state.columnWidth,
                reloadToken: state.editorReloadToken,
                focusToken: state.focusDraftToken,
                drawStaticCaret: state.showStaticCaretForSnapshot,
                onRegisterActionHandler: { handler in
                    state.editorActionHandler = handler
                },
                onMarkdownChanged: { md, plain in
                    state.updateDraftText(md, plainText: plain)
                },
                onAttachFiles: { urls in
                    state.attachFiles(urls)
                },
                onAttachImageData: { data, name, ext in
                    state.attachImageData(data, name: name, ext: ext)
                },
                onActivity: {
                    state.recordActivity()
                },
                writingAssistance: state.writingAssistance,
                onUndoFinish: {
                    state.undoFinishEntry(currentMarkdown: state.draftEntry.text)
                },
                canUndoFinish: {
                    state.canUndoFinish
                },
                onRefusedText: {
                    state.setStatus("Only words you type go in Verso — text from other apps isn't pasted. Photos and videos are fine.")
                },
                measuredHeight: $height
            )
            .frame(width: state.columnWidth, height: max(36, height))

            ForEach(state.draftEntry.media) { m in
                MediaAttachmentView(state: state, media: m)
            }
        }
    }
}

/// Privacy mode ticker: hides everything except the last `visibleChars` characters typed.
struct PrivacyTickerOverlay: View {
    @Bindable var state: AppState
    let visibleChars: Int
    @State private var caretOn: Bool = true

    var body: some View {
        let p = state.palette
        let px = CGFloat(state.fontSize)
        let tail = String(state.draftPlainTail.suffix(visibleChars))
            .replacingOccurrences(of: "\n", with: " ")

        HStack(spacing: 0) {
            Spacer(minLength: 24)
            HStack(spacing: 0) {
                Text(tail)
                    .font(VersoTypography.proseFont(size: px))
                    .foregroundStyle(p.fg)
                    .lineLimit(1)
                Rectangle()
                    .fill(p.accent)
                    .frame(width: 1.5, height: px * 1.25)
                    .opacity(caretOn ? 1.0 : 0.2)
                Spacer(minLength: 0)
            }
            .frame(width: state.columnWidth, alignment: .leading)
            .padding(.top, 160)
            Spacer(minLength: 24)
        }
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                caretOn = false
            }
        }
    }
}
