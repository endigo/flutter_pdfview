#!/usr/bin/env bash
# Builds the Rust PDF engine for WebAssembly and copies it into
# lib/src/engine/web/assets/.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACKAGE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
RUST_DIR="$PACKAGE_DIR/rust"
TARGET="wasm32-unknown-unknown"
OUT_DIR="$PACKAGE_DIR/lib/src/engine/web/assets"
OUT_FILE="$OUT_DIR/flutter_pdfview_engine.wasm"

if ! command -v cargo >/dev/null 2>&1; then
  echo "error: cargo not found on PATH. Install Rust from https://rustup.rs/." >&2
  exit 1
fi

if command -v rustup >/dev/null 2>&1; then
  if ! rustup target list --installed | grep -Fx "$TARGET" >/dev/null; then
    echo "error: Rust target '$TARGET' is not installed." >&2
    echo "Run: rustup target add $TARGET" >&2
    exit 1
  fi
fi

# Shorten padded relocation operands once the linker knows their final values.
cargo rustc \
  --manifest-path "$RUST_DIR/Cargo.toml" \
  --lib \
  --locked \
  --release \
  --target "$TARGET" \
  -- -C link-arg=--compress-relocations -C llvm-args=--inline-threshold=50

BUILT="$RUST_DIR/target/$TARGET/release/flutter_pdfview_engine.wasm"
if [ ! -f "$BUILT" ]; then
  echo "error: expected wasm output not found at $BUILT" >&2
  exit 1
fi

mkdir -p "$OUT_DIR"

# Flutter ships Binaryen with Dart. Keep the Cargo-only build usable without it.
FLUTTER_BIN="$(command -v flutter || true)"
SDK="${FLUTTER_ROOT:-${FLUTTER_BIN%/*}/..}"
OPT="$SDK/bin/cache/dart-sdk/bin/utils/wasm-opt"
if [ -x "$OPT" ]; then
  "$OPT" -O3 --enable-bulk-memory --enable-nontrapping-float-to-int \
    --enable-sign-ext --enable-reference-types --enable-multivalue \
    "$BUILT" -o "$OUT_FILE"
else
  cp "$BUILT" "$OUT_FILE"
fi

SIZE="$(wc -c < "$OUT_FILE" | tr -d ' ')"
echo "Built $OUT_FILE ($SIZE bytes)"
