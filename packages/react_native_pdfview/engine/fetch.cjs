const {execFileSync} = require('node:child_process');
const {createHash} = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const {release, sha256} = require('./prebuilt.json');

function download(target, cache) {
  const ext = target.includes('android') ? 'so' : 'dylib';
  const asset = `flutter_pdfview_engine-${target}.${ext}`;
  const file = path.join(cache, asset);
  const valid = name => fs.existsSync(name) &&
    createHash('sha256').update(fs.readFileSync(name)).digest('hex') === sha256[target];
  if (!valid(file)) {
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
  return file;
}

if (require.main === module) {
  const [target, cache, output] = process.argv.slice(2);
  fs.copyFileSync(download(target, cache), output);
}
module.exports = download;
