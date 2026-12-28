#!/usr/bin/env bash
set -euo pipefail

example=packages/flutter_pdfview/example
if [[ "$ENGINE" == rust ]]; then
  (cd "$example" && dart pub add 'flutter_pdfview_ios_rust:{"path":"../../flutter_pdfview_ios_rust"}')
fi
flutter pub get
if git diff --quiet -- pubspec.lock; then
  echo 'cacheable=true' >> "$GITHUB_OUTPUT"
fi

mkdir -p build
files=(Runner.app)
if [[ "$ENGINE" == rust ]]; then
  (
    cd packages/flutter_pdfview_rust/rust
    export IPHONEOS_DEPLOYMENT_TARGET=15.0 RUSTFLAGS='-C link-arg=-Wl,-headerpad_max_install_names -Cforce-unwind-tables=no'
    binary="$(cargo test --profile=native --locked --lib --target aarch64-apple-ios-sim \
      --target-dir "$GITHUB_WORKSPACE/.dart_tool/hooks_runner/shared/flutter_pdfview_ios_rust/build/cargo" \
      --no-run --message-format=json-render-diagnostics |
      jq -ers 'map(select(.profile.test and .executable) | .executable) |
        if length == 1 then .[0] else error("Expected one test executable") end')"
    cp "$binary" "$GITHUB_WORKSPACE/build/font-tests"
  )
  files+=(font-tests)
fi

(
  cd "$example"
  export FLUTTER_XCODE_ARCHS=arm64 FLUTTER_XCODE_ONLY_ACTIVE_ARCH=YES
  export FLUTTER_XCODE_GCC_GENERATE_DEBUGGING_SYMBOLS=NO
  for attempt in 1 2 3; do
    if flutter build ios --simulator --debug --no-pub -t integration_test/ios_simulator.dart \
      --dart-define=INTEGRATION_TEST_SHOULD_REPORT_RESULTS_TO_NATIVE=false \
      --dart-define=PDFVIEW_EXPECT_TEXT_LAYER=true --dart-define=PDFVIEW_EXPECT_PASSWORD_OPEN=true \
      --dart-define=PDFVIEW_ENGINE="$ENGINE" 2>&1 | tee "$RUNNER_TEMP/ios-build.log"; then
      break
    fi
    if [[ $attempt == 3 ]] || ! grep -qF 'No Xcode build settings have been found' "$RUNNER_TEMP/ios-build.log"; then
      exit 1
    fi
    echo "::warning::Xcode did not return build settings. Retrying."
  done
)

mv "$example/build/ios/iphonesimulator/Runner.app" build/
registrant="$example/ios/Runner/GeneratedPluginRegistrant.m"
test -s "$registrant"
if [[ "$ENGINE" == rust ]]; then
  test -s build/Runner.app/Frameworks/flutter_pdfview_engine.framework/flutter_pdfview_engine
  if grep -q FLTPDFViewFlutterPlugin "$registrant"; then
    echo "::error::PDFKit's plugin is registered as well"
    exit 1
  fi
else
  grep -q FLTPDFViewFlutterPlugin "$registrant"
fi
COPYFILE_DISABLE=1 tar -cf - -C build "${files[@]}" | zstd -T2 -f -o build/simulator.tar.zst
