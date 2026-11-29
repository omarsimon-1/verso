# Verso for macOS — Status Report

Branch: `macos-native` (based on `ea0b916`, v0.7.1).

## Commits

- `9fe78db` `docs(macos): add feature parity checklist and architecture decisions`
- `3e2aa19` `feat(core,ffi): split gui feature, add verso-ffi staticlib and Swift interop tests`
- `82917d2` `feat(macos): add app bundle script, icon, Gelasio fonts, lock/unlock flow and Touch ID`
- `e23df9c` `feat(macos): add TextKit 2 rich-text DayPageView, inline media, privacy ticker, and golden tests`
- `d3bcc7b` `feat(macos): add calendar, search, shortcuts, settings, full menu bar, Continuity Camera, and offscreen snapshot mode`
- `a52dfeb` `feat(macos): add demo vault seeder and visual polish from offscreen screenshot audit`
- *(final docs commit)* `docs(macos): add macOS README and final status report`

## Feature Parity Summary (`apps/macos/docs/PARITY.md`)

- **34 / 34** applicable Linux features + macOS extras are **done**.
- **1** item is **n.a.** (`Omarchy bar plugin & Hyprland keybinding`, Linux-only; replaced on macOS by the native Dock icon and optional menu bar extra in Settings).
- **0** items remain `todo` or `partial`.

## Architecture Highlights

- **100% shared cryptography & storage**: Root crate (`verso`) gates GTK4 behind default-on `gui` feature; `crates/verso-ffi` exposes a `staticlib` C-ABI linked by SwiftPM (`VersoCore`), guaranteeing identical Argon2id + XChaCha20-Poly1305 + 1 MiB STREAM media encryption, vault IDs, atomic writes, `0700`/`0600` permissions, markdown serialization, search, export, backup, SSH/rsync sync, and IPC socket serving.
- **Native Mac writing experience**: AppKit `NSTextView` (TextKit 2) with zero visible markup, Georgia + bundled Gelasio fallback, typewriter scrolling, monochrome light/dark theme, full menu bar with zero duplicate key equivalents, Continuity Camera (`NSServicesMenuRequestor`), HEIC decoding, AVKit inline video playback, opt-in Touch ID, and automatic lock on idle / sleep / screen lock.

## Known Gaps & Trade-offs

- **Linux GTK4 tests on macOS**: Because `gtk4` is not installed on this macOS machine, Rust tests are verified via `cargo test --no-default-features` (5/5 passing, including pure-Rust markdown round-trips, vault crypto/STREAM, password change, backup, and private section withholding). Default `gui` feature and `src/ui.rs` were left untouched so Linux builds and `cargo test` remain identical.
- **Touch ID with ad-hoc signing**: As documented in `apps/macos/docs/DECISIONS.md`, ad-hoc signed builds cannot use Data Protection Keychain access groups (`errSecMissingEntitlement`). Touch ID is opt-in, gates a legacy login Keychain item behind `LAContext` biometric evaluation, clears on password change, and falls back gracefully to password entry.
- **Continuity Camera**: Wired via AppKit `validRequestor(forSendType:returnType:)` / `readSelection(from:)` and File menu submenu; requires a paired iPhone/iPad signed into the same Apple Account to exercise live.

## How to Test & Verify

1. **Automated test suite (Rust core + Swift FFI/interop/rich-text/IPC/MCP)**:
   ```bash
   apps/macos/scripts/test.sh
   ```
2. **Build & install app bundle**:
   ```bash
   apps/macos/scripts/build-app.sh --install
   ```
3. **Interactive demo**:
   ```bash
   VERSO_DIR=~/Sites/verso/demo-vault open ~/Sites/verso/Verso.app
   # Password: verso-demo
   ```
4. **Offscreen self-screenshots (18 PNGs: 9 light + 9 dark)**:
   ```bash
   VERSO_DIR=~/Sites/verso/demo-vault \
   VERSO_SNAPSHOT=apps/macos/build/shots \
     apps/macos/build/Verso.app/Contents/MacOS/Verso
   ```
   Outputs saved to `apps/macos/build/shots/{light,dark}/{unlock,today,media,formatting,calendar,search,privacy,settings,shortcuts}.png`.
