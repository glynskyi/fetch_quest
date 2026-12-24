import 'package:fetch_quest/generator.dart';
import 'package:fetch_quest/src/compiler/compiler.dart';
import 'package:fetch_quest/src/compiler/model.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:test/test.dart';

const _schema = '''
type Query { node: Node! book: Book! result: Result! shelf: Shelf! any: Any! }
type Subscription { changed: Node! next: Subscription }
interface Node { id: ID! _fqType0: String! meta: Meta! }
type Book implements Node { id: ID! _fqType0: String! meta: Meta! title: String! }
type Song implements Node { id: ID! _fqType0: String! meta: Meta! name: String! }
union Result = Book | Song
type Meta { title: String! author: String! count: Int! tags: [String!]! }
interface Shelf { item: Node! meta: Meta! }
type Index implements Shelf { item: Book! meta: Meta! }
interface Tag { meta: String! }
type Label implements Tag { meta: String! }
union Any = Book | Index | Label
''';

OperationModel _operation(String source) => compile(_schema, 'schema.graphql', {
  'read.graphql': source,
}).operations.single;

Map<String, String> _types(List<FieldModel> fields) => {
  for (final field in fields) field.key: printNode(field.type),
};

void _reject(String source, String diagnostic) {
  expect(
    () => validate(schema: _schema, document: source),
    throwsA(
      isA<FormatException>().having(
        (error) => error.message,
        'diagnostic',
        contains(diagnostic),
      ),
    ),
  );
}

