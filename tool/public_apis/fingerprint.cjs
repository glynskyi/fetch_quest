const {createHash} = require('node:crypto');
const g = require('graphql');

// printSchema omits introspection and built-in directives. Sort before printing
// so argument lists, interfaces, unions and input object defaults are canonical.
module.exports = function fingerprint(schema) {
  const sorted = g.lexicographicSortSchema(schema);
  // A description alone can cause an otherwise implicit schema block to appear.
  sorted.description = undefined;
  const doc = g.parse(g.printSchema(sorted), {noLocation: true});
  const shape = g.visit(doc, {
    StringValue(node, key) {
      if (key === 'description') return null;
    },
    Directive(node) {
      if (node.name.value === 'deprecated') return {...node, arguments: []};
    },
  });
  return createHash('sha256').update(g.print(shape)).digest('hex');
};
