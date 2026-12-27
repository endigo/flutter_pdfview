#!/usr/bin/env bash
set -euo pipefail

[[ "$FLUTTER_ARCHIVE" =~ ^[0-9a-f]{64}$ ]]
# Include file names and modes as well as contents. A rename can change the
# asset manifest without changing any of the file contents.
fingerprint() {
  set -e
  local paths=(packages pubspec.yaml pubspec.lock pubspec_overrides.yaml
    .cargo rust-toolchain rust-toolchain.toml .github/actions .github/workflows/ci.yml)
  if [[ "$ENGINE" == pdfkit ]]; then
    paths+=(':(exclude)packages/flutter_pdfview_rust/rust')
  fi
  git ls-files --stage -z -- "${paths[@]}"
  echo "$FLUTTER_ARCHIVE $RUNNER_ARCH"
  xcodebuild -version
  xcrun --sdk iphonesimulator --show-sdk-build-version
  if [[ "$ENGINE" == rust ]]; then
    rustc -vV
    cargo -V
  fi
}

digest="$(fingerprint | shasum -a 256 | cut -d ' ' -f1)"
key="simulator-$ENGINE-$digest"
profile=release
if [[ "$ENGINE" == rust && "$FAST" == true ]]; then
  profile=fast
fi
echo "release=$key-release"
echo "build=$key-$profile"
echo "artifact=simulator-$ENGINE-$GITHUB_RUN_ATTEMPT"
