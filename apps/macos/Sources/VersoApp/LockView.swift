import AppKit
import SwiftUI

/// Keeps the password fields of the lock screen reachable: a click anywhere, the screen
/// appearing, a wrong-password shake and the window becoming key all put the cursor in the
/// first empty field (or the active one), since those fields are all there is to type into.
@MainActor
final class LockFocusController {
    private struct Weak { weak var field: NSTextField? }
    private var fields: [Int: Weak] = [:]
    /// The field the user was last in.
    var active: Int = 0

    func register(_ field: NSTextField, index: Int) {
        fields[index] = Weak(field: field)
    }

    func unregister(index: Int) {
        fields[index] = nil
    }

    var registeredIndices: [Int] {
        fields.filter { $0.value.field != nil }.keys.sorted()
    }

    @discardableResult
    func focus(index: Int) -> Bool {
        guard let f = fields[index]?.field, let win = f.window else { return false }
        active = index
        if let editor = f.currentEditor(), win.firstResponder === editor { return true }
        return win.makeFirstResponder(f)
    }

    /// Click-anywhere: the first empty field, else the active one. Returns the focused index.
    @discardableResult
    func focusFirstEmpty() -> Int? {
        let order = registeredIndices
        let target = order.first { fields[$0]?.field?.stringValue.isEmpty == true }
            ?? (order.contains(active) ? active : order.first)
        guard let target, focus(index: target) else { return nil }
        return target
    }
}

/// A rounded, boxed secure field in Verso's monochrome chrome: monospace text, a quiet
/// placeholder and a clear (non-rainbow) focus outline drawn by `LockView`.
struct BoxedSecureField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var palette: VersoPalette
    var fontSize: CGFloat
    var index: Int
    var controller: LockFocusController
    var onFocusChange: (Bool) -> Void
    var onSubmit: () -> Void
    var onCancel: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> FocusingSecureField {
        let field = FocusingSecureField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = context.coordinator
        field.lineBreakMode = .byTruncatingHead
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.onFocus = { [weak coord = context.coordinator] on in coord?.parent.onFocusChange(on) }
        field.onKeyWindow = { [weak controller] in controller?.focusFirstEmpty() }
        controller.register(field, index: index)
        applyStyle(to: field)
        return field
    }

    func updateNSView(_ nsView: FocusingSecureField, context: Context) {
        context.coordinator.parent = self
        controller.register(nsView, index: index)
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        applyStyle(to: nsView)
    }

    static func dismantleNSView(_ nsView: FocusingSecureField, coordinator: Coordinator) {
        coordinator.parent.controller.unregister(index: coordinator.parent.index)
    }

    private func applyStyle(to field: NSSecureTextField) {
        field.font = VersoTypography.monoNSFont(size: fontSize)
        field.textColor = palette.nsFg
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .font: VersoTypography.monoNSFont(size: fontSize),
                .foregroundColor: palette.nsMuted.withAlphaComponent(0.7),
            ]
        )
        if let editor = field.currentEditor() as? NSTextView {
            editor.insertionPointColor = palette.nsAccent
        }
    }

    final class FocusingSecureField: NSSecureTextField {
        var onFocus: ((Bool) -> Void)?
        var onKeyWindow: (() -> Void)?
        private var keyObserver: NSObjectProtocol?

        override func becomeFirstResponder() -> Bool {
            let ok = super.becomeFirstResponder()
            if ok { onFocus?(true) }
            return ok
        }

        override func textDidEndEditing(_ notification: Notification) {
            super.textDidEndEditing(notification)
            onFocus?(false)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
            keyObserver = nil
            guard let window else { return }
            keyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.onKeyWindow?() }
            }
            DispatchQueue.main.async { [weak self] in self?.onKeyWindow?() }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: BoxedSecureField

        init(_ parent: BoxedSecureField) {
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
            if commandSelector == #selector(NSResponder.insertTab(_:)) || commandSelector == #selector(NSResponder.insertBacktab(_:)) {
                let next = parent.controller.registeredIndices.filter { $0 != parent.index }.first
                if let next { parent.controller.focus(index: next) }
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

/// Horizontal shake for a wrong password.
struct ShakeEffect: GeometryEffect {
    var travel: CGFloat = 7
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: travel * sin(animatableData * .pi * 4), y: 0))
    }
}

