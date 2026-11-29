import AppKit
import SwiftUI
import VersoCore

// MARK: - Calendar & Totals panel (≡ / ⇧⌘M)

struct CalendarOverlayView: View {
    @Bindable var state: AppState

    private let weekdays = ["M", "T", "W", "T", "F", "S", "S"]

    var body: some View {
        let p = state.palette
        let px = CGFloat(state.fontSize)
        let searching = !state.panelQuery.trimmingCharacters(in: .whitespaces).isEmpty

        VStack(alignment: .leading, spacing: 0) {
            panelSearchField(p: p, px: px)
                .padding(.bottom, 14)

            if searching {
                panelResults(p: p, px: px)
            } else {
                monthGrid(p: p, px: px)
                tickerRow(p: p, px: px)
                    .padding(.top, 12)
                statCards(p: p)
                    .padding(.top, 14)
            }

            Rectangle().fill(p.rule).frame(height: 1)
                .padding(.top, 14)
            footer(p: p)
                .padding(.top, 10)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .frame(width: max(460, state.columnWidth))
        .fixedSize(horizontal: false, vertical: true)
        .versoPanel(p)
        .padding(.top, 64)
    }

    // MARK: Search

    @ViewBuilder
    private func panelSearchField(p: VersoPalette, px: CGFloat) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(p.muted)
            SearchFieldRepresentable(
                text: Binding(get: { state.panelQuery }, set: { state.updatePanelSearch(query: $0) }),
                palette: p,
                fontSize: 12.5,
                placeholder: "search words or dates — 2026-11, harbour, friday",
                autoFocus: true,
                onMove: { state.movePanelSelection($0) },
                onSubmit: { state.openPanelHit(at: state.panelSelection) },
                onCancel: {
                    if state.panelQuery.isEmpty { state.closeOverlays() } else { state.updatePanelSearch(query: "") }
                }
            )
            .frame(height: 18)
            if !state.panelQuery.isEmpty {
                Button {
                    state.updatePanelSearch(query: "")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(p.muted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.bg))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(p.rule, lineWidth: 1))
    }

