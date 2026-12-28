#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
npm pack --pack-destination "$scratch"
tar -xzf "$scratch"/*.tgz -C "$scratch"

(
  cd "$scratch/package"
  test -f RNPdfView.podspec
  test -f engine/flutter_pdfview_engine.h
  test -f ios/EngineABI/module.modulemap
  test -f ios/ReaderAPI/module.modulemap
  test -f ios/Bridge/RNEnginePdfView.mm
  test -f ios/Bridge/Reader.m
  test -f ios/PrivacyInfo.xcprivacy
  manifest() {
    swift package --package-path ios --manifest-cache none dump-package >/dev/null
  }
  manifest
  for slice in ios-arm64 ios-arm64_x86_64-simulator; do
    binary="ios/Engine/FpvEngine.xcframework/$slice/FpvEngine.framework/FpvEngine"
    cp "$binary" original
    printf damaged >> "$binary"
    if manifest 2>failure.log; then
      echo "Package.swift accepted a damaged $slice engine" >&2
      exit 1
    fi
    grep -Fq "Wrong SHA-256 for FpvEngine $slice" failure.log
    echo "Rejected damaged $slice engine"
    mv original "$binary"
  done
)

cd example
npx react-native spm sync
generated=ios/build/generated
grep -F 'libs/RNPdfView' "$generated/autolinking/Package.swift"
grep -F RNEnginePdfView "$generated/ios/ReactCodegen/RCTThirdPartyComponentsProvider.mm"
grep -F RNPdfText "$generated/ios/ReactCodegen/RCTModuleProviders.mm"
