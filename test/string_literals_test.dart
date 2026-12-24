import 'dart:convert';

import 'package:fetch_quest/generator.dart';
import 'package:fetch_quest/src/compiler/compiler.dart';
import 'package:test/test.dart';

const _schema = '''
input Note { text: String tags: [String!] }
directive @label(text: String!) on FIELD
type Query { find(text: String, note: Note): Int }
''';

String _document(String source) => compile(_schema, 'schema.graphql', {
  'read.graphql': source,
}).operations.single.document;

void main() {
  const values = {
    // The opening line is not part of the common indent.
    '"""Hello there\n  second line"""': 'Hello there\nsecond line',
    '"""Hi\n    x"""': 'Hi\nx',
    '"""  padded\n    one\n      two\n  """': '  padded\none\n  two',
    '"""one\r\n\t\ttwo\r\tthree"""': 'one\n\ttwo\nthree',
    '"""a \\""" b\n  c"""': 'a """ b\nc',
    '"""\n    one\n      two\n    """': 'one\n  two',
    '"""one\ntwo"""': 'one\ntwo',
    '"""  only  """': '  only  ',
    '""""""': '',
    // An escaped backslash does not start another escape sequence.
    r'"C:\\users\\new"': r'C:\users\new',
    r'"\\u0041"': r'\u0041',
    r'"\\\\u0041"': r'\\u0041',
    r'"\\\u0041\\"': r'\A\',
    r'"\u00e9 \"q\" \/ \n"': 'é "q" / \n',
    r'"""\\u0041 \n"""': r'\\u0041 \n',
    '""': '',
  };
  for (final MapEntry(key: literal, :value) in values.entries) {
    test('reads ${jsonEncode(literal)}', () {
      expect(
        _document('query Read { find(text: $literal) }'),
        'query Read { find(text: ${jsonEncode(value)}) }',
      );
    });
  }

  test('reads literals in defaults, directives, lists and input objects', () {
    const literal = '"""a\n  b"""';
    expect(
      _document(
        'query Read(\$text: String = $literal) { '
        'find(text: \$text, note: {text: $literal, tags: [$literal]}) '
        '@label(text: $literal) }',
      ),
      r'query Read($text: String = "a\nb") { '
      r'find(text: $text, note: {text: "a\nb", tags: ["a\nb"]}) '
      r'@label(text: "a\nb") }',
    );
  });

  test('literals with different values do not merge', () {
    expect(
      () => validate(
        schema: _schema,
        document: r'query Read { find(text: "A") find(text: "\\u0041") }',
      ),
      throwsFormatException,
    );
  });

  test('errors after a literal keep their position', () {
    for (final (source, position) in [
      (r'query Read { find(text: "\\u0041") missing }', '1:36:'),
      ('query Read { find(text: """a\n  b""") missing }', '2:9:'),
    ]) {
      expect(
        () => validateSources(
          schema: _schema,
          documents: {'read.graphql': source},
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            startsWith('read.graphql:$position'),
          ),
        ),
      );
    }
  });
}
