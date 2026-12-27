import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/cli.dart';

const _scalars = '''
scalars:
  Timestamp:
    type: DateTime
    import: package:calendar/private_codecs.dart
    fromJsonFunctionName: readPrivateDate
    toJsonFunctionName: writePrivateDate
''';
const _direct = ['--schema', 'schema.graphql', '--scalars', 'scalars.yaml'];
const _manifest = ['--config', 'calendar.fetch_quest.yaml'];
const _path = r'Available.$windows[].start';

void main() {
  final cli = setUpCli();
  late Directory workspace;
  File file(String name) => File(p.join(workspace.path, name));

  setUp(() {
    workspace = Directory.systemTemp.createTempSync('fetch_quest_audit_cli-');
    file('schema.graphql').writeAsStringSync('''
      scalar Timestamp
      input Window { start: Timestamp }
      type Query { available(windows: [Window!]!, label: String): Boolean! }
    ''');
    file('query.graphql').writeAsStringSync(r'''
      query Available($windows: [Window!]!) {
        available(windows: $windows, label: "private-label")
      }
    ''');
    file('scalars.yaml').writeAsStringSync(_scalars);
    file('calendar.fetch_quest.yaml').writeAsStringSync('''
schema: schema.graphql
operations: [query.graphql]
scalars: scalars.yaml
''');
  });
  tearDown(() => workspace.deleteSync(recursive: true));

  test('direct validation reports scalar risks only on request', () async {
    Future<ProcessResult> validate(List<String> flags) =>
        cli(workspace, ['validate', ..._direct, ...flags, 'query.graphql']);

    final plain = await validate([]);
    expect(plain.exitCode, 0, reason: '${plain.stderr}');
    expect(plain.stdout, contains('Validated 1 operation'));
    expect(plain.stdout, isNot(contains('Scalar audit:')));
    expect(plain.stderr, isEmpty);

    final audit = await validate(['--audit-scalars']);
    expect(audit.exitCode, 0, reason: '${audit.stderr}');
    expect(audit.stdout, contains('Validated 1 operation'));
    expect(audit.stdout, contains('Scalar audit: 1 '));
    expect(audit.stdout, isNot(contains(_path)));
    expect(audit.stderr, contains(_path));
    expect(audit.stderr, contains('Timestamp'));
    expect(audit.stderr, contains('rejectNullEncoding: true'));
    for (final marker in [
      'private-label',
      'private_codecs.dart',
      'readPrivateDate',
      'writePrivateDate',
    ]) {
      expect('${audit.stdout}${audit.stderr}', isNot(contains(marker)));
    }
  });

  test('manifest validation can fail on risks and pass after opt-in', () async {
    const strict = ['validate', ..._manifest, '--fail-on-scalar-risk'];
    for (final args in [
      strict,
      [...strict, '--audit-scalars'],
    ]) {
      final result = await cli(workspace, args);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect(result.stdout, contains('Validated 1 operation'));
      expect(result.stdout, contains('Scalar audit: 1 '));
      expect(result.stderr, contains(_path));
    }

    file('scalars.yaml')
        .writeAsStringSync('$_scalars    rejectNullEncoding: true\n');
    final fixed = await cli(workspace, strict);
    expect(fixed.exitCode, 0, reason: '${fixed.stderr}');
    expect(fixed.stdout, contains('Scalar audit: 0 '));
    expect(fixed.stderr, isEmpty);
    expect(file('calendar.fetch_quest.dart').existsSync(), isFalse);
  });

  test('validation errors prevent partial audit reports', () async {
    file('second.graphql').writeAsStringSync('query Broken { missing }');
    final result = await cli(workspace, [
      'validate',
      ..._direct,
      '--fail-on-scalar-risk',
      'query.graphql',
      'second.graphql',
    ]);
    expect(result.exitCode, 1);
    expect(result.stderr, contains('missing'));
    expect(result.stderr, isNot(contains(_path)));
    expect(result.stdout, isEmpty);
  });

  test('generate rejects both validation flags', () async {
    for (final flag in ['--audit-scalars', '--fail-on-scalar-risk']) {
      final result = await cli(workspace, [
        'generate',
        ..._direct,
        '--output',
        'output.dart',
        flag,
        'query.graphql',
      ]);
      expect(result.exitCode, 64, reason: flag);
      expect(result.stderr, contains('Usage:'));
      expect(file('output.dart').existsSync(), isFalse);
    }
  });
}
