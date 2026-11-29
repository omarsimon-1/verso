import AppKit
import SwiftUI

/// Minimal monochrome password field with a single hairline bottom border matching Linux `src/ui.rs`.
struct MinimalSecureField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var palette: VersoPalette
    var fontSize: CGFloat
    var isFocused: Bool
    var onSubmit: () -> Void
    var onCancel: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSSecureTextField {
        let field = NSSecureTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = context.coordinator
        field.lineBreakMode = .byTruncatingHead
        field.usesSingleLineMode = true
        applyStyle(to: field)
        return field
    }

    func updateNSView(_ nsView: NSSecureTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        applyStyle(to: nsView)
        if isFocused, let win = nsView.window, win.firstResponder !== nsView.currentEditor() {
            DispatchQueue.main.async {
                win.makeFirstResponder(nsView)
            }
        }
    }

    private func applyStyle(to field: NSSecureTextField) {
        field.font = VersoTypography.monoNSFont(size: fontSize)
        field.textColor = palette.nsFg
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .font: VersoTypography.monoNSFont(size: fontSize),
                .foregroundColor: palette.nsMuted.withAlphaComponent(0.55),
            ]
        )
        if let editor = field.currentEditor() as? NSTextView {
            editor.insertionPointColor = palette.nsAccent
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: MinimalSecureField

        init(_ parent: MinimalSecureField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSSecureTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)), let onCancel = parent.onCancel {
                onCancel()
                return true
            }
            return false
        }
    }
}

struct LockView: View {
    @Bindable var state: AppState
    @State private var primary: String = ""
    @State private var confirm: String = ""
    @State private var activeField: Int = 0

    private var needsConfirm: Bool {
        state.pwMode == .create || state.pwMode == .changeNew
    }

    private var primaryPlaceholder: String {
        switch state.pwMode {
        case .unlock: return "password"
        case .create, .changeNew: return "new password"
        case .changeOld: return "current password"
        }
    }

    var body: some View {
        let p = state.palette
        let px = CGFloat(state.fontSize)

        ZStack {
            p.bg.ignoresSafeArea()

            VStack(spacing: 12) {
                if state.isDemo {
                    Text("demo journal")
                        .font(VersoTypography.monoFont(size: max(10, px - 3)))
                        .foregroundStyle(p.muted.opacity(0.7))
                        .padding(.bottom, 4)
                }

                VStack(spacing: 10) {
                    VStack(spacing: 4) {
                        MinimalSecureField(
                            text: $primary,
                            placeholder: primaryPlaceholder,
                            palette: p,
                            fontSize: px,
                            isFocused: activeField == 0,
                            onSubmit: handlePrimarySubmit,
                            onCancel: state.pwMode == .changeOld || state.pwMode == .changeNew
                                ? { state.cancelPasswordChange() } : nil
                        )
                        .frame(width: 240, height: px + 10)
                        Rectangle()
                            .fill(activeField == 0 ? p.accent : p.rule)
                            .frame(width: 240, height: 1)
                    }

                    if needsConfirm {
                        VStack(spacing: 4) {
                            MinimalSecureField(
                                text: $confirm,
                                placeholder: "repeat password",
                                palette: p,
                                fontSize: px,
                                isFocused: activeField == 1,
                                onSubmit: handleSubmit,
                                onCancel: state.pwMode == .changeNew
                                    ? { state.cancelPasswordChange() } : nil
                            )
                            .frame(width: 240, height: px + 10)
                            Rectangle()
                                .fill(activeField == 1 ? p.accent : p.rule)
                                .frame(width: 240, height: 1)
                        }
                    }
                }

                if !state.lockMessage.isEmpty {
                    Text(state.lockMessage)
                        .font(VersoTypography.monoFont(size: max(11, px - 2)))
                        .foregroundStyle(p.muted)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }

                if state.canOfferTouchIDUnlock {
                    Button {
                        state.unlockWithTouchID()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "touchid")
                                .font(.system(size: max(12, px - 1)))
                            Text("Unlock with \(TouchIDStore.biometryLabel)")
                                .font(VersoTypography.monoFont(size: max(11, px - 2)))
                        }
                        .foregroundStyle(p.muted)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 3)
                                .stroke(p.rule, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 10)
                }

                if state.pwMode == .changeOld || state.pwMode == .changeNew {
                    Button("cancel") {
                        state.cancelPasswordChange()
                    }
                    .buttonStyle(.plain)
                    .font(VersoTypography.monoFont(size: max(11, px - 2)))
                    .foregroundStyle(p.muted)
                    .underline()
                    .padding(.top, 6)
                }
            }
            .padding(32)
        }
        .onChange(of: state.pwMode) { _, _ in
            primary = ""
            confirm = ""
            activeField = 0
        }
        .onChange(of: state.lockMessage) { _, msg in
            if msg == "Wrong password" {
                primary = ""
                activeField = 0
            } else if msg == "Those don't match." {
                confirm = ""
                activeField = 1
            }
        }
    }

    private func handlePrimarySubmit() {
        guard !primary.isEmpty else { return }
        if needsConfirm {
            activeField = 1
        } else {
            handleSubmit()
        }
    }

    private func handleSubmit() {
        let p1 = primary
        let p2 = confirm
        state.submitPassword(primary: p1, confirm: p2)
    }
}