void main() {
  group('field merging', () {
    test('bounds shared fields repeated across many concrete types', () {
      final schema = [
        'type Query { node: Node! }',
        'interface Node { id: ID! }',
        for (var i = 0; i < 250; i++) 'type T$i implements Node { id: ID! }',
      ].join('\n');
      final document = [
        'query Wide { node {',
        'id ' * 4100,
        for (var i = 0; i < 250; i++) '... on T$i { id }',
        '} }',
      ].join('\n');
      expect(
        () => validate(schema: schema, document: document),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'merge budget',
            contains('1000000 expanded selections'),
          ),
        ),
      );
    });

    test('an empty concrete projection remains a composite result', () {
      final book = _operation('''
query Read { book { ...Details } }
fragment Details on Node { ... on Song { name } }
''').fields.single;
      expect(book.children, isEmpty);
      expect(book.composite, isTrue);
    });

    test('keeps the narrowed scope through a shared interface fragment', () {
      final result = _operation('''
query Read {
  result {
    ... on Book { ...Identity label: title }
    ... on Song { label: name }
  }
}
fragment Identity on Node { id }
''').fields.single;
      final cases = result.variants!.cases;
      expect(_types(cases['Book']!), {'id': 'ID!', 'label': 'String!'});
      expect(_types(cases['Song']!), {'label': 'String!'});
      expect(result.children, isEmpty);
    });

    test(
      'allows different names under exclusive parents with matching shapes',
      () {
        validate(
          schema: _schema,
          document: '''
query Read {
  result {
    ... on Book { meta { value: title } }
    ... on Song { meta { value: author } }
  }
}
''',
        );
      },
    );

    for (final field in ['count', 'tags']) {
      test('checks the nested shape of $field even on exclusive parents', () {
        _reject('''
query Read {
  result {
    ... on Book { meta { value: title } }
    ... on Song { meta { value: $field } }
  }
}
''', 'Conflicting');
      });
    }

    test(
      'validates fields against the union even if all members define them',
      () {
        _reject('query Read { result { id } }', 'Result.id');
      },
    );

    // GraphQL checks every branch, including those that can never match.
    for (final (name, selection) in [
      (
        'beside a branch that never matches',
        'book { ... on Node { id ... on Song { id: name } } }',
      ),
      (
        'inside a branch that never matches',
        'book { ... on Node { ... on Song { name name: _fqType0 } } }',
      ),
      (
        'nested in a branch that never matches',
        'book { ... on Node { ... on Song { meta { title title: author } } } }',
      ),
      (
        'between fields merged in a branch that never matches',
        '''book { ... on Node { ... on Song {
          meta { title } meta { title: author }
        } } }''',
      ),
      (
        'nested under an interface and an unrelated object',
        '''any {
          ... on Shelf { meta { title } }
          ... on Book { meta { title: author } }
        }''',
      ),
      (
        'between interfaces that give a field different types',
        'any { ... on Shelf { meta { title } } ... on Tag { meta } }',
      ),
    ]) {
      test('reports a conflict $name', () {
        _reject('query Read { $selection }', 'Conflicting');
      });
    }

    test('a branch that never matches adds nothing to the model', () {
      final book = _operation('''
query Read { book { ... on Node { id ... on Song { label: name } } } }
''').fields.single;
      expect(_types(book.children), {'id': 'ID!'});
    });

    test('still checks conflicts when directives exclude one occurrence', () {
      _reject('''
query Read { book { meta { title title: author @skip(if: true) } } }
''', 'Conflicting');
    });
  });

  group('conditional selections', () {
    test(
      'merges direct and guarded child selections without weakening lists',
      () {
        final op = _operation(r'''
query Read($show: Boolean = true) {
  book {
    meta { title }
    ... @include(if: $show) { meta { author tags } }
    ...Details @skip(if: $show)
    ...Details
  }
}
fragment Details on Book { id title @skip(if: false) }
''');
        final fields = op.fields.single.children;
        expect(_types(fields), {
          'meta': 'Meta!',
          'id': 'ID!',
          'title': 'String!',
        });
        expect(_types(fields.first.children), {
          'title': 'String!',
          'author': 'String',
          'tags': '[String!]',
        });
        expect(op.document, contains(r'... @include(if: $show)'));
        expect(op.document, contains(r'...Details @skip(if: $show)'));
        validate(schema: _schema, document: op.document);
      },
    );

    test('a single guarded parent retains required children when present', () {
      final fields = _operation(r'''
query Read($show: Boolean!) {
  book @include(if: true) @skip(if: $show) { id }
}
''').fields;
      expect(_types(fields), {'book': 'Book'});
      expect(_types(fields.single.children), {'id': 'ID!'});
    });

    for (final (source, reason) in [
      (r'query Read($x: Boolean) { book @skip(if: $x) { id } }', 'Boolean!'),
      ('query Read { book { ... @include { id } } }', 'Missing required'),
      (
        'query Read { book { id @skip(if: true) @skip(if: false) } }',
        'Duplicate',
      ),
      (
        'query Read { book { ...B @include(if: 1) } } fragment B on Book { id }',
        'Boolean!',
      ),
    ]) {
      test('rejects $source', () => _reject(source, reason));
    }
  });

  group('wire documents', () {
    test('a guarded typename has a separate discriminator', () {
      final op = _operation(r'''
query Read($hide: Boolean!) { result { __typename @skip(if: $hide) } }
''');
      final root =
          parseString(op.document).definitions.single
              as OperationDefinitionNode;
      final result = root.selectionSet.selections.single as FieldNode;
      final fields = result.selectionSet!.selections.whereType<FieldNode>();
      expect(fields.where((field) => field.directives.isEmpty), hasLength(1));
      final injected = fields.singleWhere((field) => field.directives.isEmpty);
      expect(injected.name.value, '__typename');
      expect(injected.alias?.value, '_fqType0');
      expect(op.fields.single.variants!.discriminator, injected.alias!.value);
      expect(_types(op.fields.single.children), {'__typename': 'String'});
      validate(schema: _schema, document: op.document);
    });

    test('an unguarded direct typename needs no extra field', () {
      final op = _operation('query Read { node { __typename id } }');
      expect(op.fields.single.variants!.discriminator, '__typename');
      expect('__typename'.allMatches(op.document), hasLength(1));
    });

    test('guards propagate through repeated spreads and merged parents', () {
      for (final source in [
        r'''query Read($hide: Boolean!) {
          first: node { ...Identity }
          second: node { id ...Identity @skip(if: $hide) }
        }
        fragment Identity on Node { __typename }''',
        r'''query Read($hide: Boolean!) {
          node { id ... @skip(if: $hide) { __typename } }
        }''',
        r'''query Read($hide: Boolean!) {
          node { id }
          node @skip(if: $hide) { __typename }
        }''',
      ]) {
        final op = _operation(source);
        final node = op.fields.last;
        expect(node.variants!.discriminator, '_fqType0', reason: source);
        expect(_types(node.children)['__typename'], 'String', reason: source);
        expect(op.document, contains('_fqType0: __typename'));
        validate(schema: _schema, document: op.document);
      }
    });

    test('reserves schema fields and aliases inside reachable fragments', () {
      final op = _operation('''
query Read { node { ...Details } }
fragment Details on Node { __typename: id _fqType0 }
''');
      final key = op.fields.single.variants!.discriminator;
      expect(key, isNot(isIn(['__typename', '_fqType0'])));
      expect(op.document, contains('$key: __typename'));
      validate(schema: _schema, document: op.document);
    });

    test('injects only into abstract selections with identical syntax', () {
      final program = compile(_schema, 'library.graphql', {
        'a.graphql': 'query Both { node { ...Id } book { ...Id } }',
        'b.graphql': 'query Other { book { ...Title } }',
        'shared.graphql':
            'fragment Id on Node { id } fragment Title on Book { title }',
      });
      final first = program.operations.first.document;
      expect(first, contains('node { __typename ...Id } book { ...Id }'));
      expect(first, isNot(contains('Title')));
      expect(program.operations.last.document, isNot(contains('...Id')));
      for (final op in program.operations) {
        validate(schema: _schema, document: op.document);
      }
    });

    test(
      'a covariant field can decode when the abstract selection is skipped',
      () {
        final op = _operation(r'''
query Read($show: Boolean!) {
  shelf {
    item @include(if: $show) { id }
    ... on Index { item { title } }
  }
}
''');
        final item = op.fields.single.variants!.cases['Index']!.single;
        final variants = item.variants;
        if (variants != null) {
          // The concrete selection is the only one sent when show is false.
          final root =
              parseString(op.document).definitions.single
                  as OperationDefinitionNode;
          final shelf = root.selectionSet.selections.single as FieldNode;
          final index = shelf.selectionSet!.selections
              .whereType<InlineFragmentNode>()
              .single;
          final always = index.selectionSet.selections.single as FieldNode;
          final key = always.selectionSet!.selections
              .whereType<FieldNode>()
              .singleWhere(
                (field) =>
                    field.name.value == '__typename' &&
                    field.directives.isEmpty,
              );
          expect((key.alias ?? key.name).value, variants.discriminator);
        }
        expect(_types(variants?.cases['Book'] ?? item.children), {
          'id': 'ID',
          'title': 'String!',
        });
      },
    );
  });

  test('the expansion budget includes recursive interface variants', () {
    // Three levels of 48 implementations produce 110,592 leaf variants.
    final schema = [
      'type Query { node: Node! }',
      'interface Node { next: Node! id: ID! }',
      for (var i = 0; i < 48; i++)
        'type Item$i implements Node { next: Node! id: ID! }',
    ].join('\n');
    expect(
      () => validate(
        schema: schema,
        document: 'query Read { node { next { next { id } } } }',
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'diagnostic',
          contains('expanded selections'),
        ),
      ),
    );
  });

  test('unmatched branches of nested fragments stay cheap to check', () {
    // The query follows a single path. Checking all of them visits 100^8
    // selections, or about 160,000 when repeated work is skipped.
    const types = 100, depth = 8;
    final schema = [
      'type Query { item: Item0! }',
      'interface Node { id: ID! }',
      for (var i = 0; i < types; i++)
        'type Item$i implements Node { id: ID! next: Item0! }',
    ].join('\n');
    validate(
      schema: schema,
      document: [
        'query Read { item { ...Level0 } }',
        for (var level = 0; level < depth; level++)
          [
            'fragment Level$level on Node {',
            for (var i = 0; i < types; i++)
              '... on Item$i { next { ...Level${level + 1} } }',
            '}',
          ].join(' '),
        'fragment Level$depth on Node { id }',
      ].join('\n'),
    );
  });

  for (final (kind, last) in [('Selection', 126), ('Fragment', 127)]) {
    test('merge checks bound cached ${kind.toLowerCase()} nesting', () {
      // Validation sees each fragment on b before it follows the long path
      // on a. Merging groups the two a selections first. Projection skips
      // this whole branch, since a Book cannot be a Song.
      void check(int end) => validate(
        schema: '''
          type Query { book: Book! }
          interface Node { id: ID! }
          type Book implements Node { id: ID! }
          type Song implements Node { id: ID! a: Song b: Song next: Song }
        ''',
        document: [
          'query Read { book { ... on Node { ... on Song { a { id } b {',
          for (var i = 0; i <= end; i++) '...F$i',
          '} a { ...F$end } } } } }',
          'fragment F0 on Song { id }',
          for (var i = 1; i <= end; i++)
            if (kind == 'Selection')
              'fragment F$i on Song { next { ...F${i - 1} } }'
            else
              'fragment F$i on Song { ...F${i - 1} }',
        ].join('\n'),
      );

      // book and a count as two selections. The first spread counts as
      // one fragment. Both limits allow exactly 128 levels.
      check(last);
      expect(
        () => check(last + 1),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'diagnostic',
            contains('$kind nesting exceeds 128'),
          ),
        ),
      );
    });
  }

  test('merging has a limit in branches that can never match', () {
    // Each path through these fragments merges a different set of fields.
    const depth = 24;
    final document = [
      'query Read { item { ... on Node { ... on Other { ...S0x0 } } } }',
      for (var level = 0; level < depth; level++)
        for (var state = 0; state <= level; state++)
          if (state == 0)
            'fragment S${level}x0 on Other { a { ...S${level + 1}x0 '
                '...S${level + 1}x1 } b { ...S${level + 1}x0 } }'
          else
            'fragment S${level}x$state on Other { '
                'a { ...S${level + 1}x${state + 1} } '
                'b { ...S${level + 1}x${state + 1} } }',
      for (var state = 0; state <= depth; state++)
        'fragment S${depth}x$state on Other { id }',
    ].join('\n');
    expect(
      () => validate(
        schema: '''
          type Query { item: Item! }
          interface Node { id: ID! }
          type Item implements Node { id: ID! }
          type Other implements Node { id: ID! a: Other! b: Other! }
        ''',
        document: document,
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'diagnostic',
          contains('exceeds 1000000 expanded selections'),
        ),
      ),
    );
  });

  group('subscription root collection', () {
    test('shares repeated root fragments across a branching graph', () {
      // Naive expansion visits the same leaf more than 100,000 times.
      const depth = 17;
      final op = _operation(
        [
          'subscription Watch { ...F0 }',
          for (var i = 0; i < depth; i++)
            'fragment F$i on Subscription { ...F${i + 1} ...F${i + 1} }',
          'fragment F$depth on Subscription { changed { id } }',
        ].join('\n'),
      );
      expect(op.fields.single.key, 'changed');
      expect(parseString(op.document).definitions, hasLength(depth + 2));
    });

    test('merges repeated keys and permits nested guards', () {
      final op = _operation(r'''
subscription Watch($show: Boolean!) {
  event: changed { id }
  ...Events
}
fragment Events on Subscription {
  event: changed { ... on Book @include(if: $show) { title } }
}
''');
      expect(op.kind, OperationType.subscription);
      expect(op.fields.single.key, 'event');
      expect(_types(op.fields.single.variants!.cases['Book']!), {
        'id': 'ID!',
        'title': 'String',
      });
      validate(schema: _schema, document: op.document);
    });

    for (final source in [
      'event: __typename',
      'changed @skip(if: false) { id }',
      '... @include(if: true) { changed { id } }',
      '...Events @skip(if: true)',
      'changed { id } ... on Subscription { event: changed { id } }',
    ]) {
      test('rejects $source', () {
        final fragment = source.contains('...Events')
            ? 'fragment Events on Subscription { changed { id } }'
            : '';
        _reject('subscription Watch { $source } $fragment', 'subscription');
      });
    }

    test('rechecks a fragment first validated below the root', () {
      _reject('''
subscription Watch { next { ...Event } ...Event }
fragment Event on Subscription { changed @include(if: true) { id } }
''', 'Conditional');
    });
  });
}
