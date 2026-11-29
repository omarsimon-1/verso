#!/bin/bash
# Build Verso.app: Rust verso-ffi staticlib + headless verso CLI (release),
# Swift Verso app (release), pixel-art AppIcon.icns, bundled Gelasio fonts,
# Info.plist; then ad-hoc sign and verify.
#   apps/macos/scripts/build-app.sh            → apps/macos/build/Verso.app
#   apps/macos/scripts/build-app.sh --install  → also copy to ~/Sites/verso/Verso.app
set -euo pipefail
source "$(dirname "$0")/env.sh"

VERSION="$(grep -m1 '^version' "$REPO_DIR/Cargo.toml" | sed 's/.*"\(.*\)".*/\1/')"
OUT="$APP_DIR/build/Verso.app"

echo "→ Rust: verso-ffi + verso CLI (release, aarch64-apple-darwin)"
(cd "$REPO_DIR" && \
  cargo build --release -q -p verso-ffi --target aarch64-apple-darwin && \
  cargo build --release -q --no-default-features --bin verso --target aarch64-apple-darwin)

echo "→ Swift: Verso (release, SDK $(basename "${SDKROOT:-default}"))"
(cd "$APP_DIR" && swift build -c release --arch arm64)
BIN="$(cd "$APP_DIR" && swift build -c release --arch arm64 --show-bin-path)/Verso"
[ -x "$BIN" ] || { echo "Swift build failed"; exit 1; }

echo "→ Bundle"
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources/bin" "$OUT/Contents/Resources/Fonts"
cp "$BIN" "$OUT/Contents/MacOS/Verso"
cp "$REPO_DIR/target/aarch64-apple-darwin/release/verso" "$OUT/Contents/Resources/bin/verso"
cp "$REPO_DIR/assets/fonts/Gelasio[wght].ttf" \
   "$REPO_DIR/assets/fonts/Gelasio-Italic[wght].ttf" \
   "$REPO_DIR/assets/fonts/OFL.txt" \
   "$OUT/Contents/Resources/Fonts/"

ICONSET="$APP_DIR/build/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$APP_DIR/build"
swiftc -O "$APP_DIR/scripts/make-icon.swift" -o "$APP_DIR/build/make-icon"
"$APP_DIR/build/make-icon" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$OUT/Contents/Resources/AppIcon.icns"

cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Verso</string>
    <key>CFBundleDisplayName</key><string>Verso</string>
    <key>CFBundleIdentifier</key><string>app.verso.mac</string>
    <key>CFBundleExecutable</key><string>Verso</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSSupportsAutomaticTermination</key><false/>
    <key>NSHumanReadableCopyright</key><string>MIT License. Private daily journal.</string>
</dict>
</plist>
PLIST

echo "→ Sign (ad-hoc)"
codesign --force --sign - "$OUT/Contents/Resources/bin/verso"
codesign --force --deep --sign - "$OUT"
codesign --verify --deep "$OUT"

if [[ "${1:-}" == "--install" ]]; then
  rm -rf "$HOME/Sites/verso/Verso.app"
  cp -R "$OUT" "$HOME/Sites/verso/Verso.app"
  echo "→ Copied to ~/Sites/verso/Verso.app"
fi
echo "✓ $OUT"
