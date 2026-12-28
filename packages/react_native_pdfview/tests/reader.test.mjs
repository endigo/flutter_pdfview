import assert from 'node:assert/strict';
import {test} from 'node:test';
import {linkAt, Requests, validPage} from '../src/reader.ts';

test('the last annotation wins and right and bottom edges are excluded', () => {
  const links = [{page: 1, rect: [0, 0, 20, 40]}, {uri: 'https://example.com', rect: [2, 3, 10, 10]}];
  assert.equal(linkAt(links, {x: 2, y: 3}), links[1]);
  assert.equal(linkAt(links, {x: 10, y: 5}), links[0]);
  assert.equal(linkAt(links, {x: 0, y: 40}), undefined);
});

test('queries can finish in any order, including after a document change', async () => {
  const requests = new Requests();
  const ids = [];
  const first = requests.read(id => ids.push(id));
  const second = requests.read(id => ids.push(id));
  requests.receive({requestId: ids[1], value: '["oak"]'});
  assert.deepEqual(await second, ['oak']);
  requests.cancel();
  requests.receive({requestId: ids[0], value: '[]'});
  await assert.rejects(first, {code: 'cancelled'});
  await assert.rejects(requests.read(id => requests.receive({requestId: id, code: 'argument'})), {code: 'argument'});
  assert.ok(validPage(0));
  for (const page of [-1, 2.3, Infinity, 2 ** 31]) assert.ok(!validPage(page));
});

import {encodeSource} from '../src/source.ts';

test('byte and base64 sources are equivalent, including padding and chunk boundaries', () => {
  for (const n of [0, 1, 2, 3, 4, 70001]) {
    const bytes = Uint8Array.from({length: n}, (_, i) => i * 127);
    const base64 = Buffer.from(bytes).toString('base64');
    assert.equal(encodeSource(bytes), encodeSource({base64}));
    assert.equal(encodeSource({bytes}), encodeSource('data:application/pdf;base64,' + base64));
  }
  assert.equal(encodeSource({asset: 'book/a b.pdf'}), encodeSource('asset:///book/a%20b.pdf'));
});

test('headers are canonical for cache keys and credentials partition the cache', () => {
  const uri = 'https://example.com/doc';
  const a = encodeSource({uri, cache: true, headers: {Z: 'z', Authorization: 'a'}});
  assert.equal(a, encodeSource({uri, headers: {authorization: 'a', z: 'z'}, cache: true}));
  assert.notEqual(a, encodeSource({uri, cache: true, headers: {Z: 'z', Authorization: 'b'}}));
  assert.equal(encodeSource({uri: 'content://files/1'}), encodeSource('content://files/1'));
});

import {advance, findMatches, selectAt} from '../src/text.ts';

function page(text) {
  let line = 0;
  const boxes = [];
  for (let i = 0; i < text.length; i++) {
    if (text[i] === '\n') { line++; boxes.push(0, 0, 0, 0); }
    else boxes.push(i * 8, line * 15, i * 8 + 8, line * 15 + 12);
  }
  return {text, boxes};
}

test('full folds, ligatures and multiline matches keep original UTF-16 offsets', async () => {
  const pages = ['📕 Straße\n   ﬃnal', 'STRASSE final', 'Straße ﬃnal'];
  const find = (q, caseSensitive = false) => findMatches(pages.length, q, {caseSensitive},
    async i => page(pages[i]), () => {});
  const result = await find('strasse ffinal');
  assert.equal(result.matches.length, 2);
  const first = result.matches[0];
  assert.equal(first.start, 3);
  assert.equal(first.text, 'Straße\n   ﬃnal');
  assert.equal(first.rects.length, 2);
  assert.equal(advance(result, -1).current, 1);
  assert.equal(advance(advance(result, 1), 1).current, 0);
  assert.equal((await find('strasse', true)).current, -1);
  assert.equal((await find('')).matches.length, 0);
  assert.equal((await find('s')).matches.filter(m => m.text === 'ß').length, 2);
});

test('selection ignores empty paper, expands words and drags either handle', () => {
  const data = page('Alpha Beta\nGamma');
  const at = (x, y = 6) => ({page: 4, x, y});
  assert.equal(selectAt(data, at(25, 200), 'word'), undefined);
  const word = selectAt(data, at(60), 'word');
  assert.equal(word.text, 'Beta');
  assert.deepEqual(word.rects, [[48, 0, 80, 12]]);
  const earlier = selectAt(data, at(4), 'start', word);
  assert.equal(earlier.text, 'Alpha Beta');
  const later = selectAt(data, at(128, 24), 'end', earlier);
  assert.equal(later.text, data.text);
  assert.equal(later.rects.length, 2);
  const emoji = selectAt(page('A 📕'), at(19), 'word');
  assert.equal(emoji.text, '📕');
});

test('replaced searches stop before fetching another page', async () => {
  let cancelled = false;
  let reads = 0;
  await assert.rejects(findMatches(100, 'a', {}, async () => {
    reads++;
    cancelled = true;
    return page('a');
  }, () => { if (cancelled) throw new Error('cancelled'); }), /cancelled/);
  assert.equal(reads, 1);
});

test('raw strings cannot become request objects and local URIs ignore HTTP options', () => {
  for (const uri of ['{book}.pdf', '{"kind":"http","uri":"https://example.org"}', 'content://files/1']) {
    const raw = {kind: 'raw', uri};
    assert.deepEqual(JSON.parse(encodeSource(uri)), raw);
    assert.deepEqual(JSON.parse(encodeSource({uri, cache: true, headers: {a: 'v'}})), raw);
  }
  assert.equal(JSON.parse(encodeSource({uri: 'HTTPS://example.com'})).kind, 'http');
});

test('case-sensitive search expands ligatures without folding case', async () => {
  const find = q => findMatches(1, q, {caseSensitive: true}, async () => page('ﬁnal ﬃ ﬀ ﬂ ﬄ ﬅ ﬆ'), () => {});
  assert.equal((await find('final ffi ff fl ffl st st')).matches.length, 1);
  assert.equal((await find('Final')).matches.length, 0);
});
