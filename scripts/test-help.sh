#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun clang -fobjc-arc -fblocks -mmacosx-version-min=13.0 \
    -framework Cocoa -framework Carbon -framework QuartzCore -lsqlite3 \
    Tests/ShelfHelpTests.m Sources/ClipboardShelf/ShelfSMSStore.m Sources/ClipboardShelf/ShelfMobileStore.m \
    -o .build/ShelfHelpTests
.build/ShelfHelpTests
