#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
case "$(uname -s)" in
  Darwin) host=darwin-x86_64 ;;
  Linux) host=linux-x86_64 ;;
  *) echo "Unsupported NDK host" >&2; exit 1 ;;
esac
bin="$1/toolchains/llvm/prebuilt/$host/bin"
dest=$2
abis=${3:-arm64-v8a,armeabi-v7a,x86_64}
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/build/cargo}"
for abi in arm64-v8a armeabi-v7a x86_64; do
  out="$dest/$abi"
  if [[ ",$abis," != *",$abi,"* ]]; then
    rm -f "$out/libflutter_pdfview_engine.so" "$out/libpdfview_jni.so"
    continue
  fi
  case "$abi" in
    arm64-v8a) target=aarch64-linux-android ;;
    armeabi-v7a) target=armv7-linux-androideabi ;;
    x86_64) target=x86_64-linux-android ;;
  esac
  mkdir -p "$out"
  cc="$bin/${target/armv7-/armv7a-}24-clang"
  lib=libflutter_pdfview_engine.so
  if [[ ${PDFVIEW_BUILD_FROM_SOURCE:-0} == 1 ]]; then
    key=$(echo "$target" | tr '[:lower:]-' '[:upper:]_')
    export "CARGO_TARGET_${key}_LINKER=$cc"
    export "CARGO_TARGET_${key}_RUSTFLAGS=-C link-arg=-Wl,-z,max-page-size=16384"
    cargo build -j4 --locked --profile native --target "$target" \
      --manifest-path "${PDFVIEW_RUST_DIR:-../../flutter_pdfview_rust/rust}/Cargo.toml"
    cp "$CARGO_TARGET_DIR/$target/native/$lib" "$out/"
  else
    node ../engine/fetch.cjs "$target" "$out/$lib"
  fi
  "$cc" -O2 -Wall -Werror -fPIC -shared -Wl,-z,max-page-size=16384,-z,defs \
    -D__ANDROID_UNAVAILABLE_SYMBOLS_ARE_WEAK__ -I../engine src/main/cpp/engine.c \
    -L"$out" -lflutter_pdfview_engine -ljnigraphics -landroid \
    -o "$out/libpdfview_jni.so"
done
