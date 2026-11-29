#!/bin/bash
# Generates the throwaway demo vault at ~/Sites/verso/demo-vault (password: verso-demo).
set -euo pipefail
source "$(dirname "$0")/env.sh"

OUT="${1:-$HOME/Sites/verso/demo-vault}"
PW="${2:-verso-demo}"

echo "→ Building verso-ffi + SeedDemo"
(cd "$REPO_DIR" && cargo build --release -q -p verso-ffi --target aarch64-apple-darwin)
(cd "$APP_DIR" && swift run SeedDemo "$OUT" "$PW")
