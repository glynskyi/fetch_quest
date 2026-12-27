const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const {select, checkCache} = require('./prepare.cjs');
const cases = require('./cases.json');
const template = fs.readFileSync(path.join(__dirname, 'typed.dart.in'), 'utf8');

test('each registered operation has one typed check and a documented source', () => {
  const {rows} = select(cases, template);
  assert.equal(rows.filter(c => !c.schema).length, 100);
  assert.equal(rows.length, 102);
  for (const c of rows) {
    assert.equal(new URL(c.docs).protocol, 'https:', c.id);
    assert.ok(c.name && c.probe.length && c.variables, c.id);
  }
});

test('targeted checks import only the requested operations and their sources', () => {
  const {rows, dart} = select(cases, template, 'anilist_union,countries');
  assert.deepEqual(rows.map(c => c.id), ['countries', 'anilist', 'anilist_union']);
  assert.match(dart, /anilist_union\.AnimeActivityKinds/);
  assert.doesNotMatch(dart, /earthdata|shopify|package:fetch_quest\//);
  assert.match(select(cases, template, 'earthdata').dart, /package:fetch_quest\//);
  assert.throws(() => select(cases, template, 'invalid'), /Unknown case/);
});

test('rejects duplicate IDs, unnamed or write operations and undeclared aliases', () => {
  const [a, b] = cases;
  const invalid = patch => () => select([a, {...b, ...patch}], template);
  assert.throws(invalid({id: a.id}), /duplicate ID/);
  assert.throws(invalid({url: a.url}), /schema alias/);
  assert.throws(invalid({schema: a.id}), /wrong URL/);
  assert.throws(invalid({headers: {Authorization: 'example'}}), /header/);
  assert.throws(invalid({probe: []}), /scalar probe/);
  assert.throws(invalid({variables: null}), /variables/);
  for (const query of ['query { x }', 'mutation M { write }', 'query A { x } mutation B { write }']) {
    assert.throws(invalid({query}), /named HTTPS query/);
  }
  assert.throws(() => select(cases, ''), /Unexpected typed check/);
  assert.throws(() => select(cases, template + template), /Unexpected typed check/);
});

test('a stale response cannot silently satisfy a new request with the same ID', () => {
  const [a] = cases;
  checkCache([a], [{...a, name: 'New name'}]);
  assert.throws(() => checkCache([a], []), /cached request/);
  for (const key of ['url', 'query', 'headers', 'schema', 'variables']) {
    assert.throws(() => checkCache([a], [{...a, [key]: 'changed'}]), /cached request/);
  }
});
