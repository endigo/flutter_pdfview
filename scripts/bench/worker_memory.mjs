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

async function send(type, fields = {}) {
  reply = null;
  await self.onmessage({ data: { id: 1, type, ...fields } });
  assert.ok(reply.ok, JSON.stringify(reply));
  return reply;
}

await send('init');
const initial = heap();
const small = await send('open', { data: fixture });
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
