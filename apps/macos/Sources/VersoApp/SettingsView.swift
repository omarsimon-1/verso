import SwiftUI
import VersoCore

enum SettingsSection: String, CaseIterable, Identifiable {
    case writing, assistance, privacy, agents, touchID, sync, backup, cli

    var id: String { rawValue }

    var title: String {
        switch self {
        case .writing: return "Writing & typography"
        case .assistance: return "Writing assistance"
        case .privacy: return "Privacy & locking"
        case .agents: return "Agents & private sections"
        case .touchID: return TouchIDStore.biometryLabel
        case .sync: return "Sync"
        case .backup: return "Backup"
        case .cli: return "Command line & vault"
        }
    }

    var symbol: String {
        switch self {
        case .writing: return "textformat"
        case .assistance: return "character.cursor.ibeam"
        case .privacy: return "eye.slash"
        case .agents: return "hand.raised"
        case .touchID: return "touchid"
        case .sync: return "arrow.triangle.2.circlepath"
        case .backup: return "externaldrive"
        case .cli: return "terminal"
        }
    }
}

/// Settings (⌘,): a sidebar of sections, each explained in plain language.
struct SettingsView: View {
    @Bindable var state: AppState
    @State var section: SettingsSection = .writing
    @State private var syncHostInput: String = ""
    @State private var ollamaModelInput: String = ""

    static let size = NSSize(width: 820, height: 620)

