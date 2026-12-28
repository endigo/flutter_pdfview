#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tools="$ANDROID_HOME/build-tools/37.0.0"
out=example/android/app/build/outputs/apk
apk=$out/release/app-release.apk
test_apk=$out/androidTest/release/app-release-androidTest.apk
signer() {
  "$tools/apksigner" verify --print-certs "$1" | sed -n 's/.*certificate SHA-256 digest: //p'
}
key=$(signer "$apk")
test -n "$key"
test "$key" = "$(signer "$test_apk")"
for file in "$apk" "$test_apk"; do
  "$tools/zipalign" -c -P 16 4 "$file"
  metadata=$("$tools/aapt2" dump badging "$file")
  if grep -q '^application-debuggable' <<<"$metadata"; then
    echo "$file is debuggable" >&2
    exit 1
  fi
done
metadata=$("$tools/aapt2" dump badging "$apk")
grep -q "^package: name='dev.fpvtest.rnpdf'" <<<"$metadata"
grep -q "^native-code: 'arm64-v8a'$" <<<"$metadata"
manifest=$("$tools/aapt2" dump xmltree "$test_apk" --file AndroidManifest.xml)
grep -Fq 'package="dev.fpvtest.rnpdf.test"' <<<"$manifest"
grep -Eq 'targetPackage\([^)]+\)="dev\.fpvtest\.rnpdf"' <<<"$manifest"
grep -Fq '"dev.fpvtest.rnpdf.test.ReaderInstrumentation"' <<<"$manifest"
python3 - "$apk" "$test_apk" <<'PY'
from hashlib import sha256
from pathlib import Path
from sys import argv
from zipfile import ZipFile

path = Path(argv[1])
with ZipFile(path) as apk:
    assert apk.testzip() is None
    for name in ("demo.pdf", "demo-text.pdf", "demo-outline.pdf", "demo-rtl.pdf", "demo-protected.pdf"):
        asset = Path("../flutter_pdfview/example/assets") / name
        assert apk.read("assets/" + name) == asset.read_bytes()
    bundle = apk.read("assets/index.android.bundle")
    assert bundle.startswith(bytes.fromhex("c61fbc03c103191f")), "Missing Hermes bytecode"
    for name in (b"PdfExample", b"RNEnginePdfView", b"NativePdfText", b"demo-outline.pdf", b"action-", b"tab-",
                 b"searchText", b"copySelection", b"renderPage", b"getOutline", b"content://dev.fpvtest.rnpdf.documents"):
        assert name in bundle, name
    for library in ("libflutter_pdfview_engine.so", "libpdfview_jni.so"):
        info = apk.getinfo("lib/arm64-v8a/" + library)
        print(library, info.compress_size, "bytes in APK")
with ZipFile(argv[2]) as tests:
    assert tests.testzip() is None
    dex = tests.read("classes.dex")
    assert b"Ldev/fpvtest/rnpdf/test/ReaderInstrumentation;" in dex
    assert b"dispatchTouchEvent" in dex and b"UiAutomation" not in dex
    assert b"PixelCopy" in dex and b"FrameMetrics" in dex and b"FPVRN" in dex
for path in map(Path, argv[1:]):
    print(path, path.stat().st_size, "bytes")
    print("SHA-256", sha256(path.read_bytes()).hexdigest())
PY
