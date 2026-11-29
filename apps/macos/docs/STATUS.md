# Verso for macOS — Status Report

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