    var body: some View {
        let p = state.palette

        HStack(spacing: 0) {
            sidebar(p)
            Rectangle().fill(p.rule).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(section.title)
                        .font(VersoTypography.proseFont(size: 22))
                        .foregroundStyle(p.fg)
                    content(p)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(p.bg)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(p.bg)
        .preferredColorScheme(state.isDark ? .dark : .light)
        .onAppear {
            syncHostInput = state.syncHost
            ollamaModelInput = state.promptOllamaModel
        }
    }

    // MARK: Sidebar

    private func sidebar(_ p: VersoPalette) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("settings")
                .font(VersoTypography.monoFont(size: 10, weight: .medium))
                .tracking(1.2)
                .foregroundStyle(p.muted)
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            ForEach(SettingsSection.allCases) { s in
                Button {
                    section = s
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: s.symbol)
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 18)
                        Text(s.title)
                            .font(VersoTypography.monoFont(size: 11.5, weight: section == s ? .semibold : .regular))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(section == s ? p.fg : p.fg.opacity(0.72))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(section == s ? p.rowSelected : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            if state.isDemo {
                Text("demo journal · settings stay in demo-config")
                    .font(VersoTypography.monoFont(size: 9.5))
                    .foregroundStyle(p.muted)
                    .padding(.horizontal, 10)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 34)
        .padding(.bottom, 16)
        .padding(.horizontal, 10)
        .frame(width: 262)
        .background(p.panel)
    }

    // MARK: Sections

    @ViewBuilder
    private func content(_ p: VersoPalette) -> some View {
        switch section {
        case .writing: writing(p)
        case .assistance: assistance(p)
        case .privacy: privacy(p)
        case .agents: agents(p)
        case .touchID: touchID(p)
        case .sync: sync(p)
        case .backup: backup(p)
        case .cli: cli(p)
        }
    }

    @ViewBuilder
    private func writing(_ p: VersoPalette) -> some View {
        explain("Entries are set in Georgia (or the bundled Gelasio) on a quiet monochrome page; dates, labels and shortcuts are monospace. Light and dark follow your Mac unless you switch with ⌘D.", p)
        group(p) {
            row("Text size", "⌘= larger, ⌘− smaller, ⌥⌘0 resets", p) {
                stepper(value: "\(state.fontSize) pt", p: p, minus: { state.adjustFontSize(delta: -1) }, plus: { state.adjustFontSize(delta: 1) })
                smallButton("Reset", p) { state.resetFontSize() }
            }
            divider(p)
            row("Appearance", state.followsSystemAppearance ? "following the system" : "chosen with ⌘D", p) {
                smallButton(state.isDark ? "Switch to Light" : "Switch to Dark", p) { state.toggleDarkMode() }
            }
            divider(p)
            row("Menu bar icon", "a small V_ for New Entry and Lock", p) {
                toggle(Binding(get: { state.menuBarExtraEnabled }, set: { state.setMenuBarExtraEnabled($0) }))
            }
        }
        heading("Every word in Verso was typed by you", p)
        explain("Verso only takes text you type. Pasting, dropping or using a Service to insert text from another app is turned away, so nothing in your journal was copied in from somewhere else. Photos and videos still paste and drop as usual, and text you copy inside Verso (from today or an old entry) pastes back fine. Copying out of Verso to quote a line elsewhere works normally.", p)
        explain("Things that would type for you are off for good: text replacements, completions, inline predictions and Writing Tools. Agent questions from Prompt me are inserted by Verso, clearly marked as not yours, and never count as your writing.", p)
    }

    @ViewBuilder
    private func assistance(_ p: VersoPalette) -> some View {
        explain("All off by default, so the page shows exactly what you typed. Each switch applies to the entry you are writing now; finished entries are read-only and are never underlined.", p)
        let wa = state.writingAssistance
        group(p) {
            row("Check spelling while typing", "red underlines for words macOS doesn't know", p) {
                toggle(Binding(get: { wa.spellCheck }, set: { v in var w = wa; w.spellCheck = v; state.setWritingAssistance(w) }))
            }
            divider(p)
            row("Correct spelling automatically", "macOS fixes likely typos as you go", p) {
                toggle(Binding(get: { wa.autocorrect }, set: { v in var w = wa; w.autocorrect = v; state.setWritingAssistance(w) }))
            }
            divider(p)
            row("Capitalize new sentences", "the first letter after . ! ? or a new line", p) {
                toggle(Binding(get: { wa.capitalizeSentences }, set: { v in var w = wa; w.capitalizeSentences = v; state.setWritingAssistance(w) }))
            }
            divider(p)
            row("Capitalize “I”", "i → I as a word, including i'm and i'd", p) {
                toggle(Binding(get: { wa.capitalizeI }, set: { v in var w = wa; w.capitalizeI = v; state.setWritingAssistance(w) }))
            }
        }
        explain("macOS bundles capitalisation into its own autocorrect, so Verso does both capitalisations itself — they work whether or not autocorrect is on, and only when you turn them on here. These are your choices about your own typing, so they don't break the typed-by-you rule.", p)
    }

    @ViewBuilder
    private func privacy(_ p: VersoPalette) -> some View {
        heading("Privacy mode  ⇧⌘P", p)
        explain("For writing on a plane or in a café: everything on the page is hidden except the last few characters you typed, shown as a single moving line. ⌥⌘[ shows fewer, ⌥⌘] more; ⇧⌘P again brings the page back. It only hides the screen — the journal stays unlocked.", p)
        group(p) {
            row("Characters shown", "1–80, remembered between sessions", p) {
                stepper(value: "\(state.savedVeilChars)", p: p, minus: { state.setSavedVeilChars(state.savedVeilChars - 1) }, plus: { state.setSavedVeilChars(state.savedVeilChars + 1) })
            }
        }
        heading("When Verso locks", p)
        explain("Locking forgets every decrypted entry, closes the agent socket, deletes decrypted media and shows the password screen. Closing the window never leaves the journal readable: reopening from the Dock, the menu bar or a new window always asks for the password (or Touch ID).", p)
        group(p) {
            lockFact("Window closed", "⌘W, the close button, or the last window going away", p)
            divider(p)
            lockFact("Mac sleeps, screen locks, screen saver", "and fast user switching — always on", p)
            divider(p)
            lockFact("In the background", "\(Int(state.hideGraceSeconds)) s after you hide Verso or switch to another app", p)
            divider(p)
            row("When idle", "no typing or clicking for a while", p) {
                Picker("", selection: Binding(get: { state.idleMinutes }, set: { state.setIdleMinutes($0) })) {
                    ForEach(AppState.idleChoices, id: \.self) { m in
                        Text(m == 0 ? "never" : "after \(m) min").tag(m)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 130)
            }
        }
        explain("Only the idle timer can be turned off. Window close, sleep, screen lock and user switching always lock.", p)
    }

    @ViewBuilder
    private func agents(_ p: VersoPalette) -> some View {
        explain("While Verso is unlocked, coding agents can read your journal through the verso command (search, read, ask, summarize) and its MCP server. They only ever see what is not private.", p)
        heading("Private sections  ⇧⌘H", p)
        explain("⇧⌘H marks the section under the cursor — the stretch between two dividers — as private. Private sections and entries are never handed to agents, MCP, verso ask/summarize/read, or Prompt me, even while unlocked. That is different from locking (nobody can read anything) and from privacy mode (only the screen is hidden).", p)
        heading("Prompt me  ⇧⌘J", p)
        explain("Writes one question into today's page, drawn from past entries you choose — your last entry, the last two weeks, a month ago, a year ago, or a custom range. Only non-private text is sent, on the agent's standard input (never its command line). The question is marked as not yours, isn't counted in words or streaks, and is never sent back to an agent later.", p)
        group(p) {
            ForEach(Array(VersoPromptBackend.allCases.enumerated()), id: \.offset) { idx, b in
                if idx > 0 { divider(p) }
                backendRow(b, p: p)
            }
        }
        if state.promptBackend == .ollama {
            group(p) {
                row("Ollama model", "blank uses the first model Ollama lists", p) {
                    TextField("llama3.2", text: $ollamaModelInput)
                        .textFieldStyle(.plain)
                        .font(VersoTypography.monoFont(size: 11.5))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(width: 160)
                        .background(RoundedRectangle(cornerRadius: 6).fill(p.bg))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.rule, lineWidth: 1))
                        .onSubmit { state.setPromptOllamaModel(ollamaModelInput) }
                        .onChange(of: ollamaModelInput) { _, v in state.setPromptOllamaModel(v) }
                }
            }
        }
    }

