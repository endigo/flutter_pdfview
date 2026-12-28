#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
node ios/framework.cjs
for platform in ios-arm64 ios-arm64_x86_64-simulator; do
  bundle=ios/Engine/FpvEngine.xcframework/$platform/FpvEngine.framework
  binary=$bundle/FpvEngine
  codesign -v "$bundle"
  plutil -lint "$bundle/PrivacyInfo.xcprivacy" "$bundle/Info.plist"
  test "$(plutil -extract CFBundlePackageType raw "$bundle/Info.plist")" = FMWK
  test "$(plutil -extract CFBundleExecutable raw "$bundle/Info.plist")" = FpvEngine
  min=$(plutil -extract MinimumOSVersion raw "$bundle/Info.plist")
  targets=arm64
  if [[ $platform == *simulator ]]; then targets="arm64 x86_64"; fi
  for arch in $targets; do
    otool -arch "$arch" -D "$binary" | grep -Fx '@rpath/FpvEngine.framework/FpvEngine'
    xcrun vtool -arch "$arch" -show-build "$binary" | awk -v limit="$min" '/minos/ { print; found=1; if ($2 > limit) exit 1 } END { if (!found) exit 1 }'
  done
done
