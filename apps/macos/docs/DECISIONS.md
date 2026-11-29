# Verso for macOS — Architecture & Design Decisions

This document records autonomous engineering and UX decisions made while building the native macOS port of Verso on branch `macos-native`.

## 1. Crypto & Storage: Shared Rust Core + C-ABI FFI (`crates/verso-ffi`)

- **Decision**: Do not reimplement Argon2id, XChaCha20-Poly1305, or STREAM chunked encryption in Swift. Instead, gate GTK4 behind a default-on Cargo feature `gui` in the root `verso` crate, expose `src/lib.rs`, and add a workspace member `crates/verso-ffi` (`staticlib`) with a hand-written C header (`crates/verso-ffi/include/verso_ffi.h`) linked by SwiftPM.
- **Why**: CryptoKit lacks XChaCha20-Poly1305 and Argon2id. Reusing the exact Rust implementation guarantees byte-for-byte vault compatibility, atomic writes, `0700`/`0600` file permissions, zeroized keys, identical search/plain/public-text filtering, identical `rsync`/`ssh` sync logic, and zero drift between Linux and macOS.
- **Linux impact**: Root `Cargo.toml` keeps `default = ["gui"]` and `default-members = ["."]`, so Linux `cargo build`, `cargo test`, and `./install.sh` behave identically.
- **IPC server**: Also hosted through the shared Rust core via `crates/verso-ffi` (`verso_ipc_*`) so the macOS app serves the exact `ipc.rs` JSON-lines Unix socket protocol and private-section filtering with zero reimplementation drift.

## 2. Filesystem Paths on macOS

- **Vault directory**: `~/.local/share/verso` (overridable via `VERSO_DIR` or `XDG_DATA_HOME`). Keeping `~/.local/share/verso` matches `src/vault.rs`'s hardcoded `REMOTE = ".local/share/verso"` so two-way `verso sync <host>` works seamlessly between a Mac and a Linux machine in either direction.
- **Config directory**: `~/.config/verso` (overridable via `VERSO_CONFIG_DIR` or `XDG_CONFIG_HOME`), using the exact same plain-text files (`font-size`, `veil-chars`, `sync-host`, `backup-dir`, plus optional macOS-specific `agent`, `touch-id`, `menubar-extra`). Adding `VERSO_CONFIG_DIR` lets automated tests and demos isolate settings completely without touching the real user's config.
- **Unix socket path**: On macOS (`#[cfg(target_os = "macos")]`), `ipc::socket_path()` defaults to `~/Library/Caches/Verso/verso.sock` (`0700` dir, `0600` socket), honouring `VERSO_SOCKET` (both absolute paths and relative filenames) and `XDG_RUNTIME_DIR`. Choosing `~/Library/Caches/Verso/verso.sock` over `$TMPDIR` avoids mismatches between `launchd` GUI sessions and Terminal/SSH/MCP client environments.
- **Decrypted video temp directory**: Stored in a `0700` sibling directory (`verso-media` beside the socket) with `0600` files, cleared immediately on unlock, lock, and app termination.

## 3. macOS Keyboard Shortcuts

Every Linux `Ctrl` binding was translated to idiomatic macOS `⌘` bindings while preserving all standard macOS shortcuts (`⌘Q`, `⌘W`, `⌘H`, `⌥⌘H`, `⌘M`, `⌘,`, `⌘Z`, `⇧⌘Z`, `⌘X`, `⌘C`, `⌘V`, `⌘A`, `⌘F`, `⌃⌘F`) and eliminating all menu key-equivalent collisions:

- **Strikethrough**: `⇧⌘X` (avoids macOS Save As `⇧⌘S`; standard across Mac writing apps).
- **Block quote**: `⌘'` (avoids macOS Log Out `⇧⌘Q`, Lock Screen `⌃⌘Q`, and Quit & Keep Windows `⌥⌘Q`).
- **Calendar and totals**: `⇧⌘M` (preserves standard macOS Window → Minimize `⌘M`).
- **Previous / Next written day**: `⌘[` / `⌘]` (plus `⌘PageUp` / `⌘PageDown`, and `⌥←` / `⌥→` when not editing in a text field, preserving native macOS word-by-word cursor movement while writing).
- **Privacy mode fewer / more characters**: `⌥⌘[` / `⌥⌘]` (avoids colliding with Previous/Next Day `⌘[` / `⌘]`).
- **Light / Dark toggle**: `⌘D` (conflict-free in Verso; Insert Divider remains `⇧⌘D`).
- **Reset text size**: `⌥⌘0` (Body text remains `⌘0`).

