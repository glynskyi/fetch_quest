import 'package:fetch_quest/generator.dart';
import 'package:fetch_quest/src/compiler/compiler.dart';
import 'package:fetch_quest/src/compiler/model.dart';
import 'package:gql/language.dart';
import 'package:test/test.dart';

const _schema = '''
enum CountryCode { CA FR }
input BuyerInput { customerAccessToken: String! companyLocationId: ID }
directive @inContext(country: CountryCode, buyer: BuyerInput)
  on QUERY | MUTATION
directive @cached(ttl: Int! = 60, refresh: Boolean! = false) on QUERY
directive @idempotent(key: String!) on FIELD
directive @trace(label: String! = "app") repeatable on
  | QUERY | MUTATION | SUBSCRIPTION | FIELD | VARIABLE_DEFINITION
  | FRAGMENT_DEFINITION | FRAGMENT_SPREAD | INLINE_FRAGMENT
directive @audience(name: String) on ENUM | FIELD_DEFINITION
directive @defer(if: Boolean! = true) on FRAGMENT_SPREAD | INLINE_FRAGMENT
directive @stream(initialCount: Int = 0) on FIELD
directive @skip(if: Boolean!) on QUERY | FIELD
type Query { product(id: ID): Product products: [Product!]! }
type Mutation { restock(count: Int!): Product }
type Subscription { changed: Product! }
type Product { id: ID! title: String! }
''';

Program _compile(String source) =>
    compile(_schema, 'schema.graphqls', {'shop.graphql': source});

void main() {
  group('sends declared directives unchanged', () {
    for (final source in [
      r'query Read($to: CountryCode) @inContext(country: $to) { product { id } }',
      r'query Read($t: String!) @inContext(country: CA, buyer: {customerAccessToken: $t}) { product { id } }',
      'query Read @cached { product { id } }',
      'query Read @cached(ttl: 120, refresh: true) { product { id } }',
      r'mutation Add($key: String!) { restock(count: 2) @idempotent(key: $key) { id } }',
      'subscription Watch @trace { changed @trace(label: "root") { id } }',
      r'query Read($id: ID = "1" @trace(label: "a") @trace) @trace(label: "b") { product(id: $id) { ...Title @trace(label: "c") ... on Product @trace { id } } }'
          '\nfragment Title on Product @trace(label: "d") @trace { title }',
    ]) {
      test(source, () {
        expect(_compile(source).operations.single.document, source);
      });
    }
  });

  test('a variable used only by a directive becomes a typed argument', () {
    final source = generate(
      schema: _schema,
      document: r'''
query Read($country: CountryCode!, $buyer: BuyerInput)
@inContext(country: $country, buyer: $buyer) { product { title } }
''',
    );
    expect(source, contains('required final CountryCode country,'));
    expect(source, contains('final fq.Optional<BuyerInput?> buyer ='));
    expect(
      source,
      contains(r'@inContext(country: \$country, buyer: \$buyer) {'),
    );
  });

  test('a custom directive keeps declared types and fragment interfaces', () {
    const document = r'''
query Read($label: String!) {
  product { id @trace(label: $label) ...Title @trace(label: $label) }
}
fragment Title on Product { title }
''';
    final product = _compile(document).operations.single.fields.single;
    expect(
      {for (final field in product.children) field.key: printNode(field.type)},
      {'id': 'ID!', 'title': 'String!'},
    );
    expect(
      generate(schema: _schema, document: document),
      contains('implements FragmentTitle'),
    );
  });

  test('checks a shared fragment against each operation that uses it', () {
    const fragment =
        r'fragment Title on Product @trace(label: $label) { title }';
    const labeled = r'query Labeled($label: String!) { product { ...Title } }';
    _compile('$labeled $fragment');
    _reject(
      '$labeled query Plain { product { ...Title } } $fragment',
      r'Undefined variable "$label"',
    );
  });

  const invalid = {
    'query Read @cahced { product { id } }':
        '1:13: Unknown directive @cahced. Declare it in the schema.',
    'subscription Watch @inContext(country: CA) { changed { id } }':
        'SUBSCRIPTION for @inContext, expected QUERY | MUTATION.',
    'query Read { product @cached { id } }':
        'FIELD for @cached, expected QUERY.',
    'mutation Add @idempotent(key: "k") { restock(count: 1) { id } }':
        'MUTATION for @idempotent, expected FIELD.',
    'query Read { product { ...F } } fragment F on Product @cached { id }':
        'FRAGMENT_DEFINITION for @cached',
    'query Read { product { ...F @cached } } fragment F on Product { id }':
        'FRAGMENT_SPREAD for @cached',
    'query Read { product { ... @cached { id } } }':
        'INLINE_FRAGMENT for @cached',
    r'query Read($id: ID @cached) { product(id: $id) { id } }':
        'VARIABLE_DEFINITION for @cached',
    'query Read { product @audience { id } }':
        'expected ENUM | FIELD_DEFINITION.',
    'query Read @cached @cached(ttl: 1) { product { id } }':
        'Duplicate directive @cached',
    'mutation Add { restock(count: 1) @idempotent { id } }':
        'Missing required argument or input field "key"',
    'query Read @cached(tll: 1) { product { id } }': 'Unknown argument',
    'query Read @cached(ttl: 1, ttl: 2) { product { id } }':
        'Duplicate argument',
    'query Read @cached(ttl: "1") { product { id } }': 'expected Int!',
    'query Read @cached(ttl: null) { product { id } }': 'got null',
    'query Read @inContext(country: US) { product { id } }':
        'expected CountryCode',
    'query Read @inContext(buyer: {companyLocationId: 1}) { product { id } }':
        '"customerAccessToken"',
    r'query Read @inContext(country: $to) { product { id } }':
        r'Undefined variable "$to"',
    r'query Read($to: String) @inContext(country: $to) { product { id } }':
        'cannot be used where CountryCode is expected',
    r'query Read($a: ID, $b: ID @trace(label: $a)) { product(id: $b) { id } }':
        'constant context',
    // Shopify and monday.com declare @defer. The client reads one response.
    'query Read { product { ...F @defer } } fragment F on Product { id }':
        'Incremental delivery with @defer',
    'query Read { product { ... @defer(if: false) { id } } }':
        'Incremental delivery with @defer',
    'query Read { products @stream { id } }':
        'Incremental delivery with @stream',
    // A server's own copy of a built-in directive cannot change its rules.
    'query Read @skip(if: true) { product { id } }':
        'QUERY for @skip, expected FIELD | FRAGMENT_SPREAD | INLINE_FRAGMENT.',
    'subscription Watch { changed @trace @skip(if: false) { id } }':
        'Conditional directives are invalid at the subscription root.',
  };
  for (final MapEntry(key: source, value: detail) in invalid.entries) {
    test('rejects $source', () => _reject(source, detail));
  }
}

void _reject(String source, String detail) => expect(
  () => _compile(source),
  throwsA(
    isA<FormatException>().having(
      (error) => error.message,
      'diagnostic',
      allOf(startsWith('shop.graphql:'), contains(detail)),
    ),
  ),
);
