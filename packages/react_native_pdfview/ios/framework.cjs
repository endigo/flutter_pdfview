const {execFileSync} = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const {createHash} = require('node:crypto');
const download = require('../engine/fetch.cjs');
const manifest = require('../engine/prebuilt.json');

const name = 'FpvEngine';
const root = path.join(__dirname, 'Engine');
const output = path.join(root, name + '.xcframework');
const privacy = path.join(__dirname, 'PrivacyInfo.xcprivacy');
const fingerprint = createHash('sha256').update(fs.readFileSync(__filename))
  .update(JSON.stringify(manifest)).update(fs.readFileSync(privacy)).digest('hex');
const stamp = path.join(root, 'version');
if (fs.existsSync(output) && fs.existsSync(stamp) && fs.readFileSync(stamp, 'utf8') === fingerprint) {
  process.exit(0);
}
fs.mkdirSync(root, {recursive: true});
const temp = fs.mkdtempSync(path.join(root, 'build-'));
function xcrun(...args) {
  return execFileSync('xcrun', args, {encoding: 'utf8'});
}

function framework(platform, targets) {
  const folder = path.join(temp, platform, name + '.framework');
  fs.mkdirSync(folder, {recursive: true});
  const binary = path.join(folder, name);
  const files = targets.map(target => download(target, root));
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
  const built = path.join(temp, name + '.xcframework');
  xcrun('xcodebuild', '-create-xcframework', '-framework', device, '-framework', sim, '-output', built);
  fs.rmSync(output, {recursive: true, force: true});
  fs.renameSync(built, output);
  fs.writeFileSync(stamp, fingerprint);
} finally {
  fs.rmSync(temp, {recursive: true, force: true});
}
