// Run from the repository root with node after tool/build_wasm.sh.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const assets = 'packages/flutter_pdfview_rust/lib/src/engine/web/assets/';
const wasm = readFileSync(assets + 'flutter_pdfview_engine.wasm');
const fixture = readFileSync('packages/flutter_pdfview/example/assets/demo-text.pdf');
const MiB = 1 << 20;
let reply;
const self = { postMessage: value => { reply = value; } };
const context = vm.createContext({
  self, WebAssembly, TextEncoder, TextDecoder,
  fetch: async () => new Response(wasm),
});
vm.runInContext(readFileSync(assets + 'pdf_worker.js', 'utf8'), context);
const heap = () => vm.runInContext('memory.buffer.byteLength', context) / MiB;

async function request(type, fields = {}) {
  reply = null;
  await self.onmessage({ data: { id: 1, type, ...fields } });
  return reply;
}

async function send(type, fields) {
  const reply = await request(type, fields);
  assert.ok(reply.ok, reply.message);
  return reply;
}

await send('init');
const initial = heap();
const small = await send('open', { data: fixture });
// Run with node --wasm-max-mem-pages=512 to force a real allocator refusal.
if (process.execArgv.includes('--wasm-max-mem-pages=512')) {
  const peer = await send('open', { data: fixture });
  const render = { doc: small.doc, page: 0, scale: 1, width: 4096, height: 4096 };
  const failed = await request('render', render);
  assert.equal(failed.ok, false);
  assert.ok(!failed.trapped, failed.message);
  assert.match(failed.message, /render.*67108864/);
  for (const { doc } of [small, peer]) {
    assert.match((await send('pageText', { doc, page: 0 })).json, /Alpha/);
    const tile = await send('render', { ...render, doc, width: 16, height: 16 });
    assert.equal(tile.pixels.byteLength, 1024);
    await send('close', { doc });
  }
  console.log('64 MiB output refused in a 32 MiB heap, both documents still render');
  process.exit(0);
}

const padded = new Uint8Array(257 * MiB);
padded.set(fixture);
const large = await send('open', { data: padded.buffer });
const peak = heap();
assert.ok(peak >= 257 && peak < 514);
assert.match((await send('pageText', { doc: large.doc, page: 0 })).json, /Alpha/);
await send('close', { doc: large.doc });
assert.match((await send('pageText', { doc: small.doc, page: 0 })).json, /Alpha/);
await send('close', { doc: small.doc });
assert.equal(heap(), initial);
console.log('Wasm heap MiB', initial, peak, heap());
for (let cycle = 0; cycle < 200; cycle++) {
  const doc = await send('open', { data: fixture });
  await send('pageText', { doc: doc.doc, page: 0 });
  await send('close', { doc: doc.doc });
}
console.log('After 200 small open/read/close cycles', heap(), 'MiB');
