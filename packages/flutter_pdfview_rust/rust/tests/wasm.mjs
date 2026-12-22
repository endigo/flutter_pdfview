// Run with node tests/wasm.mjs after building wasm32-unknown-unknown in release.
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';

const module = new WebAssembly.Module(
  readFileSync('target/wasm32-unknown-unknown/release/flutter_pdfview_engine.wasm'),
);
assert.deepEqual(WebAssembly.Module.imports(module), []);
const api = new WebAssembly.Instance(module).exports;
assert.equal(api.fpv_abi_version(), 3);
assert.equal(api.fpv_open(api.memory.buffer.byteLength, 10, 0, 0), -5);

function copy(bytes) {
  const ptr = api.fpv_alloc(bytes.length);
  assert.ok(ptr);
  new Uint8Array(api.memory.buffer, ptr, bytes.length).set(bytes);
  return ptr;
}

assert.equal(api.fpv_alloc((512 << 20) + 1), 0);
assert.equal(api.fpv_open_buffer(0, (512 << 20) + 1, 0, 0), -6);

const password = copy(Buffer.from('hunter2'));
const outputs = api.fpv_alloc(8);
const tileSize = 128 * 128 * 4;
const tile = api.fpv_alloc(tileSize);

function json(call, ...args) {
  assert.equal(call(...args, outputs, outputs + 4), 0);
  const [ptr, len] = new Uint32Array(api.memory.buffer, outputs, 2);
  const value = JSON.parse(new TextDecoder().decode(new Uint8Array(api.memory.buffer, ptr, len)));
  api.fpv_free(ptr, len);
  return value;
}

const assets = '../../flutter_pdfview/example/assets';
// Equal-length substitutions preserve xref and stream offsets.
const source = readFileSync(assets + '/demo-text.pdf', 'ascii');
function modified(from, to) {
  assert.equal(from.length, to.length);
  assert.ok(source.includes(from));
  const bytes = Buffer.from(source.replace(from, to));
  const ptr = copy(bytes);
  const doc = api.fpv_open(ptr, bytes.length, 0, 0);
  api.fpv_free(ptr, bytes.length);
  return doc;
}
assert.equal(modified('4 0 R 6 0 R 8 0 R', '2 0 R 2 0 R 2 0 R'), -1);
// Damaged pages are still drawn.
for (const damaged of [
  modified('612 792', '000 792'),
  modified('612 792', 'NaN 792'),
  modified('72 720 Td', '72 NaN Td'),
]) {
  assert.ok(damaged > 0);
  json(api.fpv_page_text, damaged, 0);
  assert.equal(api.fpv_render(damaged, 0, 1, 0, 0, 128, 128, 0, tile, tileSize), 0);
  api.fpv_close(damaged);
}

let pages = 0;
for (const file of readdirSync(assets).filter(name => name.endsWith('.pdf'))) {
  const data = readFileSync(assets + '/' + file);
  const ptr = copy(data);
  let doc = file === 'demo-protected.pdf'
    ? api.fpv_open(ptr, data.length, 0, 0)
    : api.fpv_open_buffer(ptr, data.length, 0, 0);
  if (file === 'demo-protected.pdf') {
    assert.equal(doc, -2);
    assert.equal(api.fpv_open(ptr, data.length, password, 6), -3);
    doc = api.fpv_open(ptr, data.length, password, 7);
  }
  api.fpv_free(ptr, data.length);
  if (file === 'corrupted.pdf') {
    assert.equal(doc, -1);
    continue;
  }
  assert.ok(doc > 0, file);
  const count = api.fpv_page_count(doc);
  assert.ok(count > 0);
  const sizes = api.fpv_alloc(count * 8);
  assert.equal(api.fpv_page_sizes(doc, sizes, count * 2), count * 2);
  api.fpv_free(sizes, count * 8);
  const outline = json(api.fpv_outline, doc);
  assert.ok(Array.isArray(outline));
  if (file === 'demo-outline.pdf') assert.equal(outline[1].children[1].title, 'Growth rings');
  for (let page = 0; page < count; page++) {
    const { text, boxes } = json(api.fpv_page_text, doc, page);
    assert.equal(boxes.length, text.length * 4);
    const links = json(api.fpv_page_links, doc, page);
    assert.ok(Array.isArray(links));
    if (file === 'demo-text.pdf' && page === 0) assert.equal(text, 'Alpha searchable Beta');
    if (file === 'demo-link.pdf' && page === 2) assert.equal(links[0].page, 4);
    for (const dark of [0, 1]) {
      assert.equal(api.fpv_render(doc, page, 0.125, 0, 0, 128, 128, dark, tile, tileSize), 0);
      assert.equal(new Uint8Array(api.memory.buffer)[tile + 3], 255);
    }
    pages++;
  }
  api.fpv_close(doc);
  assert.equal(api.fpv_page_count(doc), -5);
}
api.fpv_free(tile, tileSize);
api.fpv_free(outputs, 8);
api.fpv_free(password, 7);
console.log('Verified zero imports and', pages, 'pages');
