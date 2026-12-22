#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun clang -fobjc-arc -fblocks -framework Cocoa -lsqlite3 \
    Sources/ClipboardShelf/ShelfSMSStore.m Tests/ShelfSMSStoreTests.m \
    -o .build/ShelfSMSStoreTests
.build/ShelfSMSStoreTests
