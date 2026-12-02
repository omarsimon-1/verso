# Verso — agent guide

> Project vault: read `~/obsidian/SWProjects/_AGENTS.md`; this project's folder is `~/obsidian/SWProjects/Software/Verso/`.
> `CLAUDE.md` and `GEMINI.md` are symlinks to this file. Global rules: `~/agents/AGENTS.md`.

Verso is a private, local-only daily journal. Nothing is hosted: no account, no server, no telemetry.

## Layout
- `src/` — Linux app (Rust + GTK4); `plugin/` — Omarchy bar widget; `install.sh` — Linux installer.
- macOS app: `apps/macos` (SwiftPM) + `crates/verso-ffi` (Rust core over FFI). These live on `macos-native` and are not on `master` yet.

## Build and test
- Linux / core: `cargo build --release` · `cargo test`
- macOS: `apps/macos/scripts/build-app.sh` · `apps/macos/scripts/test.sh` · demo data: `apps/macos/scripts/seed-demo.sh`

## Don't touch
- Omar's real journal at `~/.local/share/verso` (and any real vault): never read, copy or change it. Use a demo or throwaway vault.
- Product rules are deliberate: entries are append-only, agents can never write to the journal, external paste is blocked, private sections (⇧⌘H) are never handed to agents, MCP or Reflect. Don't weaken these.
- Don't add anything hosted (sync servers, analytics, accounts). Sync is `verso sync <host>`: encrypted files over SSH between the user's own machines (e.g. on Tailscale).
