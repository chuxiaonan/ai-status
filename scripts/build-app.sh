#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PKG_DIR="$ROOT_DIR/Packages/AIStatusKit"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/AIStatus.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "==> Building AIStatusAppRunner (release)..."
swift build --disable-sandbox --package-path "$PKG_DIR" -c release --product AIStatusAppRunner

BIN_PATH="$PKG_DIR/.build/release/AIStatusAppRunner"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "ERROR: Built binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Packaging $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/AIStatus"
chmod +x "$MACOS_DIR/AIStatus"

sed 's/\$(EXECUTABLE_NAME)/AIStatus/g' "$ROOT_DIR/App/Sources/Info.plist" > "$CONTENTS_DIR/Info.plist"

if command -v codesign >/dev/null 2>&1; then
  echo "==> Ad-hoc signing $APP_BUNDLE with entitlements..."
  codesign --force --deep --sign - \
    --entitlements "$ROOT_DIR/App/Sources/AIStatus.entitlements" \
    "$APP_BUNDLE"
fi

echo "==> Done! Launch with:"
echo "    open \"$APP_BUNDLE\""
