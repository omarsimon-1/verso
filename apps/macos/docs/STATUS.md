# Verso for macOS — Status Report

## Round 2 (Omar's tested-app fixes + addenda), branch `macos-native`

> **Relaunch needed.** `build-app.sh --install` replaced `apps/macos/build/Verso.app` and `~/Sites/verso/Verso.app` on disk. The Verso process that was already running keeps the old binary until it is quit and reopened: `open ~/Sites/verso/Verso.app --args --demo` (password `verso-demo`).

### Follow-ups after Omar's lock-screen test
- **Lock screen:** "Your journal is locked" removed; the lock icon sits inline to the right of the `verso` wordmark on unlock, create and change-password; the ⏎ hint lives inside each field as a faded trailing label (`unlock`, `next`, `create`, `continue`, `change`) that dims while typing; nothing sits under the field except error text (and `cancel · esc` when changing the password). A correct password turns `lock` into `lock.open` for ~0.4 s before the journal appears (locking during that moment closes the vault instead); a wrong one shakes the field. Test: `unlockReveal`.
- **Reflect** (was "Prompt me"): renamed in the UI, menus, Settings, walkthrough, shortcuts sheet and docs; storage marker unchanged (`<!--prompt-->`). Shortcut `⌘R` (no conflict; replaces ⇧⌘J). The button is hidden until the date header is hovered and then appears beside ≡, which stays visible and only brightens. Shots: `today.png` (hidden), `today-hover.png` (revealed), `reflect-picker*.png`, `walkthrough-reflect.png`, plus `unlock-typed.png`, `unlock-opening.png`, `change-password.png`.
- Tests: Rust 6, Swift 32 (19 core + 13 app). Reinstalled; quit and reopen Verso to see it.

### Commits
- `99438bf` feat(core): `<!--prompt-->` agent-question line, atomic-line deletion, preview separators
- `e7d2203` feat(macos): typed-text marker, paste policy, writing assistance, Reflect engine
- `d3444d8` feat(macos): editor deletes dividers/prompts whole with undo, refuses outside text, opt-in writing assistance
- `5de0a0a` fix(macos): lock on window close, background grace and idle; Settings, walkthrough, Reflect, panel redesign
- `f445c73` fix(macos): snapshots render from a throwaway vault copy; round-2 scenes and polish
- *(this docs commit)*

