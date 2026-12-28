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
    assert.equal(encodeSource({bytes}), 'data:application/pdf;base64,' + base64);
  }
  assert.equal(encodeSource({asset: 'book/a b.pdf'}), 'asset:///book/a%20b.pdf');
});

test('headers are canonical for cache keys and credentials partition the cache', () => {
  const uri = 'https://example.com/doc';
  const a = encodeSource({uri, cache: true, headers: {Z: 'z', Authorization: 'a'}});
  assert.equal(a, encodeSource({uri, headers: {authorization: 'a', z: 'z'}, cache: true}));
  assert.notEqual(a, encodeSource({uri, cache: true, headers: {Z: 'z', Authorization: 'b'}}));
  assert.equal(encodeSource({uri: 'content://files/1'}), 'content://files/1');
});
