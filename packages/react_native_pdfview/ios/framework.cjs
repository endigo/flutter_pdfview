const {execFileSync} = require('node:child_process');
const {createHash} = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const download = require('../engine/fetch.cjs');
const manifest = require('../engine/prebuilt.json');

const name = 'FpvEngine';
const output = path.join(__dirname, 'Engine');
const privacy = path.join(__dirname, 'PrivacyInfo.xcprivacy');
const temp = fs.mkdtempSync(path.join(__dirname, 'build-'));
function xcrun(...args) {
  return execFileSync('xcrun', args, {encoding: 'utf8'});
}

function engine(target) {
  if (process.env.PDFVIEW_BUILD_FROM_SOURCE !== '1') return download(target);
  const crate = process.env.PDFVIEW_RUST_DIR || path.resolve(__dirname, '../../flutter_pdfview_rust/rust');
  const build = path.resolve(process.env.CARGO_TARGET_DIR || path.join(__dirname, '../build/cargo'));
  execFileSync('cargo', ['build', '--locked', '--lib', '--profile', 'native', '-j4',
    '--target', target, '--target-dir', build, '--manifest-path', path.join(crate, 'Cargo.toml')],
    {stdio: 'inherit', env: {...process.env, IPHONEOS_DEPLOYMENT_TARGET: '15.1'}});
  return path.join(build, target, 'native', 'libflutter_pdfview_engine.dylib');
}

function framework(platform, targets) {
  const folder = path.join(temp, platform, name + '.framework');
  fs.mkdirSync(folder, {recursive: true});
  const binary = path.join(folder, name);
  const files = targets.map(engine);
  xcrun('lipo', '-create', ...files, '-output', binary);
  fs.chmodSync(binary, 0o755);
  const versions = [...xcrun('vtool', '-show-build', binary).matchAll(/minos\s+([\d.]+)/g)];
  const minimum = versions.map(match => match[1]).sort((a, b) =>
    a.localeCompare(b, 'en', {numeric: true})).pop();
  if (!minimum || minimum.localeCompare('15.1', 'en', {numeric: true}) > 0) {
    throw Error('Unexpected engine deployment target: ' + minimum);
  }
  xcrun('install_name_tool', '-id', `@rpath/${name}.framework/${name}`, binary);
  const info = {
    CFBundleExecutable: name, CFBundleName: name, CFBundlePackageType: 'FMWK',
    CFBundleIdentifier: 'dev.fpv.engine', CFBundleInfoDictionaryVersion: '6.0',
    CFBundleShortVersionString: manifest.release.split('-v').pop(), CFBundleVersion: '1',
    CFBundleSupportedPlatforms: [platform], MinimumOSVersion: minimum,
  };
  const plist = path.join(folder, 'Info.plist');
  fs.writeFileSync(plist, JSON.stringify(info));
  execFileSync('plutil', ['-convert', 'xml1', plist]);
  fs.copyFileSync(privacy, path.join(folder, 'PrivacyInfo.xcprivacy'));
  execFileSync('codesign', ['--force', '--sign', '-', '--timestamp=none', folder]);
  return folder;
}

try {
  const device = framework('iPhoneOS', ['aarch64-apple-ios']);
  const sim = framework('iPhoneSimulator', ['aarch64-apple-ios-sim', 'x86_64-apple-ios']);
  const prepared = path.join(temp, 'Engine');
  const built = path.join(prepared, name + '.xcframework');
  fs.mkdirSync(prepared);
  xcrun('xcodebuild', '-create-xcframework', '-framework', device, '-framework', sim, '-output', built);
  const checksums = {};
  for (const slice of ['ios-arm64', 'ios-arm64_x86_64-simulator']) {
    const binary = path.join(built, slice, name + '.framework', name);
    checksums[slice] = createHash('sha256').update(fs.readFileSync(binary)).digest('hex');
  }
  fs.writeFileSync(path.join(prepared, 'sha256.json'), JSON.stringify(checksums));
  fs.rmSync(output, {recursive: true, force: true});
  fs.renameSync(prepared, output);
} finally {
  fs.rmSync(temp, {recursive: true, force: true});
}
