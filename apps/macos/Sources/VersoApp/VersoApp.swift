import AppKit
import SwiftUI
import VersoCore

@MainActor
final class VersoAppDelegate: NSObject, NSApplicationDelegate {
    var state: AppState?

    func applicationDidFinishLaunching(_ notification: Notification) {
        VersoFontRegistry.registerBundledFonts()
        NSApp.setActivationPolicy(.regular)
    }

    func applicationWillTerminate(_ notification: Notification) {
        state?.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

struct RootView: View {
    @Bindable var state: AppState

    var body: some View {
        let p = state.palette
        ZStack {
            p.bg.ignoresSafeArea()

            if !state.isUnlocked || state.pwMode == .changeOld || state.pwMode == .changeNew {
                LockView(state: state)
                    .transition(.opacity)
            } else {
                VStack(spacing: 16) {
                    Text(state.currentDay.headerTitle)
                        .font(VersoTypography.monoFont(size: CGFloat(state.fontSize - 2)))
                        .foregroundStyle(p.muted)
                    Text("Unlocked — \(state.entries.count) entries")
                        .font(VersoTypography.proseFont(size: CGFloat(state.fontSize)))
                        .foregroundStyle(p.fg)
                    Button("Lock") { state.lock() }
                        .buttonStyle(.plain)
                        .font(VersoTypography.monoFont(size: CGFloat(state.fontSize - 2)))
                        .foregroundStyle(p.muted)
                }
            }

            if let msg = state.statusMessage {
                VStack {
                    Spacer()
                    Text(msg)
                        .font(VersoTypography.monoFont(size: max(11, CGFloat(state.fontSize - 2))))
                        .foregroundStyle(p.muted)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(p.bg)
                        .padding(.bottom, 14)
                }
                .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.12), value: state.isUnlocked)
        .preferredColorScheme(state.isDark ? .dark : .light)
    }
}

@main
struct VersoMacApp: App {
    @NSApplicationDelegateAdaptor(VersoAppDelegate.self) private var appDelegate
    @State private var state = AppState()

    var body: some Scene {
        Window("Verso", id: "main") {
            RootView(state: state)
                .frame(minWidth: 540, minHeight: 500)
                .onAppear {
                    VersoFontRegistry.registerBundledFonts()
                    appDelegate.state = state
                }
        }
        .defaultSize(width: 900, height: 960)
    }
}
