#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
cmp engine/prebuilt.json ../flutter_pdfview_rust/prebuilt.json
cmp engine/flutter_pdfview_engine.h ../flutter_pdfview_rust/rust/include/flutter_pdfview_engine.h
dir="$PWD/build/host"
mkdir -p "$dir"
arch=$(uname -m)
if [[ "$arch" == arm64 ]]; then arch=aarch64; fi
lib="$dir/libflutter_pdfview_engine.dylib"
node engine/fetch.cjs "$arch-apple-darwin" "$dir" "$lib"
install_name_tool -id "$lib" "$lib"
codesign --force -s - "$lib"
