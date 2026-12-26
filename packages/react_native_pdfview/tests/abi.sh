#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
engine=../flutter_pdfview_rust/rust
assets=../flutter_pdfview/example/assets
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/build/cargo}"
cargo build --manifest-path "$engine/Cargo.toml" --locked -j4
dir="$CARGO_TARGET_DIR/debug"
cc -Wall -Werror -D_GNU_SOURCE -I"$engine/include" tests/abi.c -L"$dir" \
  -lflutter_pdfview_engine -Wl,-rpath,"$dir" -pthread -o "$dir/test-pdfview"
copy=$(mktemp "$dir/sample.XXXXXX")
cp "$assets/demo-text.pdf" "$copy"
"$dir/test-pdfview" "$copy" "$assets/demo-protected.pdf"
