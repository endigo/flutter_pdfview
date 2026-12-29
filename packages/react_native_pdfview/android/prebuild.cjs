const {execFileSync} = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const version = '28.2.13676358';
const sdk = process.env.ANDROID_HOME || path.join(os.homedir(), 'Library/Android/sdk');
const ndk = path.join(sdk, 'ndk', version);
const output = path.join(__dirname, 'prebuilt');

if (!fs.existsSync(ndk)) throw Error(`Install NDK ${version} or set ANDROID_HOME`);
const temp = fs.mkdtempSync(path.join(__dirname, 'build-'));
try {
  execFileSync('bash', [path.join(__dirname, 'build-engine.sh'), ndk, temp], {stdio: 'inherit'});
  fs.chmodSync(temp, 0o755);
  fs.rmSync(output, {recursive: true, force: true});
  fs.renameSync(temp, output);
} finally {
  fs.rmSync(temp, {recursive: true, force: true});
}
