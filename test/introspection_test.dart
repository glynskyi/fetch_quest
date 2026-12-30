import 'dart:convert';

import 'package:fetch_quest/generator.dart';
import 'package:test/test.dart';

typedef _Json = Map<String, Object?>;

_Json _ref(String name) => {'name': name};

_Json _field(String name, _Json type, [List<_Json> args = const []]) => {
  'name': name,
  'type': type,
  'args': args,
  'isDeprecated': false,
};

_Json _object(String name, List<_Json> fields) => {
  'kind': 'OBJECT',
  'name': name,
  'interfaces': <_Json>[],
  'fields': fields,
};

_Json _input(String name, String type) => {
  'name': name,
  'type': _ref(type),
  'defaultValue': null,
  'isDeprecated': false,
};

_Json _snapshot(List<_Json> types, [List<_Json> directives = const []]) => {
  '__schema': {
    'queryType': _ref('Read'),
    'types': types,
    'directives': directives,
  },
};

void main() {
  test('cache key positions refer to the field name in converted SDL', () {
    final source = jsonEncode(
      _snapshot([
        _object('Read', [_field('book', _ref('Book'))]),
        _object('Book', [
          _field('id', _ref('ID'))
            ..['description'] = 'Private description'
            ..['isDeprecated'] = true
            ..['deprecationReason'] = 'Private reason',
        ]),
      ]),
    );
    final usage = <CacheKeyUsage>[];
    validateSources(
      schemaName: 'books.json',
      schema: source,
      documents: {'read.graphql': 'query Read { book { id } }'},
      onCacheKeyUsage: usage.add,
    );
    final key = usage.single;
    expect(key.convertedSdl, isTrue);
    expect(key.file, 'books.json');
    expect(key.deprecated, isTrue);
    expect(key.toString(), isNot(contains('Private')));
    final lines = importIntrospection(source).sdl.split('\n');
    expect(lines[key.line - 1].substring(key.column - 1), startsWith('id: ID'));
  });

  test(
    'imports both response shapes, preserves roots and sorts definitions',
    () {
      final id = _field('id', _ref('ID'));
      final types = [
        _object('Read', [
          _field('result', {
            'kind': 'NON_NULL',
            'ofType': {
              'kind': 'LIST',
              'ofType': {'kind': 'NON_NULL', 'ofType': _ref('Result')},
            },
          }),
        ]),
        _object('Write', [id]),
        _object('Events', [id]),
        _object('Node', [id])..['kind'] = 'INTERFACE',
        _object('Entity', [id])
          ..['kind'] = 'INTERFACE'
          ..['interfaces'] = [_ref('Node')],
        _object('Place', [id])..['interfaces'] = [_ref('Node'), _ref('Entity')],
        {
          'name': 'Result',
          'kind': 'UNION',
          'possibleTypes': [_ref('Place'), _ref('Events')],
        },
        {'name': 'ID', 'kind': 'SCALAR'},
        {'name': '__Type', 'kind': 'OBJECT'},
      ];
      final schema = {
        'description': 'A "book"\nindex',
        'queryType': _ref('Read'),
        'mutationType': _ref('Write'),
        'subscriptionType': _ref('Events'),
        'types': types,
        'directives': [
          for (final name in [
            'include',
            'skip',
            'specifiedBy',
            'deprecated',
            'oneOf',
          ])
            _ref(name),
        ],
      };
      final data = {'__schema': schema};
      final result = importIntrospection(jsonEncode({'data': data}));
      expect(result.warnings, isEmpty);
      schema['types'] = types.reversed.toList();
      expect(importIntrospection(jsonEncode(data)).sdl, result.sdl);
      expect(result.sdl, r'''"A \"book\"\nindex"
schema {
  query: Read
  mutation: Write
  subscription: Events
}

interface Entity implements Node {
  id: ID
}

type Events {
  id: ID
}

interface Node {
  id: ID
}

type Place implements Entity & Node {
  id: ID
}

type Read {
  result: [Result!]!
}

union Result = Events | Place

type Write {
  id: ID
}
''');
      validate(
        schema: result.sdl,
        document: '''
      query Lookup { result { ... on Node { id } } }
      mutation Update { id }
      subscription Watch { id }
    ''',
      );
    },
  );

  test('modern metadata, quoted descriptions and defaults survive import', () {
    final source = jsonEncode(
      _snapshot(
        [
          _object('Read', [
            _field('find', _ref('Date'), [
                _input('key', 'Choice')..['description'] = 'Pick one',
                _input('filter', 'Filter')
                  ..['defaultValue'] = r'{tag: "a\"b", state: NEW}'
                  ..['isDeprecated'] = true,
              ])
              ..['description'] = 'Find a date'
              ..['isDeprecated'] = true
              ..['deprecationReason'] = 'Use "latest"\nnow',
          ]),
          {
            'name': 'Choice',
            'kind': 'INPUT_OBJECT',
            'isOneOf': true,
            'inputFields': [
              _input('id', 'ID'),
              _input('alias', 'String')..['isDeprecated'] = true,
            ],
          },
          {
            'name': 'Filter',
            'kind': 'INPUT_OBJECT',
            'isOneOf': false,
            'inputFields': [
              _input('tag', 'String')..['defaultValue'] = 'null',
              _input('state', 'State')..['defaultValue'] = 'NEW',
            ],
          },
          {
            'name': 'Date',
            'kind': 'SCALAR',
            'specifiedByURL': 'https://example.org/date',
          },
          {
            'name': 'State',
            'kind': 'ENUM',
            'enumValues': [
              {
                'name': 'OLD',
                'isDeprecated': true,
                'deprecationReason': 'Use NEW',
              },
              {'name': 'NEW', 'isDeprecated': false},
            ],
          },
        ],
        [
          {
            'name': 'log',
            'args': [_input('label', 'String')..['defaultValue'] = '"abc"'],
            'isRepeatable': true,
            'locations': ['QUERY', 'FIELD'],
          },
        ],
      ),
    );
    final result = importIntrospection(source);
    expect(result.warnings, isEmpty);
    for (final fragment in [
      'scalar Date @specifiedBy(url: "https://example.org/date")',
      'directive @log(label: String = "abc") repeatable on FIELD | QUERY',
      'input Choice @oneOf',
      'input Filter {',
      'tag: String = null',
      'alias: String @deprecated',
      'OLD @deprecated(reason: "Use NEW")',
      '"Find a date"',
      '"Pick one"',
      r'filter: Filter = {tag: "a\"b", state: NEW} @deprecated',
      r'@deprecated(reason: "Use \"latest\"\nnow")',
    ]) {
      expect(result.sdl, contains(fragment));
    }
    validate(
      schema: result.sdl,
      document: 'query Find @log @log { find(key: {id: 1}) }',
    );
    expect(
      () => validate(
        schema: result.sdl,
        document: 'query Find { find(key: {}) }',
      ),
      throwsFormatException,
    );
  });

  test('prints only parsed constants and keeps escaped strings intact', () {
    final snapshot = _snapshot([
      _object('Read', [
        _field('find', _ref('String'), [
          _input('path', 'String')
            ..['defaultValue'] = r'"\\uWXYZ # literal" # trailing comment'
            ..['isDeprecated'] = true,
          _input('where', 'Filter')
            ..['defaultValue'] = '''
              { tags: ["""first
                 second""", # note
                 null, "last"] }
              # another comment
            ''',
        ]),
      ]),
      {
        'name': 'Filter',
        'kind': 'INPUT_OBJECT',
        'isOneOf': false,
        'inputFields': [
          _input('tags', 'String')
            ..['type'] = {'kind': 'LIST', 'ofType': _ref('String')},
        ],
      },
    ]);
    final result = importIntrospection(jsonEncode(snapshot));
    expect(
      result.sdl,
      contains(
        r'find(path: String = "\\uWXYZ # literal" @deprecated, '
        r'where: Filter = {tags: ["first\nsecond", null, "last"]}): String',
      ),
    );
    validate(schema: result.sdl, document: 'query Find { find }');
  });

  test(
    'warns once for missing metadata, distinguishing false and null URL',
    () {
      final option = _input('x', 'String');
      final input = {
        'name': 'Option',
        'kind': 'INPUT_OBJECT',
        'isOneOf': false,
        'inputFields': [option],
      };
      final scalar = <String, Object?>{
        'name': 'Tag',
        'kind': 'SCALAR',
        'specifiedByURL': null,
      };
      final directive = {
        'name': 'trace',
        'args': [option],
        'isRepeatable': false,
        'locations': ['FIELD'],
      };
      final snapshot = _snapshot(
        [
          _object('Read', [_field('tag', _ref('Tag'))]),
          scalar,
          input,
        ],
        [directive],
      );
      expect(importIntrospection(jsonEncode(snapshot)).warnings, isEmpty);
      input.remove('isOneOf');
      option.remove('isDeprecated');
      directive.remove('isRepeatable');
      scalar.remove('specifiedByURL');
      final result = importIntrospection(jsonEncode(snapshot));
      expect(
        result.warnings,
        unorderedMatches([
          contains('__Type.isOneOf'),
          contains('__Type.specifiedByURL'),
          contains('__InputValue.isDeprecated'),
          contains('__Directive.isRepeatable'),
        ]),
      );
      expect(result.sdl, isNot(contains('@oneOf')));
    },
  );

  test('OneOf metadata survives omitted introspection types', () {
    final types = [
      _object('Read', [
        _field('find', _ref('String'), [
          _input('key', 'Choice'),
          _input('filter', 'Filter'),
        ]),
      ]),
      {
        'name': 'Choice',
        'kind': 'INPUT_OBJECT',
        'isOneOf': true,
        'inputFields': [_input('id', 'ID'), _input('alias', 'String')],
      },
      {
        'name': 'Filter',
        'kind': 'INPUT_OBJECT',
        'inputFields': [_input('tag', 'String')],
      },
    ];
    final result = importIntrospection(jsonEncode(_snapshot(types)));
    expect(result.warnings, [contains('__Type.isOneOf')]);
    validate(
      schema: result.sdl,
      document: 'query Find { find(key: {id: 1}, filter: {}) }',
    );
    expect(
      () => validate(
        schema: result.sdl,
        document: 'query Find { find(key: {}) }',
      ),
      throwsFormatException,
    );

    // Advertising the field does not fill in missing values on input objects.
    types.add(_object('__Type', [_field('isOneOf', _ref('Boolean'))]));
    final advertised = importIntrospection(jsonEncode(_snapshot(types)));
    expect(advertised.sdl, result.sdl);
    expect(advertised.warnings, result.warnings);
  });

  test('named JSON sources share the SDL path and report warnings', () {
    final snapshot = _snapshot([
      _object('Read', [
        _field('item', _ref('String'), [_input('filter', 'Filter')]),
      ]),
      {
        'name': 'Filter',
        'kind': 'INPUT_OBJECT',
        'inputFields': [_input('id', 'ID')],
      },
    ]);
    final source = jsonEncode(snapshot);
    final imported = importIntrospection(source);
    const documents = {'item.graphql': 'query Item { item(filter: {id: 1}) }'};
    final warnings = <String>[];
    expect(
      generateSources(
        schema: source,
        schemaName: 'snapshot.json',
        documents: documents,
        onWarning: warnings.add,
      ),
      generateSources(schema: imported.sdl, documents: documents),
    );
    expect(warnings, ['snapshot.json: ${imported.warnings.single}']);
    warnings.clear();
    expect(
      validateSources(
        schema: source,
        schemaName: 'snapshot.json',
        documents: documents,
        onWarning: warnings.add,
      ).operationCount,
      1,
    );
    expect(warnings, ['snapshot.json: ${imported.warnings.single}']);
  });

  test('preserves empty objects and references for schema validation', () {
    final result = importIntrospection(
      jsonEncode(
        _snapshot([
          _object('Read', [_field('item', _ref('Empty'))]),
          _object('Empty', []),
        ]),
      ),
    );
    expect(result.sdl, contains('type Empty\n'));
    expect(result.sdl, contains('item: Empty'));
  });

  test('rejects malformed, partial and unsupported introspection', () {
    final read = _object('Read', [_field('id', _ref('ID'))]);
    final invalid = <String, String>{
      '{': 'Invalid JSON',
      '[]': 'Expected an object',
      '{}': '__schema',
      '{"data":null,"errors":[{"message":"Query denied"}]}': 'Query denied',
      jsonEncode({
        'data': _snapshot([read]),
        'errors': [
          {'message': 'partial'},
        ],
      }): 'partial',
      jsonEncode(_snapshot([])): 'Read',
      jsonEncode(_snapshot([read, read])): 'Duplicate',
      jsonEncode(
        _snapshot([
          read,
          {'name': 'X', 'kind': 'OPAQUE'},
        ]),
      ): 'OPAQUE',
      jsonEncode(
        _snapshot([
          _object('Read', [
            _field('id', {'kind': 'LIST'}),
          ]),
        ]),
      ): 'ofType',
      jsonEncode(
        _snapshot([
          _object('Read', [_field('a: Int', _ref('ID'))]),
        ]),
      ): 'name',
      jsonEncode(
        _snapshot(
          [read],
          [
            {
              'name': 'trace',
              'locations': ['INVALID'],
            },
          ],
        ),
      ): 'locations',
      for (final value in [
        r'$var',
        r'{nested: [$var]}',
        '1 } # trailing comment',
        '1 @other',
        '1 b: ID',
        'null } type More { b: ID',
      ])
        jsonEncode(
          _snapshot([
            _object('Read', [
              _field('id', _ref('ID'), [
                _input('a', 'ID')..['defaultValue'] = value,
              ]),
            ]),
          ]),
        ): 'defaultValue',
    };
    for (final entry in invalid.entries) {
      expect(
        () => importIntrospection(entry.key, schemaName: 'api.json'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(startsWith('api.json:'), contains(entry.value)),
          ),
        ),
      );
    }
  });
}
