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
