#!/usr/bin/env bash
# Installs a packed package in a new React Native app and builds it.
set -euo pipefail
package="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
platform=$2
work=${WORK_DIR:-$(mktemp -d)}
cd "$work"
npx --yes @react-native-community/cli@21.1.2 init PdfInstall --version 0.89.1 \
  --skip-git-init --pm npm
cd PdfInstall
cp "$package" package.tgz
npm install ./package.tgz
cat > App.tsx <<'EOF'
import React from 'react';
import {PdfView} from '@endigo/react-native-pdfview';

export default function App() {
  return <PdfView style={{flex: 1}} source={{asset: 'guide.pdf'}} onError={e => console.warn(e.message)} />;
}
EOF
echo '{"extends": "./tsconfig.json", "include": ["App.tsx"]}' > tsconfig.app.json
npx tsc --noEmit -p tsconfig.app.json
case "$platform" in
  android)
    cd android
    ./gradlew --no-daemon assembleRelease -PreactNativeArchitectures=arm64-v8a
    "${JAVA_HOME:+$JAVA_HOME/bin/}jar" tf app/build/outputs/apk/release/app-release.apk > files.txt
    grep -q lib/arm64-v8a/libflutter_pdfview_engine.so files.txt
    grep -q lib/arm64-v8a/libpdfview_jni.so files.txt
    test ! -e ../node_modules/@endigo/react-native-pdfview/android/build/engine
    ;;
  ios)
    npx react-native spm update
    xcodebuild -quiet -project ios/PdfInstall.xcodeproj -scheme PdfInstall -configuration Release \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath build ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build
    test -f build/Build/Products/Release-iphonesimulator/PdfInstall.app/Frameworks/FpvEngine.framework/FpvEngine
    ;;
esac
echo "Built a new $platform app with $(basename "$package")"
