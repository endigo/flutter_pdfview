#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.cargo/bin:$PATH"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PODS_BUILD_DIR/pdfview-rust}"
archives=()
for arch in $ARCHS; do
  case "$PLATFORM_NAME/$arch" in
    iphonesimulator/arm64) target=aarch64-apple-ios-sim ;;
    iphonesimulator/x86_64) target=x86_64-apple-ios ;;
    iphoneos/arm64) target=aarch64-apple-ios ;;
    *) echo "Unsupported platform: $PLATFORM_NAME/$arch" >&2; exit 1 ;;
  esac
  cargo rustc --locked --lib --profile native -j4 --target "$target" \
    --manifest-path "${PDFVIEW_RUST_DIR:-../../flutter_pdfview_rust/rust}/Cargo.toml" --crate-type staticlib
  archives+=("$CARGO_TARGET_DIR/$target/native/libflutter_pdfview_engine.a")
done
xcrun lipo -create "${archives[@]}" -output "$BUILT_PRODUCTS_DIR/libflutter_pdfview_engine.a"
