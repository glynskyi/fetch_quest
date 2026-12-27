import 'dart:convert';

import 'package:fetch_quest/generator.dart';
import 'package:test/test.dart';

const _format = 'enum Format { HTML TEXT }';
const _read = 'query Read { title }';

Matcher _error(List<String> details) => isA<FormatException>().having(
  (e) => e.message,
  'message',
  allOf(details.map(contains).toList()),
);

String _snapshot(String value) => jsonEncode({
  '__schema': {
    'queryType': {'name': 'Catalog'},
    'types': [
      {
        'name': 'Catalog',
        'kind': 'OBJECT',
        'interfaces': <Object>[],
        'fields': [
          {
            'name': 'title',
            'type': {'name': 'String'},
            'args': [
              {
                'name': 'style',
                'type': {'name': 'Format', 'kind': 'ENUM'},
                'defaultValue': value,
              },
            ],
          },
        ],
      },
      {
        'name': 'Format',
        'kind': 'ENUM',
        'enumValues': [
          {'name': 'HTML'},
          {'name': 'TEXT'},
        ],
      },
    ],
    'directives': <Object>[],
  },
});

void main() {
  test(
    'quoted enum in introspection is preserved and diagnosed at validation',
    () {
      final json = _snapshot('"HTML"');
      final sdl = importIntrospection(json).sdl;
      expect(sdl, contains('style: Format = "HTML"'));
      for (final (source, name) in [
        (json, 'api.json'),
        (sdl, 'catalog.graphql'),
      ]) {
        final matcher = _error([
          name == 'api.json' ? 'api.json (converted SDL):' : 'catalog.graphql:',
          'Catalog.title(style:)',
          'Expected enum Format.',
          '"HTML" is a string. Use HTML without quotes.',
        ]);
        const docs = {'read.graphql': _read};
        expect(
          () => validateSources(
            schema: source,
            schemaName: name,
            documents: docs,
          ),
          throwsA(matcher),
        );
        expect(
          () => generateSources(
            schema: source,
            schemaName: name,
            documents: docs,
            unknownEnums: UnknownEnumPolicy.preserve,
          ),
          throwsA(matcher),
        );
      }
      expect(
        generateSources(
          schema: _snapshot('HTML'),
          schemaName: 'api.json',
          documents: const {'read.graphql': _read},
        ),
        contains('class const Read'),
      );
    },
  );

  test('reports the owner and nested path even for an unused default', () {
    for (final (extra, path) in [
      ('input Filter { style: Format = "HTML" }', 'Filter.style'),
      ('directive @label(style: Format = "HTML") on FIELD', '@label(style:)'),
      (
        'extend type Query { other(styles: [Format] = "HTML"): String }',
        'Query.other(styles:)',
      ),
      (
        'input Item { style: [Format!] } input Options { items: [Item!] = [{style: [TEXT, "HTML"]}] }',
        'Options.items[0].style[1]',
      ),
    ]) {
      expect(
        () => validate(
          schema: '$_format\ntype Query { title: String }\n$extra',
          document: _read,
        ),
        throwsA(_error([path, 'Use HTML without quotes'])),
      );
    }
  });

  test('variable defaults retain the operation and list index', () {
    const schema = '$_format type Query { title(styles: [Format!]): String }';
    const operation =
        r'query Read($s: [Format!] = [HTML, "TEXT"]) { title(styles: $s) }';
    expect(
      () => validate(schema: schema, document: operation),
      throwsA(_error([r'Read.$s[1]', 'Format!', 'Use TEXT without quotes'])),
    );
    expect(
      () => validate(
        schema: schema,
        document: operation.replaceFirst('"TEXT"', 'null'),
      ),
      throwsA(_error([r'Read.$s[1]', 'Format!', 'got null'])),
    );
    validate(
      schema: schema,
      document: operation.replaceFirst('"TEXT"', 'TEXT'),
    );
  });

  test(
    'never suggests unquoting unknown values or reveals arbitrary strings',
    () {
      for (final value in ['"private text"', 'UNDECLARED', '123', 'true']) {
        expect(
          () => validate(
            schema:
                '$_format type Query { title(style: Format = $value): String }',
            document: _read,
          ),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('Query.title(style:)'),
                contains('unquoted member of Format'),
                isNot(contains('private text')),
                isNot(contains('without quotes')),
              ),
            ),
          ),
        );
      }
    },
  );

  test('ordinary string defaults and nullable enum defaults still work', () {
    validate(
      schema:
          '$_format type Query { title(text: String = "HTML", style: Format = null): String }',
      document: _read,
    );
  });
}