    @ViewBuilder
    private func panelResults(p: VersoPalette, px: CGFloat) -> some View {
        if state.panelHits.isEmpty {
            Text("No matching entries")
                .font(VersoTypography.monoFont(size: 11.5))
                .foregroundStyle(p.muted)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(state.panelHits.count) \(state.panelHits.count == 1 ? "entry" : "entries")  ·  ↑↓ to choose, ↩ to open")
                    .font(VersoTypography.monoFont(size: 10))
                    .foregroundStyle(p.muted)
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(state.panelHits.enumerated()), id: \.offset) { idx, hit in
                                Button {
                                    state.openPanelHit(at: idx)
                                } label: {
                                    SearchHitRow(hit: hit, selected: idx == state.panelSelection, palette: p, px: px)
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                    }
                    .frame(height: min(360, CGFloat(state.panelHits.count) * 50 + 4))
                    .onChange(of: state.panelSelection) { _, i in proxy.scrollTo(i, anchor: .center) }
                }
            }
        }
    }

    // MARK: Grid

    @ViewBuilder
    private func monthGrid(p: VersoPalette, px: CGFloat) -> some View {
        let month = state.calendarMonth
        let sel = state.calendarSelected
        let today = VersoDayKey.today()
        let entriesByDay = Dictionary(grouping: state.entries.filter(\.hasAuthoredContent), by: \.dayKey)
        let offset = month.weekdayFromMonday
        let dayCount = month.daysInMonth
        let rows = (offset + dayCount + 6) / 7

        HStack {
            Text(month.monthYearTitle)
                .font(VersoTypography.monoFont(size: 13, weight: .semibold))
                .foregroundStyle(p.fg)
            Spacer()
            HStack(spacing: 2) {
                navButton("chevron.left", p: p) { state.moveCalendar(months: -1) }
                navButton("chevron.right", p: p) { state.moveCalendar(months: 1) }
                    .disabled(month >= today.firstOfMonth)
                    .opacity(month >= today.firstOfMonth ? 0.3 : 1.0)
            }
        }
        .padding(.bottom, 10)

        HStack(spacing: 0) {
            ForEach(Array(weekdays.enumerated()), id: \.offset) { _, w in
                Text(w)
                    .font(VersoTypography.monoFont(size: 10))
                    .foregroundStyle(p.muted)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.bottom, 6)

        VStack(spacing: 2) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { col in
                        calendarCell(
                            dayNum: row * 7 + col - offset + 1, dayCount: dayCount, month: month,
                            today: today, sel: sel, entriesByDay: entriesByDay, palette: p, px: px
                        )
                    }
                }
            }
        }
    }

    private func navButton(_ symbol: String, p: VersoPalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(p.muted)
                .frame(width: 24, height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(p.bg))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.rule, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: Ticker

    @ViewBuilder
    private func tickerRow(p: VersoPalette, px: CGFloat) -> some View {
        let preview = state.calendarPreview
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(preview.label)
                .font(VersoTypography.monoFont(size: 10, weight: .medium))
                .foregroundStyle(p.muted)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(p.bg))
                .overlay(Capsule().stroke(p.rule, lineWidth: 1))
                .fixedSize()
            if preview.text.isEmpty {
                Text("nothing written")
                    .font(VersoTypography.proseFont(size: 13, italic: true))
                    .foregroundStyle(p.muted)
                Spacer(minLength: 0)
            } else {
                TickerText(text: preview.text, font: VersoTypography.proseNSFont(size: 13.5), color: p.fg)
                    .frame(height: 20)
                    .id(preview.text)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { state.goTo(state.calendarSelected) }
    }

    // MARK: Stats

    @ViewBuilder
    private func statCards(p: VersoPalette) -> some View {
        let stats = VersoJournalStats.compute(entries: state.entries, month: state.calendarMonth, today: .today())
        HStack(spacing: 8) {
            StatCard(
                title: state.calendarMonth.monthName.lowercased(),
                value: "\(stats.monthDays)", unit: stats.monthDays == 1 ? "day" : "days",
                detail: "\(VersoJournalStats.thousands(stats.monthWords)) words · \(VersoJournalStats.thousands(stats.monthChars)) chars",
                palette: p
            )
            StatCard(
                title: "all time",
                value: "\(stats.totalDays)", unit: stats.totalDays == 1 ? "day" : "days",
                detail: "\(VersoJournalStats.thousands(stats.totalWords)) words · \(VersoJournalStats.thousands(stats.totalChars)) chars",
                palette: p
            )
            StatCard(
                title: "streak",
                value: "\(stats.currentStreak)", unit: stats.currentStreak == 1 ? "day" : "days",
                detail: "longest \(stats.longestStreak)",
                palette: p
            )
        }
    }

    // MARK: Footer

    @ViewBuilder
    private func footer(p: VersoPalette) -> some View {
        HStack(spacing: 8) {
            FooterButton(symbol: "sun.max", title: "Today", key: "⌘T", palette: p) {
                state.goTo(.today())
            }
            FooterButton(symbol: "text.bubble", title: "Prompt me", key: "⇧⌘J", palette: p) {
                state.togglePromptPicker()
            }
            Spacer()
            FooterButton(symbol: "keyboard", title: "Shortcuts", key: "⌘/", palette: p) {
                state.toggleShortcuts()
            }
        }
    }

    @ViewBuilder
    private func calendarCell(
        dayNum: Int, dayCount: Int, month: VersoDayKey, today: VersoDayKey, sel: VersoDayKey,
        entriesByDay: [VersoDayKey: [VersoEntry]], palette p: VersoPalette, px: CGFloat
    ) -> some View {
        if dayNum >= 1 && dayNum <= dayCount {
            let d = VersoDayKey(year: month.year, month: month.month, day: dayNum)
            let isWritten = entriesByDay[d] != nil
            let isToday = d == today
            let isSelected = d == sel
            let isFuture = d > today

            Button {
                if !isFuture { state.goTo(d) }
            } label: {
                VStack(spacing: 1) {
                    Text("\(dayNum)")
                        .font(VersoTypography.monoFont(size: 12.5, weight: isWritten ? .bold : .regular))
                        .foregroundStyle(isWritten ? p.fg : p.muted)
                        .opacity(isWritten ? 1.0 : 0.6)
                    Circle()
                        .fill(isToday ? p.fg : Color.clear)
                        .frame(width: 3.5, height: 3.5)
                }
                .frame(maxWidth: .infinity, minHeight: 30, maxHeight: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? p.selection : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(isSelected ? p.fg.opacity(0.25) : Color.clear, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(isFuture)
        } else {
            Color.clear.frame(maxWidth: .infinity, minHeight: 30, maxHeight: 30)
        }
    }
}

struct StatCard: View {
    let title: String
    let value: String
    let unit: String
    let detail: String
    let palette: VersoPalette

    var body: some View {
        let p = palette
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased())
                .font(VersoTypography.monoFont(size: 9, weight: .medium))
                .tracking(1)
                .foregroundStyle(p.muted)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(VersoTypography.monoFont(size: 19, weight: .semibold))
                    .foregroundStyle(p.fg)
                Text(unit)
                    .font(VersoTypography.monoFont(size: 10.5))
                    .foregroundStyle(p.muted)
            }
            Text(detail)
                .font(VersoTypography.monoFont(size: 9.5))
                .foregroundStyle(p.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(p.bg))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(p.rule, lineWidth: 1))
    }
}

