import SwiftUI
import VersoCore

struct SettingsView: View {
    @Bindable var state: AppState
    @State private var syncHostInput: String = ""

    var body: some View {
        let p = state.palette

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("Writing & Privacy", palette: p)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Text size")
                            .font(VersoTypography.monoFont(size: 12))
                            .foregroundStyle(p.fg)
                        Spacer()
                        HStack(spacing: 8) {
                            smallButton("−", palette: p) { state.adjustFontSize(delta: -1) }
                            Text("\(state.fontSize) pt")
                                .font(VersoTypography.monoFont(size: 12))
                                .foregroundStyle(p.fg)
                                .frame(width: 48, alignment: .center)
                            smallButton("+", palette: p) { state.adjustFontSize(delta: 1) }
                            smallButton("Reset", palette: p) { state.resetFontSize() }
                        }
                    }

                    HStack {
                        Text("Privacy mode characters")
                            .font(VersoTypography.monoFont(size: 12))
                            .foregroundStyle(p.fg)
                        Spacer()
                        HStack(spacing: 8) {
                            smallButton("−", palette: p) { state.setSavedVeilChars(state.savedVeilChars - 1) }
                            Text("\(state.savedVeilChars)")
                                .font(VersoTypography.monoFont(size: 12))
                                .foregroundStyle(p.fg)
                                .frame(width: 36, alignment: .center)
                            smallButton("+", palette: p) { state.setSavedVeilChars(state.savedVeilChars + 1) }
                        }
                    }

                    HStack {
                        Text("Auto-lock")
                            .font(VersoTypography.monoFont(size: 12))
                            .foregroundStyle(p.fg)
                        Spacer()
                        Text(state.idleMinutes > 0
                             ? "\(state.idleMinutes) min idle · sleep · screen lock"
                             : "sleep · screen lock")
                            .font(VersoTypography.monoFont(size: 11))
                            .foregroundStyle(p.muted)
                    }

                    HStack {
                        Text("Show menu bar icon")
                            .font(VersoTypography.monoFont(size: 12))
                            .foregroundStyle(p.fg)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { state.menuBarExtraEnabled },
                            set: { state.setMenuBarExtraEnabled($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }
                }

                hairline(p)

                sectionHeader(TouchIDStore.biometryLabel, palette: p)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Unlock with \(TouchIDStore.biometryLabel)")
                            .font(VersoTypography.monoFont(size: 12))
                            .foregroundStyle(p.fg)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { state.touchIDEnabled },
                            set: { state.setTouchIDEnabled($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .disabled(!state.isUnlocked || !TouchIDStore.isBiometryAvailable)
                    }

                    Text(
                        TouchIDStore.isBiometryAvailable
                            ? "Opt-in. Biometrics gate access to a login Keychain item for this journal and are cleared if you change your password."
                            : "Biometric unlock is not available on this Mac."
                    )
                    .font(VersoTypography.monoFont(size: 11))
                    .foregroundStyle(p.muted)
                    .fixedSize(horizontal: false, vertical: true)
                }

                hairline(p)

                sectionHeader("Sync (SSH / Tailnet)", palette: p)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        TextField("user@host or tailnet host", text: $syncHostInput)
                            .textFieldStyle(.plain)
                            .font(VersoTypography.monoFont(size: 12))
                            .foregroundStyle(p.fg)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(p.panel)
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(p.rule, lineWidth: 1))
                            .onSubmit {
                                state.updateSyncHost(syncHostInput)
                            }
                            .onChange(of: syncHostInput) { _, val in
                                if val != state.syncHost {
                                    state.updateSyncHost(val)
                                }
                            }

                        smallButton(state.isSyncing ? "Syncing…" : "Sync Now", palette: p) {
                            state.updateSyncHost(syncHostInput)
                            state.syncNow()
                        }
                        .disabled(state.isSyncing || syncHostInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if !state.syncStatus.isEmpty {
                        Text(state.syncStatus)
                            .font(VersoTypography.monoFont(size: 11))
                            .foregroundStyle(p.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Only encrypted files travel via rsync --update; nothing is deleted. Runs automatically on unlock and lock.")
                        .font(VersoTypography.monoFont(size: 11))
                        .foregroundStyle(p.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                hairline(p)

                sectionHeader("Encrypted Backup", palette: p)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text(state.backupDir.isEmpty ? "Not configured" : state.backupDir)
                            .font(VersoTypography.monoFont(size: 11))
                            .foregroundStyle(state.backupDir.isEmpty ? p.muted : p.fg)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        smallButton("Choose…", palette: p) {
                            VersoFileDialogs.pickFolder(title: "Choose Encrypted Backup Folder", prompt: "Select") { url in
                                state.updateBackupDir(url.path)
                            }
                        }

                        if !state.backupDir.isEmpty {
                            smallButton("Back Up Now", palette: p) {
                                state.backupNow()
                            }
                            smallButton("Off", palette: p) {
                                state.updateBackupDir("")
                                state.backupStatus = "Backup turned off"
                            }
                        }
                    }

                    if !state.backupStatus.isEmpty {
                        Text(state.backupStatus)
                            .font(VersoTypography.monoFont(size: 11))
                            .foregroundStyle(p.muted)
                    }
                    Text("Copies encrypted vault files incrementally on every lock.")
                        .font(VersoTypography.monoFont(size: 11))
                        .foregroundStyle(p.muted)
                }

                hairline(p)

                sectionHeader("Command-Line Tool & Vault", palette: p)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Vault")
                            .font(VersoTypography.monoFont(size: 11))
                            .foregroundStyle(p.muted)
                            .frame(width: 60, alignment: .leading)
                        Text(state.vaultDir.path)
                            .font(VersoTypography.monoFont(size: 11))
                            .foregroundStyle(p.fg)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    HStack {
                        Text("Socket")
                            .font(VersoTypography.monoFont(size: 11))
                            .foregroundStyle(p.muted)
                            .frame(width: 60, alignment: .leading)
                        Text(VersoPaths.socketPath().path)
                            .font(VersoTypography.monoFont(size: 11))
                            .foregroundStyle(p.fg)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }

                    HStack(spacing: 10) {
                        smallButton("Install Command-Line Tool", palette: p) {
                            state.installCommandLineTool()
                        }
                        if !state.cliInstallStatus.isEmpty {
                            Text(state.cliInstallStatus)
                                .font(VersoTypography.monoFont(size: 11))
                                .foregroundStyle(p.muted)
                                .lineLimit(2)
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(20)
        }
        .frame(width: 520, height: 670)
        .background(p.bg)
        .preferredColorScheme(state.isDark ? .dark : .light)
        .onAppear {
            syncHostInput = state.syncHost
        }
    }

    private func sectionHeader(_ title: String, palette p: VersoPalette) -> some View {
        Text(title.uppercased())
            .font(VersoTypography.monoFont(size: 10, weight: .bold))
            .foregroundStyle(p.muted)
            .tracking(0.8)
    }

    private func hairline(_ p: VersoPalette) -> some View {
        Rectangle().fill(p.rule).frame(height: 1)
    }

    private func smallButton(_ title: String, palette p: VersoPalette, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(VersoTypography.monoFont(size: 11))
            .foregroundStyle(p.fg)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(p.panel)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(p.rule, lineWidth: 1))
    }
}