## 4. Touch ID Security Model (Ad-Hoc Signed Builds)

- **Constraint**: Ad-hoc signed macOS apps (`codesign --sign -`) cannot carry keychain-access-groups entitlements, so Data Protection Keychain / Secure Enclave `SecAccessControl` queries return `errSecMissingEntitlement` (`-34018`).
- **Decision**: Implement Touch ID as an **opt-in** feature using `LocalAuthentication` (`LAContext.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics)`) gating access to a legacy login Keychain generic password item (`service: app.verso.mac.touchid`, `account: <vault-id>`).
- **Trade-off**: Because biometric verification is enforced by the app before reading the login Keychain item rather than by the Secure Enclave hardware ACL, a process running as the same unlocked macOS user could access the login Keychain item (though macOS Keychain ACLs still restrict non-matching apps). Therefore:
  1. Touch ID is **off by default** and clearly documented in Settings.
  2. Changing the vault password automatically deletes any stored Touch ID Keychain entry.
  3. Any biometric error, cancellation, or Keychain failure falls back cleanly to password entry.

## 5. Rich Text Editor & Privacy Mode

- **Editor**: AppKit `NSTextView` (TextKit 2) hosted in SwiftUI via `NSViewRepresentable`. Uses custom `NSAttributedString.Key` markers for inline tags (`bold`, `italic`, `strike`, `code`), block tags (`h1`, `h2`, `quote`), divider (`hr`), and private section marker (`privmark`), implementing the exact `src/markdown.rs` pending-formatting, bullet-list continuation, and serialization semantics.
- **Privacy Mode (Ticker Veil)**: Keeps the active `VersoTextView` focused for uninterrupted typing, undo, and formatting shortcuts while rendering a clean monochrome ticker overlay showing only the last `N` characters (1–80, default 12) and a crisp caret, matching Linux `assets/screenshots/privacy.png` without mutating or fighting TextKit glyph layout.
- **Typewriter Scrolling**: After selection/text changes, computes the caret's Y coordinate in the enclosing `NSScrollView`'s document view and adjusts the scroll position when the caret drifts outside the comfortable band (`< 40pt` from top or `> 62%` down), settling near `45%` of viewport height with a generous bottom spacer.

## 6. Toolchain & Build Strategy (CLT Only, No Xcode)

- **SDK selection**: Command Line Tools' macOS 27.2 SDK declares SwiftUI's `@State` as a macro requiring `SwiftUIMacros` (Xcode-only). Following the verified machine configuration, build and test scripts select the bundled `MacOSX26*.sdk` (`MacOSX26.5.sdk`) via `SDKROOT`, and pass `-Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing` for `swift-testing`.
- **App bundle**: `apps/macos/scripts/build-app.sh` compiles `verso-ffi` (`staticlib`) and `verso` (`--no-default-features` CLI), compiles the Swift release binary (`arm64`), generates `AppIcon.icns` from `assets/logo/icon-v-dark.svg` / `icon-v-light.svg` geometry via Swift + `iconutil`, bundles `assets/fonts/Gelasio*.ttf` (registered at launch via `CTFontManagerRegisterFontsForURL`), bundles `Contents/Resources/bin/verso`, writes `Info.plist`, and ad-hoc signs & verifies the bundle.

## 7. Agents & CLI on macOS

- On Linux, `verso summarize` and `verso ask` read `~/.config/omarchy/defaults/agent`.
- On macOS (`#[cfg(target_os = "macos")]`), when no `--agent` flag and no Omarchy default file is present, Verso checks `config::get("agent")` and defaults to `"claude"` (unless `--ollama` is passed), keeping the exact same `PromptVia::Stdin` / `0600` `PromptFile` privacy rules from `ea0b916`.

## 8. Linux-Only Features

