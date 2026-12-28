const {execFileSync} = require('node:child_process');
const {createHash} = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {release, sha256} = require('./prebuilt.json');

const cache = path.resolve(process.env.PDFVIEW_CACHE_DIR ||
  path.join(os.homedir(), '.cache', 'react-native-pdfview'), release);

function download(target, output) {
  if (!Object.hasOwn(sha256, target)) throw Error('Unknown engine target: ' + target);
  const ext = target.includes('android') ? 'so' : 'dylib';
  const asset = `flutter_pdfview_engine-${target}.${ext}`;
  const file = path.join(cache, asset);
  const valid = name => fs.existsSync(name) &&
    createHash('sha256').update(fs.readFileSync(name)).digest('hex') === sha256[target];
  if (!valid(file)) {
    if (process.env.PDFVIEW_OFFLINE === '1') throw Error(`Missing or corrupt engine while offline: ${file}`);
    fs.mkdirSync(cache, {recursive: true});
    const tmp = file + '.' + process.pid;
    try {
      const url = `https://github.com/endigo/flutter_pdfview/releases/download/${release}/${asset}`;
      execFileSync('curl', ['--proto', '=https', '-fsSL', '--retry', '3', '-o', tmp, url]);
      if (!valid(tmp)) throw Error(`Wrong SHA-256 for ${asset}`);
      fs.renameSync(tmp, file);
    } finally {
      fs.rmSync(tmp, {force: true});
    }
  }
  if (!output) return file;
  if (!valid(output)) {
    fs.copyFileSync(file, output);
    if (!valid(output)) throw Error(`Wrong SHA-256 for ${output}`);
  }
  return output;
}

if (require.main === module) download(process.argv[2], process.argv[3]);
module.exports = download;
