// Run with node tests/wasm.mjs after ../tool/build_wasm.sh.
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';

const built = readFileSync('target/wasm32-unknown-unknown/release/flutter_pdfview_engine.wasm');
const wasm = readFileSync('../lib/src/engine/web/assets/flutter_pdfview_engine.wasm');
const module = new WebAssembly.Module(wasm);
assert.ok(wasm.length <= built.length);
assert.deepEqual(WebAssembly.Module.exports(module), WebAssembly.Module.exports(new WebAssembly.Module(built)));
assert.deepEqual(WebAssembly.Module.imports(module), []);
const api = new WebAssembly.Instance(module).exports;
assert.equal(api.fpv_abi_version(), 5);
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
assert.equal(api.fpv_snapshot_path(password, 7, 0, 0, 0), -7);
assert.equal(api.fpv_open_snapshot(1, password, 7), -5);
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
  assert.equal(api.fpv_render(damaged, 0, 1, 0, 0, 128, 128, 0, 0, tile, tileSize), 0);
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
      assert.equal(api.fpv_render(doc, page, 0.125, 0, 0, 128, 128, dark, 0, tile, tileSize), 0);
      assert.equal(new Uint8Array(api.memory.buffer)[tile + 3], 255);
    }
    pages++;
  }
  api.fpv_close(doc);
  assert.equal(api.fpv_page_count(doc), -5);
}
// Without system fonts, letters that no font has still show, as boxes.
const objects = [
  '<< /Type /Catalog /Pages 2 0 R /AcroForm << /DR << /Font << /Helv 5 0 R >> >> >> >>',
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Annots [4 0 R] >>',
  '<< /Type /Annot /Subtype /Widget /FT /Tx /Rect [10 40 90 60] /DA (/Helv 12 Tf 0 g) /V <FEFF041604430439> >>',
  '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>',
];
function pdf(objects) {
  let file = '%PDF-1.7\n';
  const offsets = objects.map((body, i) => {
    const offset = file.length;
    file += (i + 1) + ' 0 obj\n' + body + '\nendobj\n';
    return offset;
  });
  const xref = file.length;
  file += 'xref\n0 ' + (objects.length + 1) + '\n0000000000 65535 f \n';
  file += offsets.map(offset => String(offset).padStart(10, '0') + ' 00000 n \n').join('');
  file += 'trailer\n<< /Size ' + (objects.length + 1) + ' /Root 1 0 R >>\nstartxref\n' + xref + '\n%%EOF\n';
  return Buffer.from(file, 'ascii');
}
const formBytes = pdf(objects);
const formPtr = copy(formBytes);
const formDoc = api.fpv_open(formPtr, formBytes.length, 0, 0);
api.fpv_free(formPtr, formBytes.length);
assert.ok(formDoc > 0);
assert.equal(api.fpv_render(formDoc, 0, 1, 0, 0, 128, 128, 0, 0, tile, tileSize), 0);
const pixels = new Uint8Array(api.memory.buffer, tile, tileSize);
let dark = 0;
for (let y = 40; y < 60; y++) {
  for (let x = 12; x < 60; x++) if (pixels[(y * 128 + x) * 4] < 128) dark++;
}
assert.ok(dark > 20, 'field value is visible');
api.fpv_close(formDoc);

api.fpv_free(tile, tileSize);
api.fpv_free(outputs, 8);
api.fpv_free(password, 7);
// The worker script that ships with the package, as pages of this and earlier versions use it.
const replies = [];
const worker = { postMessage: reply => replies.push(reply) };
new Function('self', readFileSync('../lib/src/engine/web/assets/pdf_worker.js', 'utf8'))(worker);
const ask = async message => {
  await worker.onmessage({ data: { id: 1, ...message } });
  const reply = replies.pop();
  assert(reply.ok, JSON.stringify(reply));
  return reply;
};
await ask({ type: 'init', wasmUrl: 'data:application/wasm;base64,' + wasm.toString('base64') });
const demo = new Uint8Array(readFileSync(`${assets}/demo-text.pdf`));
const { doc } = await ask({ type: 'open', data: demo.buffer });
const packed = await ask({ type: 'pageText', doc, page: 0, packed: true });
const { text, boxes } = JSON.parse((await ask({ type: 'pageText', doc, page: 0 })).json);
assert.equal(packed.text, text);
assert.deepEqual(new Float32Array(packed.edges), Float32Array.from(boxes));

// Fonts that the app supplies. squares.ttf draws 中, 글, 한, ก and ข as squares.
const korean = 1 << 10;
const thai = 1 << 5;
const squares = readFileSync('tests/fixtures/squares.ttf');
const page = pdf([
  '<< /Type /Catalog /Pages 2 0 R >>',
  '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
  '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Contents 4 0 R /Resources << /Font << /F 5 0 R >> >> >>',
  '<< /Length 36 >> stream\nBT /F 40 Tf 5 40 Td <D55CAE00> Tj ET\nendstream',
  '<< /Type /Font /Subtype /Type0 /BaseFont /Batang /Encoding /UniKS-UTF16-H /DescendantFonts [6 0 R] >>',
  '<< /Type /Font /Subtype /CIDFontType0 /BaseFont /Batang /CIDSystemInfo << /Registry (Adobe) /Ordering (Korea1) /Supplement 1 >> /FontDescriptor << /Type /FontDescriptor /FontName /Batang /Flags 6 >> >>',
]);
const refused = async message => {
  await worker.onmessage({ data: { id: 1, ...message } });
  const reply = replies.pop();
  assert(!reply.ok && !reply.trapped, JSON.stringify(reply));
};
const darkness = async document => {
  const { pixels } = await ask({ type: 'render', doc: document, page: 0, scale: 1, x: 0, y: 0, width: 100, height: 100, flags: 0 });
  return new Uint8Array(pixels).filter((value, i) => i % 4 === 0 && value < 128).length;
};
const load = (bytes, fonts) => ask({ type: 'open', data: new Uint8Array(bytes).buffer, fonts });
assert.equal((await load(page)).missingFonts, 0, 'nothing is looked for unless fonts are offered');
assert.equal((await load(formBytes, korean)).missingFonts, 0);
const waiting = await load(page, korean | thai);
assert.equal(waiting.missingFonts, korean);
assert.equal(await darkness(waiting.doc), 0);
const addFont = (bytes, fonts) => ({ type: 'addFont', data: new Uint8Array(bytes).buffer, fonts });
await refused(addFont(Buffer.from('wOF2 font'), korean));
await refused(addFont(squares, 1 << 3));
await refused({ type: 'refreshFonts', doc: 12345 });
await ask(addFont(squares, korean));
assert.equal((await ask({ type: 'refreshFonts', doc: waiting.doc })).missingFonts, 0);
assert(await darkness(waiting.doc) > 1500, 'the page shows its text');
assert.equal((await load(page, korean)).missingFonts, 0);
console.log('Verified zero imports and', pages, 'pages');
