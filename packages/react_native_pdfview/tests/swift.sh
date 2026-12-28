#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source tests/host-engine.sh
swiftc -j 4 ${SWIFT_TEST_FLAGS:-} -module-cache-path "$dir/swift-cache" -I ios/EngineABI -L "$dir" \
  "$lib" ios/Document.swift ios/Download.swift \
  ios/Tiles.swift ios/PageRenderer.swift tests/EngineTests.swift -o "$dir/test-swift"
"$dir/test-swift" "$@"
python3 tests/network.py "$dir/test-swift"
