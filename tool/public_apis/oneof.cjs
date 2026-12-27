const fs = require('node:fs');
const g = require('graphql');

// The metadata query lists all types. Only a successful result lets us
// distinguish ordinary input objects from ones with an unknown constraint.
module.exports = function restoreOneOf(id, info) {
  const base = 'cache/' + id;
  const types = info.__schema.types;
  const file = base + '.metadata.json';
  const {oneOf} = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file)) : {};
  if (!oneOf) {
    if (types.find(t => t.name === '__Type')?.fields.some(f => f.name === 'isOneOf')) {
      console.log(id, 'optional OneOf metadata unavailable');
    }
    return;
  }

  const checkVia = id === 'entur' && oneOf.includes('TripViaLocationInput');
  const baseline = checkVia && g.buildClientSchema(info);
  const inputs = types.filter(t => t.kind === 'INPUT_OBJECT');
  for (const t of inputs) t.isOneOf = oneOf.includes(t.name);
  if (inputs.filter(t => t.isOneOf).length !== oneOf.length) {
    throw new Error('OneOf metadata does not match the ' + id + ' snapshot');
  }
  console.log(id, oneOf.length, 'OneOf inputs');

  if (checkVia) {
    // Deliberately invalid fixture for offline validation only.
    const doc = 'query EmptyVia { trip(from: {place:"A"}, to: {place:"B"}, via:[{}]) { __typename } }';
    const op = g.parse(doc);
    const before = g.validate(baseline, op);
    const after = g.validate(g.buildClientSchema(info), op);
    if (before.length || after.length !== 1 ||
        after[0].message !== 'OneOf Input Object "TripViaLocationInput" must specify exactly one key.') {
      throw new Error('Review the empty choice fixture against the current Entur schema');
    }
    fs.writeFileSync(base + '.invalid', doc);
    console.log('GraphQL.js EmptyVia:', after[0].message);
  }
};
