import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/cli.dart';

const _fileName = 'скаляри.yaml';
const _mappings = '''
scalars:
  Timestamp:
    type: DateTime
    import: calendar.dart
    fromJsonFunctionName: readTime
    toJsonFunctionName: writeTime
  Zone:
    type: String
    import: calendar.dart
    fromJsonFunctionName: readZone
    toJsonFunctionName: writeZone
''';

Future<List<int>> _baseline(String report) async {
  final process = await Process.start(Platform.resolvedExecutable, [
    'example/scalar_baseline.dart',
  ]);
  final output = process.stdout.expand((bytes) => bytes).toList();
  final errors = process.stderr.transform(utf8.decoder).join();
  process.stdin.add(utf8.encode(report));
  await process.stdin.close();
  expect(await process.exitCode, 0, reason: await errors);
  return output;
}

void main() {
  final cli = setUpCli();
  late Directory dir;
  File file(String name) => File(p.join(dir.path, name));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('fq_report-');
    file(_fileName).writeAsStringSync(_mappings);
    file('schema.graphql').writeAsStringSync('''
      scalar Timestamp
      scalar Zone
      input Window { start: Timestamp, end: Timestamp, zone: Zone }
      type Query { available(windows: [Window!]): Boolean }
    ''');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  String query(int i) =>
      'query Find$i(\$windows: [Window!]) { available(windows: \$windows) }';

  Future<String> report(String flag, {int exit = 0}) async {
    final result = await cli(dir, [
      'validate',
      '--json',
      flag,
      '--schema',
      'schema.graphql',
      '--scalars',
      _fileName,
      'query.graphql',
    ]);
    expect(result.exitCode, exit, reason: '${result.stderr}');
    expect(result.stderr, isEmpty);
    return result.stdout as String;
  }

  test(
    'moving a YAML key changes both reports but preserves baseline bytes',
    () async {
      file('query.graphql').writeAsStringSync(query(0));
      Future<List<int>> check(int line) async {
        final detailed = await report('--audit-scalars');
        final grouped = await report('--group-scalars');
        for (final (raw, key) in [
          (detailed, 'findings'),
          (grouped, 'groups'),
        ]) {
          final json = jsonDecode(raw) as Map<String, dynamic>;
          final audit = json['scalarAudit'] as Map<String, dynamic>;
          final rows = audit[key] as List<dynamic>;
          expect(rows.last, containsPair('scalar', 'Zone'));
          expect(rows.last, containsPair('file', _fileName));
          expect(rows.last, containsPair('line', line));
          expect(rows.last, containsPair('column', 3));
        }
        return _baseline(detailed);
      }

      final before = await check(7);
      expect(const LineSplitter().convert(utf8.decode(before)), [
        r'Find0.$windows[].end Timestamp',
        r'Find0.$windows[].start Timestamp',
        r'Find0.$windows[].zone Zone',
      ]);
      file(_fileName).writeAsStringSync(
        _mappings.replaceFirst('  Zone:', '\n  # Local time\n  Zone:'),
      );
      expect(await check(9), before);
    },
  );

  test(
    'large strict audits preserve every UTF-8 finding in traversal order',
    () async {
      const count = 192;
      final queries = file('query.graphql')
        ..writeAsStringSync(List.generate(count, query).join('\n'));
      const strict = '--fail-on-scalar-risk';
      final raw = await report(strict, exit: 1);
      expect(utf8.encode(raw).length, greaterThan(64 * 1024));
      expect(jsonDecode(raw), {
        'version': 1,
        'status': 'scalarRisk',
        'summary': {
          'operationCount': count,
          'fragmentCount': 0,
          'documentCount': 1,
        },
        'metadataWarnings': <String>[],
        'scalarAudit': {
          'mappingFile': _fileName,
          'riskCount': count * 3,
          'findings': [
            for (var i = 0; i < count; i++)
              for (final field in ['start', 'end', 'zone'])
                {
                  'operation': 'Find$i',
                  'variable': 'windows',
                  'path': 'Find$i.\$windows[].$field',
                  'scalar': field == 'zone' ? 'Zone' : 'Timestamp',
                  'file': _fileName,
                  'line': field == 'zone' ? 7 : 2,
                  'column': 3,
                },
          ],
        },
      });

      queries.writeAsStringSync(
        '\nquery Broken { missing }',
        mode: FileMode.append,
      );
      expect(jsonDecode(await report(strict, exit: 1)), {
        'version': 1,
        'status': 'invalid',
        'metadataWarnings': <String>[],
        'summary': null,
        'scalarAudit': null,
        'error': {
          'code': 'graphqlValidation',
          'file': 'query.graphql',
          'line': count + 1,
          'column': 16,
        },
      });
    },
  );
}
