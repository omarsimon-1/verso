#!/bin/bash
# Regenerates the throwaway demo vault at ~/Sites/verso/demo-vault (password: verso-demo)
# and resets the isolated demo config dir ~/Sites/verso/demo-config (no sync host, no backup dir).
set -euo pipefail
source "$(dirname "$0")/env.sh"

OUT="${1:-$HOME/Sites/verso/demo-vault}"
PW="${2:-verso-demo}"
DEMO_CFG="$HOME/Sites/verso/demo-config"

echo "→ Building verso-ffi + SeedDemo"
(cd "$REPO_DIR" && cargo build --release -q -p verso-ffi --target aarch64-apple-darwin)
(cd "$APP_DIR" && swift run SeedDemo "$OUT" "$PW")

rm -rf "$DEMO_CFG"
mkdir -p "$DEMO_CFG"
echo "→ Reset isolated demo config at $DEMO_CFG (empty: no sync host, no backup dir)"
echo "→ Launch demo with: open ~/Sites/verso/Verso.app --args --demo"
