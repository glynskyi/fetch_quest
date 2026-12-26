const fs = require('node:fs');
const g = require('graphql');
const restoreOneOf = require('./oneof.cjs');

// Only for the empty GiftCard returned by the public Mock Shop demo.
// Keep the full snapshot intact and remove exactly one lookup in a copy.
function catalog(info) {
  const copy = structuredClone(info);
  const schema = copy.__schema;
  const gift = schema.types.find(t => t.name === 'GiftCard');
  const query = schema.types.find(t => t.name === 'QueryRoot');
  const lookup = query.fields.filter(f => f.name === 'giftCard');
  if (schema.queryType.name !== query.name || gift.kind !== 'OBJECT' ||
      gift.fields.length || lookup.length !== 1 || lookup[0].type.name !== gift.name) {
    throw new Error('Unexpected Mock Shop GiftCard schema');
  }
  schema.types = schema.types.filter(t => t !== gift);
  query.fields = query.fields.filter(f => f !== lookup[0]);
  return copy;
}

for (const c of require('./cases.json')) {
  const base = 'cache/' + c.id;
  const dir = 'lib/' + c.id;
  const source = c.schema ?? c.id;
  const report = {};
  try {
    const info = JSON.parse(fs.readFileSync('cache/' + source + '.intro'));
    restoreOneOf(source, info);
    fs.mkdirSync(dir, {recursive: true});
    fs.writeFileSync(dir + '/schema.json', JSON.stringify(info));
    const op = g.parse(c.query);
    fs.writeFileSync(dir + '/read.graphql', g.print(op) + '\n');

    let schema = g.buildClientSchema(info);
    report.types = Object.keys(schema.getTypeMap()).filter(t => !t.startsWith('__')).length;
    const errors = g.validateSchema(schema);
    if (source === 'shopify' && errors.length === 1 &&
        errors[0].message === 'Type GiftCard must define one or more fields.') {
      report.originalError = errors[0].message;
      const subset = catalog(info);
      schema = g.buildClientSchema(subset);
      fs.writeFileSync(dir + '/catalog.json', JSON.stringify(subset));
    } else if (errors.length) {
      throw errors[0];
    }
    const sdl = g.printSchema(schema) + '\n';
    report.bytes = Buffer.byteLength(sdl);
    const issues = [...g.validate(schema, op), ...g.validate(g.buildSchema(sdl), op)];
    if (issues.length) throw issues[0];
    report.reference = report.originalError ? 'catalog only' : 'ok';
  } catch (e) {
    report.reference = e.message.slice(0, 250);
    process.exitCode = 1;
  }
  fs.writeFileSync(base + '.ref.json', JSON.stringify(report));
  console.log(c.id, report.types, report.bytes, report.reference);
}
