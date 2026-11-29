# Verso for macOS

Native SwiftUI + AppKit (TextKit 2) macOS client for Verso with full feature parity and byte-for-byte vault compatibility with the Linux Rust + GTK4 app.

## Requirements

- macOS 15+ (Apple Silicon `arm64`)
- Swift 6 Command Line Tools (no Xcode required; scripts automatically select the bundled `MacOSX26*.sdk` when present)
- Rust toolchain (`cargo` / `rustc`)

## Build & Install

```bash
# Build apps/macos/build/Verso.app (Rust FFI staticlib + headless CLI + Swift app + icon + fonts + ad-hoc sign)
apps/macos/scripts/build-app.sh

# Build and copy to ~/Sites/verso/Verso.app
apps/macos/scripts/build-app.sh --install
```

## Run & Demo Vault

A throwaway demo vault (~7.5 weeks of lived-in entries with realistic gaps, 11 varied photos including monochrome HEIC, 2 playable H.264 MP4 videos, multiple entries per day, two private sections, and three "On this day" hits from 2025) can be generated and opened completely isolated from your real journal, settings, socket, and Keychain items:

```bash
# Regenerate the demo vault (password: verso-demo) and reset ~/Sites/verso/demo-config
apps/macos/scripts/seed-demo.sh

# Open Verso against the demo vault (use --args --demo; LaunchServices does not forward shell env vars via `open`)
open ~/Sites/verso/Verso.app --args --demo
```

