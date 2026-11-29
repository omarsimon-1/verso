import SwiftUI
import VersoCore

/// "Prompt me" (⇧⌘J): choose which past entries the question should come from.
struct PromptPickerView: View {
    @Bindable var state: AppState

    private enum Choice: Hashable {
        case preset(VersoPromptSource)
        case custom
    }

    var body: some View {
        let p = state.palette
        let problem = state.backendProblem(state.promptBackend)
        let chosen = state.resolvedPromptSource
        let material = state.promptMaterial(for: chosen)

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("prompt me")
                    .font(VersoTypography.monoFont(size: 13, weight: .semibold))
                    .foregroundStyle(p.fg)
                Spacer()
                Text("⇧⌘J")
                    .font(VersoTypography.monoFont(size: 10))
                    .foregroundStyle(p.muted)
            }
            Text("One question drawn from your own past writing, to answer in your own words.")
                .font(VersoTypography.proseFont(size: 13.5, italic: true))
                .foregroundStyle(p.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
                .padding(.bottom, 14)

            Text("ASK ABOUT")
                .font(VersoTypography.monoFont(size: 9, weight: .medium))
                .tracking(1.1)
                .foregroundStyle(p.muted)
                .padding(.bottom, 6)

            VStack(spacing: 0) {
                ForEach(Array(VersoPromptSource.presets.enumerated()), id: \.offset) { idx, src in
                    if idx > 0 { Rectangle().fill(p.rule).frame(height: 1).padding(.leading, 34) }
                    sourceRow(src, title: src.title, hint: hint(src), selected: !isCustom && state.promptSource == src, p: p) {
                        state.promptSource = src
                    }
                }
                Rectangle().fill(p.rule).frame(height: 1).padding(.leading, 34)
                sourceRow(.custom(from: state.promptCustomFrom, to: state.promptCustomTo), title: "Custom range", hint: "pick the days", selected: isCustom, p: p) {
                    state.promptSource = .custom(from: state.promptCustomFrom, to: state.promptCustomTo)
                }
                if isCustom {
                    HStack(spacing: 10) {
                        dateField("from", day: $state.promptCustomFrom, p: p)
                        dateField("to", day: $state.promptCustomTo, p: p)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 34)
                    .padding(.trailing, 10)
                    .padding(.bottom, 10)
                }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(p.bg))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(p.rule, lineWidth: 1))

            HStack(spacing: 6) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 11))
                Text("\(material.summary) · private entries and sections are never sent")
                    .font(VersoTypography.monoFont(size: 10.5))
                    .lineLimit(2)
            }
            .foregroundStyle(p.muted)
            .padding(.top, 10)

            HStack(spacing: 6) {
                Image(systemName: problem == nil ? "cpu" : "exclamationmark.triangle")
                    .font(.system(size: 11))
                Text(problem ?? "via \(state.promptBackend.title) · change in Settings → Agents")
                    .font(VersoTypography.monoFont(size: 10.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(problem == nil ? p.muted : p.fg)
            .padding(.top, 4)

            if !state.promptStatus.isEmpty {
                Text(state.promptStatus)
                    .font(VersoTypography.monoFont(size: 11))
                    .foregroundStyle(p.fg)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }

            HStack {
                Spacer()
                Button {
                    state.closeOverlays()
                } label: {
                    Text("Cancel")
                        .font(VersoTypography.monoFont(size: 12))
                        .foregroundStyle(p.fg)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .overlay(Capsule().strokeBorder(p.rule, lineWidth: 1))
                }
                .buttonStyle(.plain)
                Button {
                    Task { await state.runPrompt() }
                } label: {
                    HStack(spacing: 6) {
                        if state.isPrompting {
                            ProgressView().controlSize(.mini)
                        }
                        Text(state.isPrompting ? "Asking…" : "Ask  ↩")
                            .font(VersoTypography.monoFont(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(p.bg)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(p.fg))
                    .opacity(material.isEmpty || problem != nil ? 0.4 : 1)
                }
                .buttonStyle(.plain)
                .disabled(state.isPrompting || problem != nil)
            }
            .padding(.top, 14)
        }
        .padding(18)
        .frame(width: 460)
        .versoPanel(p)
        .padding(.top, 64)
    }

    private var isCustom: Bool {
        if case .custom = state.promptSource { return true }
        return false
    }

    private func hint(_ src: VersoPromptSource) -> String {
        let m = state.promptMaterial(for: src)
        if m.isEmpty { return m.withheldEntries + m.withheldSections > 0 ? "only private" : "nothing yet" }
        if let first = m.days.first, let last = m.days.last {
            return first == last ? first.shortDateTitle.lowercased() : "\(m.days.count) days"
        }
        return m.summary
    }

    private func sourceRow(_ src: VersoPromptSource, title: String, hint: String, selected: Bool, p: VersoPalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(selected ? p.fg : p.muted.opacity(0.6), lineWidth: 1.2)
                    if selected { Circle().fill(p.fg).padding(3.5) }
                }
                .frame(width: 14, height: 14)
                Text(title)
                    .font(VersoTypography.monoFont(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(p.fg)
                Spacer()
                Text(hint)
                    .font(VersoTypography.monoFont(size: 10.5))
                    .foregroundStyle(p.muted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func dateField(_ label: String, day: Binding<VersoDayKey>, p: VersoPalette) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(VersoTypography.monoFont(size: 10.5))
                .foregroundStyle(p.muted)
            DatePicker(
                "",
                selection: Binding(
                    get: { day.wrappedValue.localDate },
                    set: {
                        day.wrappedValue = VersoDayKey(date: $0)
                        state.promptSource = .custom(from: state.promptCustomFrom, to: state.promptCustomTo)
                    }
                ),
                in: ...Date(),
                displayedComponents: .date
            )
            .labelsHidden()
            .datePickerStyle(.field)
            .font(VersoTypography.monoFont(size: 11))
        }
    }
}
