#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/build/cargo}"
cargo rustc -j4 --locked --lib --crate-type staticlib --manifest-path ../flutter_pdfview_rust/rust/Cargo.toml
dir="$CARGO_TARGET_DIR/debug"
swiftc -j 4 -module-cache-path "$dir/swift-cache" -I ios/EngineABI -L "$dir" \
  "$dir/libflutter_pdfview_engine.a" ios/Document.swift \
  ios/Tiles.swift ios/PageRenderer.swift tests/EngineTests.swift -o "$dir/test-swift"
"$dir/test-swift" "$@"