Unlock with password `verso-demo`. In `--demo` mode:
- Vault: `~/Sites/verso/demo-vault`
- Config: `~/Sites/verso/demo-config` (starts empty — no sync host, no backup folder)
- Agent socket: `~/Library/Caches/Verso/verso-demo.sock`
- Touch ID Keychain account: `demo-<vault-id>` (never touches your real journal's Keychain entry)
- A quiet `demo journal` marker appears on the lock screen and in the date header row.

## Tests & Offscreen Screenshots

```bash
# Run Rust headless core tests + SwiftPM FFI/interop/rich-text/IPC/MCP/demo-isolation tests
apps/macos/scripts/test.sh

# Render light & dark screenshots offscreen (no window shown, nothing activated; renders from a
# temporary copy of the demo vault, so a running demo is never touched)
VERSO_SNAPSHOT=apps/macos/build/shots-round2 \
  ~/Sites/verso/Verso.app/Contents/MacOS/Verso --demo
```

## Paths & Sync Compatibility

| Item | Location |
|---|---|
| Encrypted vault | `~/.local/share/verso` (override with `VERSO_DIR`) |
| Settings | `~/.config/verso` (`font-size`, `veil-chars`, `sync-host`, `backup-dir`, `idle-minutes`, `spell-check`, `autocorrect`, `auto-capitalize`, `capitalize-i`, `prompt-backend`, `prompt-ollama-model`, `walkthrough-seen`; override with `VERSO_CONFIG_DIR`) |
| Agent Unix socket | `~/Library/Caches/Verso/verso.sock` (`0600`; override with `VERSO_SOCKET`) |
| Bundled CLI | `Verso.app/Contents/Resources/bin/verso` |

Keeping the default vault at `~/.local/share/verso` means two-way SSH/tailnet sync (`verso sync <host>` or **Settings → Sync**) works seamlessly between macOS and Linux machines without changing remote paths. Only encrypted files travel (`rsync --update`), nothing is ever deleted, and two separately created journals are never mixed.

## Command-Line Tool & Agents

Open **Verso → Settings… (`⌘,`)** and click **Install Command-Line Tool** to symlink `Verso.app/Contents/Resources/bin/verso` into `~/.local/bin/verso`.

While Verso is running and unlocked:
- `verso status`, `verso search <words>`, `verso read`, `verso days`, `verso export <folder>` talk to the app over its private `0600` Unix socket.
- `verso mcp` runs a stdio MCP server exposing `journal_search`, `journal_read`, and `journal_days`.
- `verso summarize` and `verso ask <question>` default to your configured agent (`claude` by default on macOS, or `--ollama` for a local model), passing entries only over stdin or a `0600` temp file—never on the command line.
- Private sections (`⇧⌘H` / `<!--private-->`) and private entries are always withheld from agents.

## Locking

Verso locks — forgetting every decrypted entry and showing the password screen — when you close the window (`⌘W` or the close button), when the Mac sleeps, its screen locks or the screen saver starts, on fast user switching, 20 seconds after it is hidden or in the background, and after the idle timeout (**Settings → Privacy & locking**: 1, 5, 15, 30 minutes or never; default 5). Reopening from the Dock, the menu bar or a new window always shows the lock screen.

## Every word typed by you

Text pasted, dropped or inserted by a Service from another app is refused; photos and videos paste and drop as before, and text you copy inside Verso pastes back. Spell check, autocorrect and auto-capitalisation (sentences, “I”) are in **Settings → Writing assistance**, all off by default.

## Prompt me

`⇧⌘J` (or the **prompt me** button beside the date, or the calendar panel) asks an agent for one question drawn from your past entries — your last entry, the last 2 weeks, 1 month ago, 1 year ago, or a custom range. Choose the backend in **Settings → Agents & private sections**: `claude`, `codex` or `gemini` CLIs already signed in on this Mac, or a local Ollama model. Private entries and sections are never sent; journal text goes only on standard input. The question is stored as a `<!--prompt-->` line, shown in quiet monospace as “a question for you”, and never counted as your writing.

## Welcome walkthrough

Shown once after you create a journal; reopen it any time from **Help → Welcome to Verso…**.

## Touch ID

Touch ID unlock is **opt-in** in **Settings (`⌘,`)** once unlocked with your password.

Because ad-hoc signed builds (`codesign --sign -`) cannot carry Data Protection Keychain entitlements (`errSecMissingEntitlement`), Touch ID is implemented by evaluating `LocalAuthentication` biometrics before reading a login Keychain item scoped to the vault ID (`service: app.verso.mac.touchid`). Changing your vault password (`⇧⌘K`) automatically removes any stored Keychain entry, and any biometric cancellation or error falls back cleanly to password entry.

## Keyboard Shortcuts

Press `⌘/` or `F1` in the app for the full in-app cheatsheet.

| Shortcut | Action |
|---|---|
| `⌘↩` | Finish entry, start next (stamped with the time at once) |
| `⌘Z` / `⇧⌘Z` | Undo / redo (also un-finishes a `⌘↩` just made) |
| `⌘B` / `⌘I` | Bold / italic |
| `⇧⌘X` | Strikethrough |
| `⌘E` | Inline code |
| `⌘1` / `⌘2` / `⌘0` | Heading / subheading / body |
| `⌘'` | Quote |
| `⇧⌘L` | Bullet list |
| `⇧⌘D` | Divider |
| `⇧⌘H` | Keep section private from agents |
| `⇧⌘J` | Prompt me: a question from past entries |
| `⇧⌘P` | Privacy mode (ticker veil) |
| `⌥⌘[` / `⌥⌘]` | Fewer / more characters shown in privacy mode |
| `⌘O` | Attach photos or videos (or paste, or drag-and-drop, or Continuity Camera) |
| `⇧⌘⌫` | Remove last attachment |
| `⌘[` / `⌘]` | Previous / next written day |
| `⌘T` | Today |
| `⇧⌘M` | Calendar, totals, streak and search (or click `≡` beside the date) |
| `⌘F` | Search (text and date fragments like `2026-11`) |
| `⇧⌘E` | Export to plain markdown + media |
| `⌘=` / `⌘−` / `⌥⌘0` | Larger / smaller / reset text size |
| `⌘D` | Toggle light / dark |
| `⌘L` | Lock now |
| `⇧⌘K` | Change password |
| `⌘,` | Settings |
| `⌘/` or `F1` | Keyboard shortcuts |
| Help → Welcome to Verso… | Walkthrough |