struct FooterButton: View {
    let symbol: String
    let title: String
    let key: String
    let palette: VersoPalette
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let p = palette
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(VersoTypography.monoFont(size: 11))
                Text(key)
                    .font(VersoTypography.monoFont(size: 10))
                    .foregroundStyle(p.muted.opacity(0.9))
            }
            .foregroundStyle(hover ? p.fg : p.fg.opacity(0.8))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hover ? p.rowSelected : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(p.rule, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// One line of text: static when it fits, a slow marquee when it does not.
struct TickerText: View {
    let text: String
    let font: NSFont
    let color: Color
    @State private var start = Date()

    var body: some View {
        GeometryReader { geo in
            let textWidth = ceil((text as NSString).size(withAttributes: [.font: font]).width)
            let fits = textWidth <= geo.size.width
            let gap: CGFloat = 48
            if fits || ProcessInfo.processInfo.environment["VERSO_SNAPSHOT"] != nil {
                Text(text)
                    .font(Font(font))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: geo.size.width, alignment: .leading)
                    .clipped()
                    .mask(fits ? AnyView(Rectangle()) : AnyView(fadeMask))
            } else {
                TimelineView(.animation) { ctx in
                    let speed: Double = 32 // points per second
                    let cycle = Double(textWidth + gap) / speed
                    let pause = 1.6
                    let t = ctx.date.timeIntervalSince(start).truncatingRemainder(dividingBy: cycle + pause)
                    let x = t < pause ? 0 : -CGFloat((t - pause) * speed)
                    HStack(spacing: gap) {
                        Text(text).fixedSize()
                        Text(text).fixedSize()
                    }
                    .font(Font(font))
                    .foregroundStyle(color)
                    .offset(x: x)
                    .frame(width: geo.size.width, alignment: .leading)
                    .clipped()
                    .mask(fadeMask)
                }
            }
        }
    }

    private var fadeMask: some View {
        LinearGradient(
            stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
            startPoint: .leading, endPoint: .trailing
        )
    }
}

struct SearchHitRow: View {
    let hit: VersoSearchHit
    let selected: Bool
    let palette: VersoPalette
    let px: CGFloat

    var body: some View {
        let p = palette
        let when = hit.dayKey.map { "\($0.shortDateTitle)  ·  \(hit.time)" } ?? "\(hit.date)  ·  \(hit.time)"
        VStack(alignment: .leading, spacing: 2) {
            Text(when)
                .font(VersoTypography.monoFont(size: max(10, px - 3)))
                .foregroundStyle(p.muted)
            Text(hit.snippet)
                .font(VersoTypography.proseFont(size: max(12, px - 1)))
                .foregroundStyle(p.fg)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(selected ? p.rowSelected : Color.clear)
        )
    }
}

extension View {
    /// Verso's floating panel: monochrome card, hairline border, soft shadow.
    func versoPanel(_ p: VersoPalette) -> some View {
        background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(p.panel)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(p.rule, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(p.isDark ? 0.45 : 0.12), radius: 18, y: 6)
        )
    }
}

// MARK: - Search Overlay (matches assets/screenshots/search.png)

struct SearchFieldRepresentable: NSViewRepresentable {
    @Binding var text: String
    var palette: VersoPalette
    var fontSize: CGFloat
    var placeholder: String = "search entries or dates (e.g. 2026-11)…"
    var autoFocus: Bool = true
    var onMove: (Int) -> Void
    var onSubmit: () -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let tf = NSTextField()
        tf.isBordered = false
        tf.isBezeled = false
        tf.drawsBackground = false
        tf.focusRingType = .none
        tf.usesSingleLineMode = true
        tf.lineBreakMode = .byTruncatingHead
        tf.delegate = context.coordinator
        style(tf)
        if autoFocus {
            DispatchQueue.main.async {
                tf.window?.makeFirstResponder(tf)
            }
        }
        return tf
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        style(nsView)
    }

    private func style(_ tf: NSTextField) {
        tf.font = VersoTypography.monoNSFont(size: fontSize)
        tf.textColor = palette.nsFg
        tf.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .font: VersoTypography.monoNSFont(size: fontSize),
                .foregroundColor: palette.nsMuted.withAlphaComponent(0.6),
            ]
        )
        if let ed = tf.currentEditor() as? NSTextView {
            ed.insertionPointColor = palette.nsAccent
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchFieldRepresentable
        init(_ parent: SearchFieldRepresentable) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let tf = obj.object as? NSTextField else { return }
            parent.text = tf.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.moveDown(_:)):
                parent.onMove(1)
                return true
            case #selector(NSResponder.moveUp(_:)):
                parent.onMove(-1)
                return true
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
                return true
            default:
                return false
            }
        }
    }
}