struct LockView: View {
    @Bindable var state: AppState
    @State private var primary: String = ""
    @State private var confirm: String = ""
    @State private var focused: Int? = nil
    @State private var shakes: CGFloat = 0
    @State private var focus = LockFocusController()

    private var needsConfirm: Bool {
        state.pwMode == .create || state.pwMode == .changeNew
    }

    private var isChanging: Bool {
        state.pwMode == .changeOld || state.pwMode == .changeNew
    }

    /// Guidance under the wordmark; the unlock screen needs none.
    private var subtitle: String? {
        switch state.pwMode {
        case .unlock: return nil
        case .create: return "A new journal. Choose a password and keep it safe —\nit cannot be recovered, by anyone."
        case .changeOld: return "Change password. First, the one you use now."
        case .changeNew: return "Now the new one, twice. It cannot be recovered."
        }
    }

    private var primaryLabel: String {
        switch state.pwMode {
        case .unlock: return "password"
        case .create, .changeNew: return "new password"
        case .changeOld: return "current password"
        }
    }

    /// Messages the field itself already explains are not repeated under it.
    private var message: String {
        switch state.lockMessage {
        case "new password, twice · it cannot be recovered", "current password": return ""
        case "Wrong password": return "wrong password — try again"
        case "Those don't match.": return "those don't match — type the new one again"
        default: return state.lockMessage
        }
    }

    private var isError: Bool {
        state.lockMessage == "Wrong password" || state.lockMessage == "Those don't match."
    }

    var body: some View {
        let p = state.palette
        let px = CGFloat(state.fontSize)

        ZStack {
            p.bg.ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { focus.focusFirstEmpty() }

            VStack(spacing: 0) {
                // Wordmark with the lock inline to its right; it opens on a correct password.
                HStack(alignment: .center, spacing: 12) {
                    Text("verso")
                        .font(VersoTypography.monoFont(size: 24, weight: .semibold))
                        .tracking(4)
                        .foregroundStyle(p.fg)
                    Image(systemName: state.isRevealingUnlock ? "lock.open" : "lock")
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(state.isRevealingUnlock ? p.fg : p.muted)
                        .contentTransition(.symbolEffect(.replace.downUp))
                        .frame(width: 22, alignment: .leading)
                        .offset(y: 1)
                        .accessibilityLabel(state.isRevealingUnlock ? "unlocked" : "locked")
                }
                .animation(.spring(response: 0.32, dampingFraction: 0.7), value: state.isRevealingUnlock)
                .padding(.bottom, subtitle == nil ? 28 : 10)

                if let subtitle {
                    Text(subtitle)
                        .font(VersoTypography.proseFont(size: 15, italic: true))
                        .foregroundStyle(p.muted)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 26)
                }

                VStack(alignment: .leading, spacing: 14) {
                    field(index: 0, label: primaryLabel, text: $primary, p: p, px: px, onSubmit: handlePrimarySubmit)
                    if needsConfirm {
                        field(index: 1, label: "repeat password", text: $confirm, p: p, px: px, onSubmit: handleSubmit)
                    }
                }
                .frame(width: 320)
                .modifier(ShakeEffect(animatableData: shakes))
                .opacity(state.isRevealingUnlock ? 0.45 : 1)
                .animation(.easeOut(duration: 0.2), value: state.isRevealingUnlock)

                Text(message.isEmpty ? " " : message)
                    .font(VersoTypography.monoFont(size: 11))
                    .foregroundStyle(isError ? p.fg : p.muted)
                    .multilineTextAlignment(.center)
                    .frame(width: 320)
                    .padding(.top, 12)
                    .opacity(message.isEmpty ? 0 : 1)

                if isChanging {
                    Button("cancel  ·  esc") {
                        state.cancelPasswordChange()
                    }
                    .buttonStyle(.plain)
                    .font(VersoTypography.monoFont(size: 11))
                    .foregroundStyle(p.muted)
                    .padding(.top, 6)
                }

                if state.canOfferTouchIDUnlock {
                    Button {
                        state.unlockWithTouchID()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "touchid")
                                .font(.system(size: 15))
                            Text("Unlock with \(TouchIDStore.biometryLabel)")
                                .font(VersoTypography.monoFont(size: 12))
                        }
                        .foregroundStyle(p.fg.opacity(0.85))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(p.panel))
                        .overlay(Capsule().strokeBorder(p.rule, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 18)
                }
            }
            .padding(40)

