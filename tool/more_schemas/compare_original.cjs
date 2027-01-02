// Optionally check against a newer cache of the original 100 public APIs.
// Usage: NODE_PATH=... node compare_original.cjs /path/to/cache
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const g = require('graphql');
const fingerprint = require('../public_apis/fingerprint.cjs');
const originals = require('../public_apis/cases.json').filter(row => !row.schema);
const added = require('./cases.json');
const recorded = require('./original.json');
const {checkRegistry} = require('./reference.cjs');

const dir = process.argv[2];
if (!dir) throw Error('Provide the directory containing the .intro files');
checkRegistry();
const hashes = new Set(added.map(c => c.shape));
const changed = [];
for (const {id} of originals) {
  const base = path.join(dir, id);
  const schema = JSON.parse(fs.readFileSync(base + '.intro'));
  const metadata = base + '.metadata.json';
  if (fs.existsSync(metadata)) {
    const {oneOf} = JSON.parse(fs.readFileSync(metadata));
    if (oneOf) {
      const inputs = schema.__schema.types.filter(t => t.kind === 'INPUT_OBJECT');
      for (const t of inputs) t.isOneOf = oneOf.includes(t.name);
      assert.equal(inputs.filter(t => t.isOneOf).length, oneOf.length, id);
    }
  }
  const digest = fingerprint(g.buildClientSchema(schema));
  assert(!hashes.has(digest), 'Duplicate schema shape for ' + id);
  hashes.add(digest);
  if (!recorded[id].includes(digest)) changed.push({id, digest});
}
assert.equal(hashes.size, originals.length + added.length);
console.log(hashes.size, 'distinct schema fingerprints. Changed original entries:', changed);
