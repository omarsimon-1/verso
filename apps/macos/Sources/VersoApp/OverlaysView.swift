import AppKit
import SwiftUI
import VersoCore

// MARK: - Calendar & Totals Overlay (matches assets/screenshots/calendar.png)

struct CalendarOverlayView: View {
    @Bindable var state: AppState

    private let weekdays = ["M", "T", "W", "T", "F", "S", "S"]

    var body: some View {
        let p = state.palette
        let px = CGFloat(state.fontSize)
        let month = state.calendarMonth
        let sel = state.calendarSelected
        let today = VersoDayKey.today()
        let entriesByDay = Dictionary(grouping: state.entries, by: \.dayKey)
        let stats = VersoJournalStats.compute(entries: state.entries, month: month, today: today)
        let offset = month.weekdayFromMonday
        let dayCount = month.daysInMonth
        let totalCells = offset + dayCount
        let rows = (totalCells + 6) / 7

        let preview: String = {
            guard let es = entriesByDay[sel], !es.isEmpty else { return "" }
            let joined = es.map { VersoText.plain($0.text) }.joined(separator: " ")
            let compact = joined.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            return String(compact.prefix(160))
        }()

        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(month.monthYearTitle)
                    .font(VersoTypography.monoFont(size: max(11, px - 2)))
                    .foregroundStyle(p.muted)
                Spacer()
                HStack(spacing: 8) {
                    Button("‹") { state.moveCalendar(months: -1) }
                        .buttonStyle(.plain)
                        .font(VersoTypography.monoFont(size: px))
                        .foregroundStyle(p.muted)
                    Button("›") { state.moveCalendar(months: 1) }
                        .buttonStyle(.plain)
                        .font(VersoTypography.monoFont(size: px))
                        .foregroundStyle(p.muted)
                        .disabled(month >= today.firstOfMonth)
                        .opacity(month >= today.firstOfMonth ? 0.3 : 1.0)
                }
            }
            .padding(.bottom, 10)

            // Weekday headers
            HStack(spacing: 0) {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { _, w in
                    Text(w)
                        .font(VersoTypography.monoFont(size: max(10, px - 3)))
                        .foregroundStyle(p.muted)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 6)

            // Day grid
            VStack(spacing: 2) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { col in
                            calendarCell(
                                dayNum: row * 7 + col - offset + 1,
                                dayCount: dayCount,
                                month: month,
                                today: today,
                                sel: sel,
                                entriesByDay: entriesByDay,
                                palette: p,
                                px: px
                            )
                        }
                    }
                }
            }

            Button("shortcuts") {
                state.toggleShortcuts()
            }
            .buttonStyle(.plain)
            .font(VersoTypography.monoFont(size: max(11, px - 2)))
            .foregroundStyle(p.muted)
            .underline()
            .padding(.top, 10)

            if !preview.isEmpty {
                Text(preview)
                    .font(VersoTypography.proseFont(size: max(12, px - 1)))
                    .foregroundStyle(p.fg)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.top, 10)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("\(month.monthName) · \(stats.monthDays) days · \(VersoJournalStats.thousands(stats.monthWords)) words · \(VersoJournalStats.thousands(stats.monthChars)) characters")
                Text("all time · \(stats.totalDays) days · \(VersoJournalStats.thousands(stats.totalWords)) words · \(VersoJournalStats.thousands(stats.totalChars)) characters")
                Text("streak \(stats.currentStreak) · longest \(stats.longestStreak)")
            }
            .font(VersoTypography.monoFont(size: max(10, px - 2)))
            .foregroundStyle(p.muted)
            .padding(.top, 10)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(width: max(440, state.columnWidth))
        .fixedSize(horizontal: false, vertical: true)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(p.panel)
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(p.rule, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(p.isDark ? 0.45 : 0.12), radius: 16, y: 6)
        )
        .padding(.top, 64)
    }

    @ViewBuilder
    private func calendarCell(
        dayNum: Int,
        dayCount: Int,
        month: VersoDayKey,
        today: VersoDayKey,
        sel: VersoDayKey,
        entriesByDay: [VersoDayKey: [VersoEntry]],
        palette p: VersoPalette,
        px: CGFloat
    ) -> some View {
        if dayNum >= 1 && dayNum <= dayCount {
            let d = VersoDayKey(year: month.year, month: month.month, day: dayNum)
            let isWritten = entriesByDay[d] != nil
            let isToday = d == today
            let isSelected = d == sel
            let isFuture = d > today

            Button {
                if !isFuture {
                    state.goTo(d)
                }
            } label: {
                Text("\(dayNum)")
                    .font(VersoTypography.monoFont(
                        size: max(11, px - 1),
                        weight: isWritten ? .bold : .regular
                    ))
                    .underline(isToday)
                    .foregroundStyle(isWritten ? p.fg : p.muted)
                    .opacity(isWritten ? 1.0 : 0.55)
                    .frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 3)
                            .fill(isSelected ? p.selection : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .disabled(isFuture)
        } else {
            Color.clear
                .frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26)
        }
    }
}

// MARK: - Search Overlay (matches assets/screenshots/search.png)

struct SearchFieldRepresentable: NSViewRepresentable {
    @Binding var text: String
    var palette: VersoPalette
    var fontSize: CGFloat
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
        DispatchQueue.main.async {
            tf.window?.makeFirstResponder(tf)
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
            string: "search entries or dates (e.g. 2026-11)…",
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
                                let selected = idx == state.searchSelectionIndex
                                let when = hit.dayKey.map { "\($0.shortDateTitle)  ·  \(hit.time)" } ?? "\(hit.date)  ·  \(hit.time)"

                                Button {
                                    state.openSearchHit(at: idx)
                                } label: {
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
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(selected ? p.rowSelected : Color.clear)
                                    )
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
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(p.panel)
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(p.rule, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(p.isDark ? 0.45 : 0.12), radius: 16, y: 6)
        )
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
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(p.panel)
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(p.rule, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(p.isDark ? 0.45 : 0.12), radius: 16, y: 6)
        )
    }
}