            if state.isDemo {
                VStack {
                    Spacer()
                    Text("demo journal")
                        .font(VersoTypography.monoFont(size: 10))
                        .tracking(1)
                        .foregroundStyle(p.muted.opacity(0.7))
                        .padding(.bottom, 22)
                }
                .allowsHitTesting(false)
            }
        }
        .onAppear {
            if !state.snapshotPrefillPassword.isEmpty { primary = state.snapshotPrefillPassword }
            focus.active = 0
            DispatchQueue.main.async { focus.focusFirstEmpty() }
        }
        .onChange(of: state.pwMode) { _, _ in
            primary = ""
            confirm = ""
            focus.active = 0
            DispatchQueue.main.async { focus.focus(index: 0) }
        }
        .onChange(of: state.lockMessage) { _, msg in
            if msg == "Wrong password" {
                primary = ""
                withAnimation(.linear(duration: 0.35)) { shakes += 1 }
                DispatchQueue.main.async { focus.focus(index: 0) }
            } else if msg == "Those don't match." {
                confirm = ""
                withAnimation(.linear(duration: 0.35)) { shakes += 1 }
                DispatchQueue.main.async { focus.focus(index: 1) }
            }
        }
    }

    /// The faded ⏎ hint inside each field: what Return does there.
    private func returnHint(for index: Int) -> String {
        if state.isUnlocking || state.isRevealingUnlock { return "opening…" }
        switch (state.pwMode, index) {
        case (.unlock, _): return "unlock"
        case (.create, 0), (.changeNew, 0): return "next"
        case (.create, _): return "create"
        case (.changeOld, _): return "continue"
        case (.changeNew, _): return "change"
        }
    }

    @ViewBuilder
    private func field(index: Int, label: String, text: Binding<String>, p: VersoPalette, px: CGFloat, onSubmit: @escaping () -> Void) -> some View {
        let isOn = focused == index || (focused == nil && index == 0 && snapshotFocus)
        VStack(alignment: .leading, spacing: 6) {
            if needsConfirm || state.pwMode == .changeOld {
                Text(label.uppercased())
                    .font(VersoTypography.monoFont(size: 9.5, weight: .medium))
                    .tracking(1.2)
                    .foregroundStyle(p.muted)
            }
            HStack(spacing: 10) {
            BoxedSecureField(
                text: text,
                placeholder: label,
                palette: p,
                fontSize: max(13, px),
                index: index,
                controller: focus,
                onFocusChange: { on in
                    if on { focused = index; focus.active = index } else if focused == index { focused = nil }
                },
                onSubmit: onSubmit,
                onCancel: isChanging ? { state.cancelPasswordChange() } : nil
            )
            .frame(height: max(13, px) + 6)
                // Faded trailing hint: clear on an empty field, dimmer once typing starts.
                HStack(spacing: 5) {
                    Text("⏎")
                        .font(.system(size: 11, weight: .medium))
                    Text(returnHint(for: index))
                        .font(VersoTypography.monoFont(size: 11))
                }
                .foregroundStyle(p.muted)
                .opacity(text.wrappedValue.isEmpty ? 0.75 : 0.35)
                .fixedSize()
                .allowsHitTesting(false)
                .animation(.easeOut(duration: 0.15), value: text.wrappedValue.isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(p.panel)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isOn ? p.fg.opacity(0.75) : p.rule, lineWidth: isOn ? 1.5 : 1)
            )
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(p.fg.opacity(isOn ? 0.10 : 0), lineWidth: 4)
                    .padding(-2.5)
            )
            .contentShape(Rectangle())
            .onTapGesture { focus.focus(index: index) }
            .animation(.easeOut(duration: 0.12), value: isOn)
        }
    }

    /// Off-screen snapshots cannot make a field first responder; show the first one focused.
    private var snapshotFocus: Bool {
        ProcessInfo.processInfo.environment["VERSO_SNAPSHOT"] != nil
    }

    private func handlePrimarySubmit() {
        guard !primary.isEmpty else { return }
        if needsConfirm {
            focus.focus(index: 1)
        } else {
            handleSubmit()
        }
    }

    private func handleSubmit() {
        if needsConfirm && confirm.isEmpty {
            focus.focusFirstEmpty()
            return
        }
        state.submitPassword(primary: primary, confirm: confirm)
    }
}