    private func backendRow(_ b: VersoPromptBackend, p: VersoPalette) -> some View {
        let selected = state.promptBackend == b
        let installed = b == .ollama ? nil : state.backendExecutable(b)
        let status: String = b == .ollama ? "local · 127.0.0.1:11434" : (installed == nil ? "not installed" : "found")
        return Button {
            state.setPromptBackend(b)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    Circle().stroke(selected ? p.fg : p.muted.opacity(0.6), lineWidth: 1.2)
                    if selected { Circle().fill(p.fg).padding(3.5) }
                }
                .frame(width: 14, height: 14)
                .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(b.title)
                            .font(VersoTypography.monoFont(size: 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(p.fg)
                        Spacer()
                        Text(status)
                            .font(VersoTypography.monoFont(size: 10))
                            .foregroundStyle(installed == nil && b != .ollama ? p.fg : p.muted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .overlay(Capsule().strokeBorder(p.rule, lineWidth: 1))
                    }
                    Text(b.detail)
                        .font(VersoTypography.monoFont(size: 10.5))
                        .foregroundStyle(p.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func touchID(_ p: VersoPalette) -> some View {
        explain("Opt-in. When on, your password is kept in your login Keychain and only released after \(TouchIDStore.biometryLabel). That is the trade-off: anyone who can unlock your Mac account and pass \(TouchIDStore.biometryLabel) can open the journal. Changing your password clears it, and your password always works.", p)
        group(p) {
            row("Unlock with \(TouchIDStore.biometryLabel)", TouchIDStore.isBiometryAvailable ? "unlock with your password once first" : "not available on this Mac", p) {
                toggle(Binding(get: { state.touchIDEnabled }, set: { state.setTouchIDEnabled($0) }))
                    .disabled(!state.isUnlocked || !TouchIDStore.isBiometryAvailable)
            }
        }
    }

    @ViewBuilder
    private func sync(_ p: VersoPalette) -> some View {
        explain("Two-way sync with another machine over SSH or your tailnet. Only encrypted files travel (rsync --update), nothing is ever deleted, and Verso refuses to mix two different journals. It runs when you unlock and when you lock, or now with Sync Now.", p)
        group(p) {
            HStack(spacing: 8) {
                TextField("user@host or tailnet host", text: $syncHostInput)
                    .textFieldStyle(.plain)
                    .font(VersoTypography.monoFont(size: 12))
                    .foregroundStyle(p.fg)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(p.bg))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.rule, lineWidth: 1))
                    .onSubmit { state.updateSyncHost(syncHostInput) }
                    .onChange(of: syncHostInput) { _, val in
                        if val != state.syncHost { state.updateSyncHost(val) }
                    }
                smallButton(state.isSyncing ? "Syncing…" : "Sync Now", p) {
                    state.updateSyncHost(syncHostInput)
                    state.syncNow()
                }
                .disabled(state.isSyncing || syncHostInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if !state.syncStatus.isEmpty {
                status(state.syncStatus, p)
            }
        }
    }

    @ViewBuilder
    private func backup(_ p: VersoPalette) -> some View {
        explain("Copies the encrypted vault into a folder you choose — an external drive or a synced folder. It is incremental, never deletes, stays encrypted, and runs every time the journal locks, or now with Back Up Now.", p)
        group(p) {
            HStack(spacing: 8) {
                Text(state.backupDir.isEmpty ? "No folder chosen" : state.backupDir)
                    .font(VersoTypography.monoFont(size: 11.5))
                    .foregroundStyle(state.backupDir.isEmpty ? p.muted : p.fg)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                smallButton("Choose…", p) {
                    VersoFileDialogs.pickFolder(title: "Choose Encrypted Backup Folder", prompt: "Select") { url in
                        state.updateBackupDir(url.path)
                    }
                }
                if !state.backupDir.isEmpty {
                    smallButton("Back Up Now", p) { state.backupNow() }
                    smallButton("Off", p) {
                        state.updateBackupDir("")
                        state.backupStatus = "Backup turned off"
                    }
                }
            }
            if !state.backupStatus.isEmpty {
                status(state.backupStatus, p)
            }
        }
    }

    @ViewBuilder
    private func cli(_ p: VersoPalette) -> some View {
        explain("The verso command lets you and your agents search, read, export, ask and summarize from a terminal while the app is unlocked (private writing is always left out). It also runs sync and backup on its own.", p)
        group(p) {
            pathRow("Vault", state.vaultDir.path, p)
            divider(p)
            pathRow("Socket", VersoPaths.socketPath().path, p)
            divider(p)
            HStack(spacing: 10) {
                smallButton("Install Command-Line Tool", p) { state.installCommandLineTool() }
                Text(state.cliInstallStatus.isEmpty ? "links ~/.local/bin/verso" : state.cliInstallStatus)
                    .font(VersoTypography.monoFont(size: 10.5))
                    .foregroundStyle(p.muted)
                    .lineLimit(2)
            }
        }
    }

    // MARK: Building blocks

    private func explain(_ text: String, _ p: VersoPalette) -> some View {
        Text(text)
            .font(VersoTypography.proseFont(size: 13.5))
            .foregroundStyle(p.fg.opacity(0.72))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func heading(_ text: String, _ p: VersoPalette) -> some View {
        Text(text.uppercased())
            .font(VersoTypography.monoFont(size: 10, weight: .semibold))
            .tracking(1)
            .foregroundStyle(p.muted)
            .padding(.top, 6)
    }

    private func group<Content: View>(_ p: VersoPalette, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(p.panel))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(p.rule, lineWidth: 1))
    }

    private func row<Trailing: View>(_ title: String, _ detail: String, _ p: VersoPalette, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(VersoTypography.monoFont(size: 12))
                    .foregroundStyle(p.fg)
                Text(detail)
                    .font(VersoTypography.monoFont(size: 10.5))
                    .foregroundStyle(p.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            trailing()
        }
    }

    private func lockFact(_ title: String, _ detail: String, _ p: VersoPalette) -> some View {
        row(title, detail, p) {
            Image(systemName: "lock.fill")
                .font(.system(size: 10))
                .foregroundStyle(p.muted)
        }
    }

    private func divider(_ p: VersoPalette) -> some View {
        Rectangle().fill(p.rule).frame(height: 1)
    }

    private func toggle(_ binding: Binding<Bool>) -> some View {
        Toggle("", isOn: binding)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(state.palette.fg.opacity(0.75))
    }

    private func stepper(value: String, p: VersoPalette, minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button(action: minus) { Image(systemName: "minus").frame(width: 26, height: 22) }
                .buttonStyle(.plain)
            Rectangle().fill(p.rule).frame(width: 1, height: 22)
            Text(value)
                .font(VersoTypography.monoFont(size: 11.5))
                .frame(width: 54)
            Rectangle().fill(p.rule).frame(width: 1, height: 22)
            Button(action: plus) { Image(systemName: "plus").frame(width: 26, height: 22) }
                .buttonStyle(.plain)
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(p.fg)
        .background(RoundedRectangle(cornerRadius: 6).fill(p.bg))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.rule, lineWidth: 1))
    }

    private func pathRow(_ label: String, _ path: String, _ p: VersoPalette) -> some View {
        HStack {
            Text(label)
                .font(VersoTypography.monoFont(size: 11))
                .foregroundStyle(p.muted)
                .frame(width: 60, alignment: .leading)
            Text(path)
                .font(VersoTypography.monoFont(size: 11))
                .foregroundStyle(p.fg)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private func status(_ text: String, _ p: VersoPalette) -> some View {
        Text(text)
            .font(VersoTypography.monoFont(size: 10.5))
            .foregroundStyle(p.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func smallButton(_ title: String, _ p: VersoPalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(VersoTypography.monoFont(size: 11))
                .foregroundStyle(p.fg)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(p.bg))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.rule, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
