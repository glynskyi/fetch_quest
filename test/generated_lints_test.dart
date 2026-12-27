import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _schema = '''
scalar Payload
scalar Instant
enum Status { DRAFT LIVE }
input Filter { status: Status after: Instant by: Choice index0: [[Instant]] }
input Choice @oneOf { exact: Instant in_list: [[Status]] class: [Filter!] }
type Query { results(filter: Filter): [Result!]! }
interface Result { id: ID! }
type Book implements Result {
  id: ID!
  cover: Payload
  published: Instant!
  status: Status!
  ratings: [Float]
}
type Author implements Result { id: ID! name: String score: Float! }
''';

const _document = r'''
query Search($filter: Filter) {
  results(filter: $filter) {
    ...Identity
    ... on Book { cover published status ratings }
    ... on Author { name score }
  }
}
fragment Identity on Result { id }
''';

// First use visits dart:typed_data before dart:core and payload before clock.
const _scalars = {
  'Payload': ScalarMapping(
    type: 'Uint8List',
    typeImport: 'dart:typed_data',
    import: 'payload.dart',
    fromJsonFunctionName: 'decode',
    toJsonFunctionName: 'encode',
  ),
  'Instant': ScalarMapping(
    type: 'DateTime',
    import: 'clock.dart',
    fromJsonFunctionName: 'decode',
    toJsonFunctionName: 'encode',
    rejectNullEncoding: true,
  ),
};

void main() {
  test(
    'generated libraries pass strict consumer lints in both enum modes',
    () async {
      final dir = Directory.systemTemp.createTempSync('fq_lints-');
      addTearDown(() => dir.deleteSync(recursive: true));
      File file(String name) => File(p.join(dir.path, name));

      // Resolve relative package roots before moving the config to the fixture.
      final config = File('.dart_tool/package_config.json');
      final json =
          jsonDecode(config.readAsStringSync()) as Map<String, dynamic>;
      for (final package
          in (json['packages'] as List).cast<Map<String, dynamic>>()) {
        package['rootUri'] = config.absolute.uri
            .resolve(package['rootUri'] as String)
            .toString();
      }
      file('.dart_tool/package_config.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(json));
      file('analysis_options.yaml').writeAsStringSync('''
include: package:lints/recommended.yaml
analyzer:
  language:
    strict-casts: true
    strict-inference: true
    strict-raw-types: true
linter:
  rules:
    avoid_dynamic_calls: true
    cast_nullable_to_non_nullable: true
    directives_ordering: true
    prefer_const_constructors: true
    unnecessary_ignore: true
    unnecessary_type_name_in_constructor: true
    use_primary_constructors: true
    use_super_parameters: true
''');
      file('payload.dart').writeAsStringSync('''
import 'dart:convert';
import 'dart:typed_data';
Uint8List decode(String text) => base64Decode(text);
String encode(Uint8List bytes) => base64Encode(bytes);
''');
      file('clock.dart').writeAsStringSync('''
DateTime decode(String text) => DateTime.parse(text);
String encode(DateTime time) => time.toIso8601String();
''');
      for (final policy in UnknownEnumPolicy.values) {
        file('${policy.name}.dart').writeAsStringSync(
          generate(
            schema: _schema,
            document: _document,
            scalars: _scalars,
            unknownEnums: policy,
          ),
        );
      }
      // Check naming lints with and without snake_case in a plain query.
      for (final (query, name) in [
        ('Search', 'results'),
        ('Find_Results', 'find_results'),
      ]) {
        file('$name.dart').writeAsStringSync(
          generate(
            schema: _schema,
            document: 'query $query { $name: results { id } }',
          ),
        );
      }
      final result = await Process.run(Platform.resolvedExecutable, [
        'analyze',
        '--fatal-infos',
        '.',
      ], workingDirectory: dir.path);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    },
  );
}
