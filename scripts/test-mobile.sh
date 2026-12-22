#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun clang -fobjc-arc -fblocks -framework Cocoa \
    Tests/ShelfMobileStoreTests.m Sources/ClipboardShelf/ShelfMobileStore.m \
    -o .build/ShelfMobileStoreTests
.build/ShelfMobileStoreTests
