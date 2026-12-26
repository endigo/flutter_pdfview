#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tools="$ANDROID_HOME/build-tools/37.0.0"
apk=example/android/app/build/outputs/apk/release/app-release.apk
"$tools/apksigner" verify "$apk"
"$tools/zipalign" -c -P 16 4 "$apk"
metadata=$("$tools/aapt2" dump badging "$apk")
grep -q "^package: name='dev.fpvtest.rnpdf'" <<<"$metadata"
grep -q "^native-code: 'arm64-v8a'$" <<<"$metadata"
if grep -q '^application-debuggable' <<<"$metadata"; then
  echo "The APK is debuggable" >&2
  exit 1
fi
python3 - "$apk" <<'PY'
from hashlib import sha256
from pathlib import Path
from sys import argv
from zipfile import ZipFile

path = Path(argv[1])
with ZipFile(path) as apk:
    assert apk.testzip() is None
    for name in ("demo.pdf", "demo-text.pdf"):
        asset = Path("../flutter_pdfview/example/assets") / name
        assert apk.read("assets/" + name) == asset.read_bytes()
    bundle = apk.read("assets/index.android.bundle")
    assert bundle.startswith(bytes.fromhex("c61fbc03c103191f")), "Missing Hermes bytecode"
    for name in (b"PdfExample", b"RNEnginePdfView", b"NativePdfText", b"demo-outline.pdf"):
        assert name in bundle, name
    for library in ("libflutter_pdfview_engine.so", "libpdfview_jni.so"):
        info = apk.getinfo("lib/arm64-v8a/" + library)
        print(library, info.compress_size, "bytes in APK")
print(path, path.stat().st_size, "bytes")
print("SHA-256", sha256(path.read_bytes()).hexdigest())
PY
