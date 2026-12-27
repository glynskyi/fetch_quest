import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../example/scalar_baseline.dart' show scalarBaseline;
import 'support/cli.dart';

void main() {
  final cli = setUpCli();

  test(
    'a move beyond the three examples changes only the detailed audit',
    () async {
      final dir = Directory.systemTemp.createTempSync('fq_baseline-');
      addTearDown(() => dir.deleteSync(recursive: true));
      File file(String name) => File(p.join(dir.path, name));
      final mapping = file('scalars.yaml')
        ..writeAsStringSync('''
scalars:
  Timestamp:
    type: DateTime
    import: private_codecs.dart
    fromJsonFunctionName: readDate
    toJsonFunctionName: writeDate
''');
      file('query.graphql').writeAsStringSync(r'''
      query Recent($at: Timestamp) { available(at: $at) }
      query Find($slots: [Slot!]) { available(slots: $slots, label: "private-label") }
    ''');
      void schema(String last) => file('schema.graphql').writeAsStringSync('''
      scalar Timestamp
      input Slot { start: Timestamp end: Timestamp due: Timestamp $last: Timestamp }
      type Query { available(at: Timestamp, slots: [Slot!], label: String): Boolean }
    ''');

      Future<String> report({bool group = false}) async {
        final result = await cli(dir, [
          'validate',
          '--json',
          group ? '--group-scalars' : '--audit-scalars',
          '--schema',
          'schema.graphql',
          '--scalars',
          'scalars.yaml',
          'query.graphql',
        ]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        return result.stdout as String;
      }

      schema('sent');
      final grouped = await report(group: true);
      expect(() => scalarBaseline(grouped), throwsFormatException);
      final before = scalarBaseline(await report());
      expect(before, [
        r'Find.$slots[].due Timestamp',
        r'Find.$slots[].end Timestamp',
        r'Find.$slots[].sent Timestamp',
        r'Find.$slots[].start Timestamp',
        r'Recent.$at Timestamp',
      ]);

      schema('received');
      expect(await report(group: true), grouped);
      final after = scalarBaseline(await report());
      expect(after.length, before.length);
      expect(after.where((row) => !before.contains(row)), [
        r'Find.$slots[].received Timestamp',
      ]);
      expect(before.where((row) => !after.contains(row)), [
        r'Find.$slots[].sent Timestamp',
      ]);

      mapping.writeAsStringSync(
        '    rejectNullEncoding: true\n',
        mode: FileMode.append,
      );
      expect(scalarBaseline(await report()), isEmpty);
    },
  );

  const finding = {
    'operation': 'Find',
    'variable': 'slots',
    'path': r'Find.$slots[][].end',
    'scalar': 'Timestamp',
    'extra': 'private-value',
  };
  const report = {
    'version': 1,
    'status': 'valid',
    'scalarAudit': {
      'riskCount': 1,
      'findings': [finding],
    },
  };

  test('only GraphQL names and list markers survive projection', () {
    expect(scalarBaseline(jsonEncode(report)), [
      r'Find.$slots[][].end Timestamp',
    ]);
    for (final broken in [
      {...finding, 'operation': 'Other'},
      {...finding, 'variable': 'other'},
      {...finding, 'path': r'Find.$slots[0].end'},
      {...finding, 'scalar': 'Timestamp\nprivate-value'},
      {...finding, 'path': null},
      finding, // A duplicate is not a second finding.
    ]) {
      expect(
        () => scalarBaseline(
          jsonEncode({
            ...report,
            'scalarAudit': {
              'riskCount': 2,
              'findings': [finding, broken],
            },
          }),
        ),
        throwsFormatException,
      );
    }
  });

  test('missing, failed or incomplete audits cannot clear a baseline', () {
    for (final invalid in [
      {...report, 'version': 2},
      for (final status in ['invalid', 'inputError', 'scalarRisk'])
        {...report, 'status': status},
      {...report, 'scalarAudit': null},
      {
        ...report,
        'scalarAudit': {'riskCount': 1, 'findings': <Object>[]},
      },
      {
        ...report,
        'scalarAudit': {'riskCount': 0, 'groups': <Object>[]},
      },
    ]) {
      expect(() => scalarBaseline(jsonEncode(invalid)), throwsFormatException);
    }
  });

  test('malformed stdin fails without echoing source text', () async {
    final process = await Process.start(Platform.resolvedExecutable, [
      'example/scalar_baseline.dart',
    ]);
    process.stdin.write('private-value');
    await process.stdin.close();
    expect(await process.stdout.transform(utf8.decoder).join(), isEmpty);
    expect(
      await process.stderr.transform(utf8.decoder).join(),
      isNot(contains('private-value')),
    );
    expect(await process.exitCode, 1);
  });
}