struct SearchOverlayView: View {
    @Bindable var state: AppState

    var body: some View {
        let p = state.palette
        let px = CGFloat(state.fontSize)

        VStack(alignment: .leading, spacing: 8) {
            SearchFieldRepresentable(
                text: Binding(
                    get: { state.searchQuery },
                    set: { state.updateSearch(query: $0) }
                ),
                palette: p,
                fontSize: px,
                onMove: { delta in
                    guard !state.searchHits.isEmpty else { return }
                    let next = min(max(0, state.searchSelectionIndex + delta), state.searchHits.count - 1)
                    state.searchSelectionIndex = next
                },
                onSubmit: {
                    state.openSearchHit(at: state.searchSelectionIndex)
                },
                onCancel: {
                    state.closeOverlays()
                }
            )
            .frame(height: px + 8)

            if !state.searchHits.isEmpty {
                Rectangle().fill(p.rule).frame(height: 1)

                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(state.searchHits.enumerated()), id: \.offset) { idx, hit in
                                Button {
                                    state.openSearchHit(at: idx)
                                } label: {
                                    SearchHitRow(hit: hit, selected: idx == state.searchSelectionIndex, palette: p, px: px)
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                    }
                    .frame(height: min(420, CGFloat(state.searchHits.count) * 48 + 4))
                    .onChange(of: state.searchSelectionIndex) { _, newIdx in
                        proxy.scrollTo(newIdx, anchor: .center)
                    }
                }
            } else if !state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("No matching entries")
                    .font(VersoTypography.monoFont(size: max(11, px - 2)))
                    .foregroundStyle(p.muted)
                    .padding(.vertical, 4)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: max(460, state.columnWidth))
        .versoPanel(p)
        .padding(.top, 64)
    }
}

// MARK: - Shortcuts Help Overlay (⌘/ and F1)

struct ShortcutsOverlayView: View {
    @Bindable var state: AppState

    static let rows: [(keys: String, action: String)] = [
        ("⌘↩", "finish this entry, start the next"),
        ("⌘B / ⌘I", "bold / italic"),
        ("⇧⌘X", "strikethrough"),
        ("⌘E", "code"),
        ("⌘1 / ⌘2 / ⌘0", "heading / subheading / body"),
        ("⌘'", "quote"),
        ("⇧⌘L", "bullet list"),
        ("⇧⌘D", "divider"),
        ("⇧⌘H", "keep this section private from agents"),
        ("⇧⌘J", "prompt me: a question from past entries"),
        ("⇧⌘P", "show only the last few characters"),
        ("⌥⌘[ / ⌥⌘]", "  fewer / more characters shown"),
        ("⌘O", "attach photos or videos (or paste, or drop)"),
        ("⇧⌘⌫", "remove the last attachment"),
        ("⌘[ / ⌘]", "previous / next written day"),
        ("⌘T", "today"),
        ("⇧⌘M", "calendar and totals"),
        ("⌘F", "search"),
        ("⇧⌘E", "export to markdown"),
        ("⌘= / ⌘−", "text size (⌥⌘0 reset)"),
        ("⌘D", "light / dark"),
        ("⌘L", "lock"),
        ("⇧⌘K", "change password"),
        ("⌘,", "settings"),
        ("⌘Z", "undo (also un-finishes a ⌘↩ just made)"),
        ("⌘/ or F1", "this list"),
    ]

    var body: some View {
        let p = state.palette
        let px = CGFloat(state.fontSize)

        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(Self.rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(row.keys)
                        .frame(width: 132, alignment: .leading)
                        .foregroundStyle(p.muted)
                    Text(row.action)
                        .foregroundStyle(p.fg)
                }
                .font(VersoTypography.monoFont(size: max(11, px - 1)))
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .versoPanel(p)
    }
}
