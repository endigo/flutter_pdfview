#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
engine=../../flutter_pdfview_rust/rust
out=build/engine/arm64-v8a
case "$(uname -s)" in
  Darwin) host=darwin-x86_64 ;;
  Linux) host=linux-x86_64 ;;
  *) echo "Unsupported NDK host" >&2; exit 1 ;;
esac
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/build/cargo}"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$ANDROID_HOME/ndk/$1/toolchains/llvm/prebuilt/$host/bin/aarch64-linux-android24-clang"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS="-C link-arg=-Wl,-z,max-page-size=16384"
cargo build -j4 --locked --profile native --target aarch64-linux-android --manifest-path "$engine/Cargo.toml"
mkdir -p "$out"
cp "$CARGO_TARGET_DIR/aarch64-linux-android/native/libflutter_pdfview_engine.so" "$out/"
"$CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER" -O2 -Wall -Werror -fPIC -shared \
  -Wl,-z,max-page-size=16384,-z,defs -I"$engine/include" src/main/cpp/engine.c \
  -L"$out" -lflutter_pdfview_engine -ljnigraphics -o "$out/libpdfview_jni.so"
