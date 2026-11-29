#!/bin/bash
# Run Rust core tests (headless) + build verso-ffi + run Swift tests (CLT only).
set -euo pipefail
source "$(dirname "$0")/env.sh"

echo "→ Rust core tests & FFI staticlib"
(cd "$REPO_DIR" && cargo test --no-default-features -q && cargo build --release -p verso-ffi --target aarch64-apple-darwin -q && cargo build --release --no-default-features --bin verso --target aarch64-apple-darwin -q)

echo "→ Swift tests"
cd "$APP_DIR"
swift test -Xswiftc -plugin-path -Xswiftc "$TESTING_PLUGINS" "$@"
