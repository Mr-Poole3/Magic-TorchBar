#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT_DIR/build/MagicTorchBar.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"

echo "Building MagicTorchBar (release)..."
cd "$ROOT_DIR"
mkdir -p /tmp/mtb-clang-cache /tmp/mtb-swift-cache
CLANG_MODULE_CACHE_PATH=/tmp/mtb-clang-cache \
SWIFT_MODULECACHE_PATH=/tmp/mtb-swift-cache \
swift build -c release --disable-sandbox

BIN_PATH="$ROOT_DIR/.build/release/MagicTorchBar"
if [ ! -f "$BIN_PATH" ]; then
    echo "Error: Binary not found at $BIN_PATH" >&2
    exit 1
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$CONTENTS_DIR/Resources"

cp "$BIN_PATH" "$MACOS_DIR/MagicTorchBar"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$CONTENTS_DIR/Resources/AppIcon.icns"
fi

codesign --force --deep --sign - "$APP_DIR"

echo "Built app bundle: $APP_DIR"
