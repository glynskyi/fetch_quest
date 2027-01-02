// GraphQL.js oracle. Fetch only files named and pinned by this registry.
const assert = require('node:assert/strict');
const {createHash} = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const {execFileSync} = require('node:child_process');
const g = require('graphql');
const fingerprint = require('../public_apis/fingerprint.cjs');
const rows = require('./cases.json');
const old = require('./original.json');

function sourceUrl(source) {
  const match = /^https:\/\/github\.com\/([\w.-]+\/[\w.-]+)\/blob\/([a-f0-9]{40})\/([\w.\/-]+)$/.exec(source);
  assert(match && !match[3].split('/').some(s => !s || s === '.' || s === '..'), source);
  return 'https://raw.githubusercontent.com/' + match.slice(1).join('/');
}

function checkRegistry(cases = rows) {
  assert.equal(g.version, '16.15.0');
  const originals = require('../public_apis/cases.json').filter(c => !c.schema);
  assert.deepEqual(Object.keys(old).sort(), originals.map(c => c.id).sort());
  assert.equal(originals.length, 100);
  const oldShapes = Object.values(old).flat();
  assert(Object.values(old).every(values => values.length > 0));
  assert.equal(new Set(oldShapes).size, oldShapes.length, 'Duplicate original shape');
  const id = new Set(originals.map(c => c.id));
  const owner = new Set();
  const shapes = new Set(oldShapes);
  const files = new Set();
  for (const row of cases) {
    sourceUrl(row.source);
    assert.match(row.id, /^[a-z0-9_]+$/);
    const org = row.source.split('/')[3].toLowerCase();
    for (const hash of [row.sha256, row.shape]) assert.match(hash, /^[a-f0-9]{64}$/);
    for (const [seen, item] of [[id, row.id], [owner, org], [files, row.sha256], [shapes, row.shape]]) {
      assert(!seen.has(item), 'Duplicate registry entry for ' + row.id);
      seen.add(item);
    }
  }
  assert.equal(cases.length, 400, 'Incomplete SDL registry');
}

function bytes(row, dir, download) {
  const file = path.join(dir, row.id + '.graphql');
  const exists = fs.existsSync(file);
  if (!exists && !download) throw Error('Missing local schema ' + row.id);
  const data = exists ? fs.readFileSync(file) : execFileSync('curl', [
    '-q', '--fail', '--silent', '--show-error', '--max-time', '30',
    '--retry', '2', '--max-filesize', '1000000', sourceUrl(row.source),
  ], {maxBuffer: 1000000});
  assert.equal(createHash('sha256').update(data).digest('hex'), row.sha256, row.id);
  if (!exists) fs.writeFileSync(file, data, {flag: 'wx'});
  return data;
}

// Resolve a single list element and concrete object at each selected level.
// Scalars have representative values. No API payloads enter the fixtures.
function sample(type, field) {
  if (g.isNonNullType(type)) return sample(type.ofType, field);
  if (g.isListType(type)) return [sample(type.ofType, field)];
  if (g.isObjectType(type)) return {};
  if (g.isEnumType(type)) return type.getValues()[0].value;
  switch (type.name) {
    case 'Boolean': return true;
    case 'Int': return 17;
    case 'Float': return 3.25;
    case 'uuid':
    case 'UUID': return '12345678-1234-4234-8234-123456789012';
    case 'Date': return '2026-04-15';
    case 'Datetime':
    case 'ISO8601DateTime':
    case 'DateTime': return '2026-04-15T12:00:00Z';
    case 'JSON': return {label: 'item'};
    default: return field + '-sample';
  }
}

function expected(schema, document, details) {
  const result = g.executeSync({
    schema, document, variableValues: {details},
    fieldResolver: (_, args, ctx, info) => sample(info.returnType, info.fieldName),
  });
  assert.ifError(result.errors?.[0]);
  return result.data;
}

// Produce only nullability and list flags for the Dart test. Never splice
// schema descriptions, response values or upstream identifiers into code.
function accessors(schema, document) {
  let type = schema.getQueryType();
  let field = document.definitions[0].selectionSet.selections[0];
  const steps = [];
  while (field.kind === 'Field') {
    assert.equal(field.alias.value, steps.length ? 'child' : 'record');
    let t = type.getFields()[field.name.value].type;
    const nullable = [];
    while (true) {
      nullable.push(!g.isNonNullType(t));
      if (g.isNonNullType(t)) t = t.ofType;
      if (!g.isListType(t)) break;
      t = t.ofType;
    }
    type = t;
    steps.push(nullable);
    field = field.selectionSet.selections[0];
  }
  assert.equal(field.kind, 'FragmentSpread');
  assert.equal(type.name, document.definitions[1].typeCondition.name.value);
  return steps;
}

function prepare(cache, download) {
  checkRegistry();
  if (download) fs.mkdirSync(cache, {recursive: true});
  let types = 0, lists = 0, nested = 0, enums = 0;
  const checks = [];
  for (const row of rows) {
    const sdl = bytes(row, cache, download);
    const schema = g.buildSchema(sdl.toString('utf8'));
    g.assertValidSchema(schema);
    assert.equal(fingerprint(schema), row.shape, row.id);
    const doc = g.parse(row.query);
    assert.ifError(g.validate(schema, doc)[0]);
    const steps = accessors(schema, doc);
    const fragment = doc.definitions[1];
    const extra = schema.getType(fragment.typeCondition.name.value)
      .getFields()[fragment.selectionSet.selections[2].name.value];
    const isEnum = g.isEnumType(g.getNamedType(extra.type));
    if (isEnum) enums++;
    if (steps.some(step => step.length > 1)) lists++;
    if (steps.length > 1) nested++;
    types += Object.keys(schema.getTypeMap()).filter(t => !t.startsWith('__')).length;
    const data = [expected(schema, doc, false), expected(schema, doc, true)];
    fs.writeFileSync(row.id + '.graphql', sdl);
    checks.push({id: row.id, query: row.query, steps, data});
    console.log('Verified', row.id);
  }
  fs.writeFileSync('fixtures.json', JSON.stringify(checks));
  console.log(`${rows.length} SDL schemas and ${Object.keys(old).length} original identities verified.`,
    {types, lists, nested, enums});
}

function verifyDocuments() {
  const wire = JSON.parse(fs.readFileSync('wire.json'));
  assert.equal(Object.keys(wire).length, rows.length);
  for (const row of rows) {
    const query = wire[row.id];
    const doc = g.parse(query);
    assert.equal(g.print(doc), g.print(g.parse(row.query)), row.id);
    const schema = g.buildSchema(fs.readFileSync(row.id + '.graphql', 'utf8'));
    assert.ifError(g.validate(schema, doc)[0]);
  }
  console.log(`${rows.length} wire documents match and pass GraphQL.js validation.`);
}

module.exports = {sourceUrl, checkRegistry, bytes, expected, accessors};
if (require.main === module) {
  const [, , mode, dir] = process.argv;
  if (mode === '--wire') verifyDocuments();
  else {
    assert(['--download', '--offline'].includes(mode));
    prepare(dir, mode === '--download');
  }
}
