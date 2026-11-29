import SwiftUI
import VersoCore

/// First-run walkthrough: shown once after a journal is created (`walkthrough-seen` in the
/// config dir), and any time from Help → Welcome to Verso….
struct WalkthroughView: View {
    @Bindable var state: AppState

    struct Card {
        let symbol: String
        let keys: [String]
        let title: String
        let body: String
    }

    static let cards: [Card] = [
        Card(
            symbol: "pencil.line", keys: [],
            title: "Every word here is yours",
            body: "Verso is a private, encrypted journal, and every word in it was typed by you. Text pasted or dropped from other apps is turned away; photos and videos are welcome, and lines you copy inside Verso paste back fine."
        ),
        Card(
            symbol: "text.alignleft", keys: ["⌘B", "⌘I", "⌘1", "⇧⌘L", "⇧⌘D"],
            title: "Just write",
            body: "No toolbar and no visible markup. Bold, italic, headings, lists and dividers come from the keyboard, and everything saves as you type. Backspace removes a divider whole; ⌘Z puts it back."
        ),
        Card(
            symbol: "return", keys: ["⌘↩", "⌘Z"],
            title: "Finish an entry",
            body: "⌘↩ closes this entry under a quiet hairline and starts the next one, stamped with the time. Pressed it by mistake? ⌘Z — or Backspace at the start — brings the entry back. Older entries stay as you wrote them."
        ),
        Card(
            symbol: "calendar", keys: ["≡", "⇧⌘M"],
            title: "Calendar and totals",
            body: "Click ≡ beside the date for the month, your streak and totals. The line under the calendar previews the selected day, and the search bar at the top finds words or dates."
        ),
        Card(
            symbol: "magnifyingglass", keys: ["⌘F"],
            title: "Find anything",
            body: "⌘F searches every entry by word or by date: try 2026-11, harbour, or friday. ↑ ↓ to choose, ↩ to open the day."
        ),
        Card(
            symbol: "eye.slash", keys: ["⇧⌘P", "⌥⌘[", "⌥⌘]"],
            title: "Privacy mode",
            body: "Writing on a plane or in a café? ⇧⌘P hides everything except the last few characters you typed. ⌥⌘[ and ⌥⌘] show fewer or more; ⇧⌘P again brings the page back."
        ),
        Card(
            symbol: "hand.raised", keys: ["⇧⌘H"],
            title: "Private sections",
            body: "⇧⌘H marks the section you are in as private. Agents, MCP and verso ask, summarize and read never see it, even while the journal is unlocked. Locking hides everything; privacy mode only hides the screen."
        ),
        Card(
            symbol: "text.bubble", keys: ["⇧⌘J"],
            title: "Prompt me",
            body: "Ask an agent you choose — Claude, Codex, Gemini or a local Ollama model — for one question drawn from your past entries: last time, a month ago, a year ago. It is marked as not yours, never counted, and private writing is never sent."
        ),
        Card(
            symbol: "photo.on.rectangle", keys: ["⌘O"],
            title: "Photos and videos",
            body: "⌘O attaches photos or videos to today's entry; you can paste or drop them too. They are encrypted with the rest of the journal. ⇧⌘⌫ removes the last one."
        ),
        Card(
            symbol: "lock", keys: ["⌘L", "⌘/"],
            title: "Locked when you leave",
            body: "⌘L locks. Verso also locks when you close the window, when the Mac sleeps or its screen locks, after a short while in the background, and when you have been idle. ⌘/ lists every shortcut."
        ),
    ]

    var body: some View {
        let p = state.palette
        let step = min(max(0, state.walkthroughStep), Self.cards.count - 1)
        let card = Self.cards[step]
        let last = step == Self.cards.count - 1

        ZStack {
            p.bg.opacity(0.72).ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Text("welcome to verso")
                        .font(VersoTypography.monoFont(size: 10, weight: .medium))
                        .tracking(1.2)
                        .foregroundStyle(p.muted)
                    Spacer()
                    Text("\(step + 1) / \(Self.cards.count)")
                        .font(VersoTypography.monoFont(size: 10))
                        .foregroundStyle(p.muted)
                }
                .padding(.bottom, 26)

                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(p.bg)
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(p.rule, lineWidth: 1))
                    Image(systemName: card.symbol)
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(p.fg)
                }
                .frame(width: 68, height: 68)
                .padding(.bottom, 20)

                Text(card.title)
                    .font(VersoTypography.proseFont(size: 24))
                    .foregroundStyle(p.fg)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 12)

                Text(card.body)
                    .font(VersoTypography.proseFont(size: 15))
                    .foregroundStyle(p.fg.opacity(0.78))
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 440)

                if !card.keys.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(card.keys, id: \.self) { k in
                            Text(k)
                                .font(VersoTypography.monoFont(size: 11.5, weight: .medium))
                                .foregroundStyle(p.fg)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.bg))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(p.rule, lineWidth: 1))
                                .shadow(color: .black.opacity(p.isDark ? 0.3 : 0.06), radius: 0, y: 1)
                        }
                    }
                    .padding(.top, 20)
                }

                Spacer(minLength: 24)

                HStack(spacing: 5) {
                    ForEach(0..<Self.cards.count, id: \.self) { i in
                        Capsule()
                            .fill(i == step ? p.fg : p.rule)
                            .frame(width: i == step ? 16 : 6, height: 6)
                    }
                }
                .animation(.easeInOut(duration: 0.18), value: step)
                .padding(.bottom, 20)

                HStack {
                    Button("Skip") { state.finishWalkthrough() }
                        .buttonStyle(.plain)
                        .font(VersoTypography.monoFont(size: 11.5))
                        .foregroundStyle(p.muted)
                        .opacity(last ? 0 : 1)
                    Spacer()
                    if step > 0 {
                        Button {
                            state.walkthroughStep = step - 1
                        } label: {
                            Text("Back")
                                .font(VersoTypography.monoFont(size: 12))
                                .foregroundStyle(p.fg)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 7)
                                .overlay(Capsule().strokeBorder(p.rule, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        if last { state.finishWalkthrough() } else { state.walkthroughStep = step + 1 }
                    } label: {
                        Text(last ? "Start writing" : "Next")
                            .font(VersoTypography.monoFont(size: 12, weight: .semibold))
                            .foregroundStyle(p.bg)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(p.fg))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 26)
            .padding(.bottom, 24)
            .frame(width: 580, height: 520)
            .versoPanel(p)
        }
    }
}
