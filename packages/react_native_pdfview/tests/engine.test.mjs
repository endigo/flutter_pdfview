import assert from 'node:assert/strict';
import {mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test} from 'node:test';
import {spawnSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));

test('fetch rejects unknown targets before curl and verifies both cache and output offline', t => {
  const dir = mkdtempSync(join(tmpdir(), 'fpv-'));
  t.after(() => rmSync(dir, {recursive: true, force: true}));
  const data = Buffer.from('test engine');
  const target = 'aarch64-linux-android';
  const sha256 = {[target]: createHash('sha256').update(data).digest('hex')};
  writeFileSync(join(dir, 'prebuilt.json'), JSON.stringify({release: 'test', sha256}));
  writeFileSync(join(dir, 'fetch.cjs'), readFileSync(join(root, 'engine/fetch.cjs')));
  const out = join(dir, 'used.so');
  const cache = join(dir, 'cache');
  const run = name => spawnSync(process.execPath, ['fetch.cjs', name, out], {
    cwd: dir, encoding: 'utf8', env: {PATH: dir, PDFVIEW_OFFLINE: '1', PDFVIEW_CACHE_DIR: cache},
  });
  assert.match(run('unknown').stderr, /Unknown engine target/);
  mkdirSync(join(cache, 'test'), {recursive: true});
  const cached = join(cache, 'test', 'flutter_pdfview_engine-' + target + '.so');
  writeFileSync(cached, data);
  assert.equal(run(target).status, 0);
  writeFileSync(out, 'changed');
  assert.equal(run(target).status, 0);
  assert.deepEqual(readFileSync(out), data);
  writeFileSync(cached, 'corrupt');
  assert.match(run(target).stderr, /offline/);
});

test('offline-only Android libraries do not request internet access', () => {
  assert.doesNotMatch(readFileSync(join(root, 'android/src/main/AndroidManifest.xml'), 'utf8'),
    /android.permission.INTERNET/);
});
