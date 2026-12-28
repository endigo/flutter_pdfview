#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source tests/host-engine.sh
assets="$PWD/../flutter_pdfview/example/assets"
cc -Wall -Werror -D_GNU_SOURCE -Iengine tests/abi.c -L"$dir" \
  -lflutter_pdfview_engine -Wl,-rpath,"$dir" -pthread -o "$dir/test-pdfview"
cd "$dir"
./test-pdfview "$assets/demo-text.pdf" "$assets/demo-protected.pdf"