### Items
| # | Item | State |
|---|---|---|
| P0 | Lock on ⌘W / close, 20 s background grace, sleep, screen lock/saver, fast user switch, idle (1/5/15/30/off, default 5); reopen shows only the lock screen | done |
| 1 | Click anywhere / appear / wrong-password shake / window key focuses the password field (first empty field on create/change) | done |
| 2A | ⇧⌘D dividers, private marks and prompt blocks delete whole (Backspace, Forward Delete, selection) with ⌘Z / ⇧⌘Z | done |
| 2B | ⌘Z right after ⌘↩, or Backspace at the start of the new draft, un-finishes the entry | done |
| 3 | Entry started by ⌘↩ shows its time immediately; mid-entry dividers add no timestamp | done |
| 4 | Spell check, autocorrect, capitalise sentences, capitalise “I” — all off, plain files in the config dir | done (capitalisation is Verso's own; see DECISIONS §9) |
| 5 | Sectioned Settings window with explanations; first-run walkthrough (10 cards) + Help → Welcome to Verso… | done |
| 6 | ≡ always visible, brightens on hover | done |
| 7 | Boxed lock / create / change-password / wrong-password design | done |
| 8+10 | Panel search bar, labelled ticker under the grid, stat cards, footer shortcuts button; heading/body run-on fixed (` · ` separators) | done |
| A | Human-only text: paste/drag/Services refuse outside text; Verso-copied text and images accepted | done |
| B | Reflect (⌘R, button beside the date, panel footer): 5 sources, claude/codex/gemini/Ollama, private withheld, marked block, not counted | done |

### How ⌘W-then-reopen was verified (headless)
`AppBehaviourTests.windowCloseLocks` unlocks a throwaway vault, hosts `RootView` in a real off-screen `NSWindow` (never ordered on screen), registers it through the app delegate's `watchMainWindow` (the same path the app uses), and calls `performClose(nil)` — what ⌘W and the close button send. It asserts `isUnlocked == false`, entries and draft are empty, `lastLockReason == .windowClosed`, then builds a second window the same way and checks the view tree contains an `NSSecureTextField` and no `VersoNSTextView` (lock screen only). `staleUnlockedStateLocksOnAppear`, `hideGrace` and `idleTimeout` cover the other paths with an injected clock. The running app was not touched.

### Tests
- Rust: `cargo test --no-default-features` — 6 passed (new: prompt lines withheld from `plain`/`public_text`; prompt round-trip).
- Swift: `apps/macos/scripts/test.sh` — 31 passed (19 VersoCore incl. 11 new; 12 new VersoAppTests).

### Screenshots
`apps/macos/build/shots-round2/{light,dark}/` — 30 each: `unlock`, `unlock-wrong`, `create`, `today`, `today-hover`, `today-prompt`, `today-divider`, `media`, `formatting`, `calendar`, `calendar-search`, `calendar-ticker`, `reflect-picker`, `reflect-picker-custom`, `walkthrough-1`, `walkthrough-privacy`, `walkthrough-reflect`, `search`, `privacy`, `shortcuts`, `settings-{writing,assistance,privacy,agents,touchID,sync,backup,cli}`, `settings-agents-more`, `settings-privacy-more`. Rendered off-screen (`.prohibited` activation policy, `cacheDisplay`) from a temporary copy of the demo vault.

### Known gaps
- Linux GTK shows a `<!--prompt-->` line as literal text (no data loss); GTK is not built here (no gtk4), only `--no-default-features`.
- Text copied in Verso before a relaunch won't paste back after it (per-launch marker key; fails closed).
- The ticker marquee animates only in the live app; snapshots show its static first frame.
- Reflect against a live model was not exercised (tests and snapshots use a stub, as required).

---


Branch: `macos-native` (based on `ea0b916`, v0.7.1).

## Commits

- `9fe78db` `docs(macos): add feature parity checklist and architecture decisions`
- `3e2aa19` `feat(core,ffi): split gui feature, add verso-ffi staticlib and Swift interop tests`
- `82917d2` `feat(macos): add app bundle script, icon, Gelasio fonts, lock/unlock flow and Touch ID`
- `e23df9c` `feat(macos): add TextKit 2 rich-text DayPageView, inline media, privacy ticker, and golden tests`
- `d3bcc7b` `feat(macos): add calendar, search, shortcuts, settings, full menu bar, Continuity Camera, and offscreen snapshot mode`
- `a52dfeb` `feat(macos): add demo vault seeder and visual polish from offscreen screenshot audit`
- `1ba977d` `docs(macos): add macOS README and final status report`
- `ced60e7` `feat(macos): isolate --demo config/socket/keychain and show quiet demo marker`
- `153fc2f` `feat(macos): enrich demo vault with 7.5 weeks, 11 varied photos, 2 videos, and clean demo-config reset`
- `51bfb2c` `fix(macos): anchor overlays below date header, polish screenshot framing, and add create-journal shots`
- *(final follow-up docs commit)* `docs(macos): update demo launch docs, parity, and follow-up status`

## Feature Parity Summary (`apps/macos/docs/PARITY.md`)

- **35 / 35** applicable Linux features + macOS extras (including isolated `--demo` mode) are **done**.
- **1** item is **n.a.** (`Omarchy bar plugin & Hyprland keybinding`, Linux-only; replaced on macOS by the native Dock icon and optional menu bar extra in Settings).
- **0** items remain `todo` or `partial`.

## Architecture & Linux Safety Audit

- **100% shared cryptography & storage**: Root crate (`verso`) gates GTK4 behind default-on `gui` feature; `crates/verso-ffi` exposes a `staticlib` C-ABI linked by SwiftPM (`VersoCore`), guaranteeing identical Argon2id + XChaCha20-Poly1305 + 1 MiB STREAM media encryption, vault IDs, atomic writes, `0700`/`0600` permissions, markdown serialization, search, export, backup, SSH/rsync sync, and IPC socket serving.
- **Linux safety verified by diff audit (`git diff ea0b916..HEAD -- Cargo.toml src/`)**:
  - `src/ui.rs`: **0 lines modified** (completely untouched).
  - `src/markdown.rs`: All GTK functions (`setup_tags`, `names_at`, `is_hr`, `line_has_tag`, `to_markdown`, `load_markdown`, `Fmt`, GTK tests) are unchanged in behaviour under default `gui` feature (only moved and `#[cfg(feature = "gui")]`-gated).
  - `src/ipc.rs`: Under `#[cfg(not(target_os = "macos"))]`, `socket_path()` and `default_agent()` behave identically; `serve()` delegates to `serve_cancellable()` with `stop = false`.
  - `src/config.rs`: Identical unless `VERSO_CONFIG_DIR` env var is set.
  - `src/main.rs`: Under default `feature = "gui"`, calls `ui::run()` when `args.is_empty()` and `ipc::cli(&args)` otherwise.
  - `Cargo.toml`: Keeps `default = ["gui"]` and `default-members = ["."]`.

## Known Gaps & Trade-offs

- **Linux GTK4 tests on macOS**: Because `gtk4` is not installed on this macOS machine, Rust tests are verified via `cargo test --no-default-features` (5/5 passing). Linux compilation/testing under default `gui` features is verified separately on Linux.
- **Touch ID with ad-hoc signing**: As documented in `apps/macos/docs/DECISIONS.md`, ad-hoc signed builds cannot use Data Protection Keychain access groups (`errSecMissingEntitlement`). Touch ID is opt-in, gates a legacy login Keychain item behind `LAContext` biometric evaluation, uses a distinct Keychain account in `--demo` mode (`demo-<vault-id>`), clears on password change, and falls back gracefully to password entry.
- **Continuity Camera**: Wired via AppKit `validRequestor(forSendType:returnType:)` / `readSelection(from:)` and File menu submenu; requires a paired iPhone/iPad signed into the same Apple Account to exercise live.

## How to Test & Verify

1. **Automated test suite (5 Rust core tests + 8 Swift tests covering FFI/interop/rich-text/IPC/MCP/demo-isolation)**:
   ```bash
   apps/macos/scripts/test.sh
   ```
2. **Build & install app bundle**:
   ```bash
   apps/macos/scripts/build-app.sh --install
   ```
3. **Interactive demo (fully isolated from real journal/config/socket/Keychain)**:
   ```bash
   open ~/Sites/verso/Verso.app --args --demo
   # Password: verso-demo
   ```
   To re-seed `~/Sites/verso/demo-vault` (42 entries across 7.5 weeks, 11 distinct photos, 2 playable MP4 videos, 2 private sections, 3 "On this day" hits from 2025, current streak 6 / longest 13) and reset `~/Sites/verso/demo-config`:
   ```bash
   apps/macos/scripts/seed-demo.sh
   ```
4. **Offscreen self-screenshots (20 PNGs: 10 light + 10 dark)**:
   ```bash
   VERSO_SNAPSHOT=apps/macos/build/shots \
     ~/Sites/verso/Verso.app/Contents/MacOS/Verso --demo
   ```
   Outputs saved to `apps/macos/build/shots/{light,dark}/{create,unlock,today,media,formatting,calendar,search,privacy,settings,shortcuts}.png`.
