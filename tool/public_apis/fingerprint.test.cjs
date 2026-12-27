const assert = require('node:assert/strict');
const test = require('node:test');
const g = require('graphql');
const fingerprint = require('./fingerprint.cjs');

const digest = sdl => fingerprint(g.buildSchema(sdl));
const schema = `
  interface Node { id: ID! }
  type Book implements Node { id: ID! title: String }
  type Film { id: ID! }
  union Result = Book | Film
  enum Order { ASC DESC }
  input Filter { order: Order tags: [String!] }
  type Query {
    search(limit: Int = 1, filter: Filter = {order: ASC, tags: ["A", "B"]}): [Result!]!
    old: String @deprecated(reason: "Use search")
  }
`;

test('ordering, documentation and deprecation messages do not distinguish schemas', () => {
  const reordered = `
    "Example" schema { query: Query }
    type Query {
      old: String @deprecated
      "Docs" search(
        filter: Filter = { tags: ["A", "B"], order: ASC },
        "Max results" limit: Int = 1
      ): [Result!]!
    }
    input Filter { tags: [String!] order: Order }
    enum Order { DESC ASC }
    union Result = Film | Book
    type Film { id: ID! }
    type Book implements Node { title: String id: ID! }
    interface Node { id: ID! }
  `;
  assert.equal(digest(schema), digest(reordered));
});

test('schema identity retains structural differences and default values', () => {
  const original = digest(schema);
  for (const [from, to] of [
    ['search', 'lookup'],
    ['limit:', 'count:'],
    ['Int = 1', 'Int = 2'],
    ['"A", "B"', '"B", "A"'],
    ['[Result!]!', '[Result]!'],
    ['tags: [String!]', 'tags: [String!]!'],
    ['implements Node', ''],
    ['ASC DESC', 'ASC DESC AUTO'],
    ['Book | Film', 'Book'],
    [' @deprecated(reason: "Use search")', ''],
  ]) {
    assert.notEqual(digest(schema.replace(from, to)), original, from);
  }
  const roots = 'type Query { x: Int } type Other { x: Int }';
  assert.notEqual(digest(roots), digest('schema { query: Other } ' + roots));
  const scalar = 'type Query { x: T } scalar T';
  assert.notEqual(digest(scalar), digest('type Query { x: T } enum T { A }'));
  const input = 'type Query { x(f: F): Int } input F { a: Int b: Int }';
  assert.notEqual(digest(input), digest(input.replace('input F', 'input F @oneOf')));
});