- **Omarchy bar plugin (`plugin/`)** and **Hyprland keybinding**: Marked `n.a.` on macOS. Replaced by the native Dock icon and an optional menu bar extra (Open Verso, New Entry, Lock) toggleable in Settings. A system-wide global hotkey is intentionally omitted to avoid requiring macOS Accessibility permissions.

## 9. Round 2 (Omar's tested-app fixes)

- **Locking (P0).** Closing the main window always locks (`NSWindow.willCloseNotification` on the window hosting `RootView`, found with `MainWindowReader`). A window that appears while no main window was open also locks first, so a Dock reopen, a menu-bar "Open Verso" or a new window can only build the lock screen — there is no "unlocked with no windows" state. Background grace is 20 s after `didResignActive`/`didHide` (a quick ⌘-Tab doesn't lock). Idle timeout is a Settings choice (1/5/15/30 min or off, default 5, file `idle-minutes`); window close, sleep, screen lock/saver and fast user switching cannot be turned off. `checkAutoLock(now:)` takes an injectable clock for tests.
- **Prompt marker.** An agent question is stored as one markdown line, `<!--prompt--> question text` (`markdown::PROMPT_MD`, `MdLine::Prompt`). Linux GTK shows it as a literal line and round-trips it untouched, so nothing is lost. `ipc::plain` blanks it (so it is never counted or searched) and `ipc::public_text` drops it (so agents, MCP and `verso ask/summarize/read` never see it as the writer's words); `VersoText.withoutPrompts` drops it from later Prompt me material. On macOS it renders as monospace, muted, with a display-only `a question for you · ` label that is never stored. An entry holding only a prompt is saved but does not count as a written day.
- **Prompt me backends.** `claude -p`, `codex exec --skip-git-repo-check -`, `gemini -p "Follow the instructions given on standard input."` (the same argument shapes as `verso ask`), or Ollama over HTTP on `127.0.0.1:11434` (`VERSO_OLLAMA` overrides). Journal text only ever goes on stdin. CLIs are found on `PATH` plus `~/.local/bin`, `~/.claude/local`, `/opt/homebrew/bin`, `/usr/local/bin`, npm/bun/volta/nvm bins, because Finder-launched apps get a bare `PATH`. Source material uses exactly the socket's withholding (private entries, private sections) and drops earlier prompts; an empty source never calls a model.
- **Human-only text.** Copy/cut/drag from any Verso text view writes ordinary text **plus** `app.verso.typed-text`, an HMAC-SHA256 of the string under a per-launch random key. Inbound text (paste, Paste and Match Style, drag, Services via `readSelection(from:type:)` and `validRequestor`) is accepted only if that mark verifies against the exact string; otherwise it is refused with a status note. Image data wins over a URL or caption string carried alongside it. Text replacement, completion, inline prediction, Writing Tools and the AutoFill context items are always off. Consequence: text copied before a relaunch no longer pastes back (the key is per launch) — deliberate, it fails closed.
- **Writing assistance.** AppKit has no per-view auto-capitalisation switch (it is part of system autocorrect), so Verso implements sentence capitalisation and the pronoun "I" itself (`VersoAutoCapitalize`), active only when switched on. Spell check and autocorrect map to `isContinuousSpellCheckingEnabled` / `isAutomaticSpellingCorrectionEnabled` on the live draft only. Each switch is a plain file in the active config dir (demo-isolated).
- **Atomic lines & undo.** Dividers, private marks and prompts are line units: `VersoRichText.normalizedDeletion` widens any deletion touching one to the whole unit plus one newline; typing directly beside one moves to a new line. The live draft owns its `UndoManager` (cleared whenever a different entry loads, which also fixes stale undo after `⌘↩`); Verso's own edits register whole-text snapshot undo/redo.
- **Un-finishing.** `⌘↩` keeps the finished entry as `recentlyFinished`; `⌘Z` with nothing else to undo, or Backspace at offset 0, restores it as the live draft (joining anything already typed) while the new draft is today's and untouched by media. Navigating away or typing clears the option; older entries remain append-only.
- **Snapshots** copy the source vault into a temp dir first (rendering saves drafts, and the demo vault may be open in a running Verso) and delete it on exit.
