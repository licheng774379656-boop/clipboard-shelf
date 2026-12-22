#!/bin/zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$PROJECT_DIR/outputs/ClipboardShelf.app"
CONTENTS_DIR="$APP_DIR/Contents"
BUILD_DIR="$PROJECT_DIR/.build"
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"

cd "$PROJECT_DIR"
mkdir -p "$BUILD_DIR/module-cache"
xcrun clang \
    -fobjc-arc \
    -fblocks \
    -O2 \
    -mmacosx-version-min=13.0 \
    -isysroot "$SDK_PATH" \
    -fmodules-cache-path="$BUILD_DIR/module-cache" \
    -framework Cocoa \
    -framework Carbon \
    -framework QuartzCore \
    -lsqlite3 \
    "Sources/ClipboardShelf/main.m" \
    "Sources/ClipboardShelf/ShelfSMSStore.m" \
    "Sources/ClipboardShelf/ShelfMobileStore.m" \
    -o "$BUILD_DIR/ClipboardShelf"

rm -rf "$APP_DIR"
mkdir -p "$CONTENTS_DIR/MacOS" "$CONTENTS_DIR/Resources"
cp "$BUILD_DIR/ClipboardShelf" "$CONTENTS_DIR/MacOS/ClipboardShelf"
cp "Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "Resources/AppIcon.icns" "$CONTENTS_DIR/Resources/AppIcon.icns"
chmod +x "$CONTENTS_DIR/MacOS/ClipboardShelf"
codesign --force --sign - \
    --identifier com.cheng.ClipboardShelf \
    --requirements '=designated => identifier "com.cheng.ClipboardShelf"' \
    "$APP_DIR"

echo "Built $APP_DIR"
