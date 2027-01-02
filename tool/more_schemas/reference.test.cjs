const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');
const g = require('graphql');
const {sourceUrl, checkRegistry, bytes, expected, accessors} = require('./reference.cjs');
const rows = require('./cases.json');

test('the SDL registry is complete and distinct from the original APIs', () => {
  checkRegistry();
  assert.throws(() => checkRegistry(rows.slice(1)), /Incomplete SDL registry/);
  for (const key of ['shape', 'sha256', 'id', 'source']) {
    const changed = rows.map(r => ({...r}));
    changed[0][key] = changed[1][key];
    assert.throws(() => checkRegistry(changed), /Duplicate/);
  }
  const changed = rows.map(r => ({...r}));
  changed[0].shape = require('./original.json').countries[0];
  assert.throws(() => checkRegistry(changed), /Duplicate/);
});

test('the README badge counts distinct schemas, not queries or snapshots', () => {
  const total = Object.keys(require('./original.json')).length + rows.length;
  const readme = fs.readFileSync(path.join(__dirname, '../../README.md'), 'utf8');
  assert(readme.includes(`https://img.shields.io/badge/GraphQL-${total}_schemas-`));
});

test('only immutable schema URLs on GitHub are accepted', () => {
  for (const source of [
    rows[0].source.replace('github.com', 'other.example'),
    rows[0].source.replace(/[a-f0-9]{40}/, 'main'),
    rows[0].source + '/../other',
  ]) assert.throws(() => sourceUrl(source));
});

test('absent or modified cache files fail without a network request', t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'fq-check-'));
  t.after(() => fs.rmSync(dir, {recursive: true}));
  assert.throws(() => bytes(rows[0], dir, false), /Missing/);
  const target = path.join(dir, rows[0].id + '.graphql');
  fs.writeFileSync(target, 'changed');
  assert.throws(() => bytes(rows[0], dir, true), assert.AssertionError);
  assert.equal(fs.readFileSync(target, 'utf8'), 'changed');
});

test('GraphQL.js conditional fixtures preserve a skipped key and list shape', () => {
  const schema = g.buildSchema('type Query { books: [Book!] } type Book { label: String! price: Float }');
  const doc = g.parse('query Probe($details: Boolean!) { record: books { ...Fields } } ' +
    'fragment Fields on Book { __typename caption: label extra: price @include(if: $details) }');
  assert.deepEqual(accessors(schema, doc), [[true, false]]);
  assert.equal(expected(schema, doc, true).record[0].extra, 3.25);
  assert.equal('extra' in expected(schema, doc, false).record[0], false);
});
