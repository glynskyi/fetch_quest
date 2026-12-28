import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../example/scalar_annotations.dart' show scalarAnnotations;
import 'support/cli.dart';

void main() {
  final cli = setUpCli();

  test(
    'real grouped audits annotate the mapping once in either mode',
    () async {
      final dir = Directory.systemTemp.createTempSync('fq_annotations-');
      addTearDown(() => dir.deleteSync(recursive: true));
      for (final name in [
        'schema.graphql',
        'capacity.graphql',
        'update.graphql',
      ]) {
        File('example/patch/$name').copySync('${dir.path}/$name');
      }
      final mapping = File('${dir.path}/scalars.yaml');
      final guarded = File('example/patch/scalars.yaml').readAsStringSync();
      mapping.writeAsStringSync(
        guarded.replaceFirst(
          'rejectNullEncoding: true',
          'rejectNullEncoding: false',
        ),
      );
      Future<List<String>> validate({bool strict = false}) async {
        final result = await cli(dir, [
          'validate',
          '--group-scalars',
          '--json',
          if (strict) '--fail-on-scalar-risk',
          '--schema',
          'schema.graphql',
          '--scalars',
          'scalars.yaml',
          'capacity.graphql',
          'update.graphql',
        ]);
        expect(result.exitCode, strict ? 1 : 0, reason: '${result.stderr}');
        return scalarAnnotations(result.stdout as String);
      }

      const message =
          ' file=scalars.yaml,line=2,col=3::SeatCount accepts a null '
          'encoder result at 2 positions (e.g. '
          r'SetCapacity.$capacity, UpdateShows.$shows[].capacity). '
          'Consider rejectNullEncoding: true.';
      expect(await validate(), ['::warning$message']);
      expect(await validate(strict: true), ['::error$message']);
      mapping.writeAsStringSync(guarded);
      expect(await validate(), isEmpty);
    },
  );

  const sample = {
    'operation': 'Find',
    'variable': 'slots',
    'path': r'Find.$slots[][].end',
  };
  const group = {
    'scalar': 'Timestamp',
    'count': 1,
    'suggestion': {'rejectNullEncoding': true},
    'examples': [sample],
  };
  const audit = {
    'mappingFile': 'lib/Čas a datum.yaml',
    'riskCount': 1,
    'groups': [group],
  };
  const report = {
    'version': 1,
    'status': 'valid',
    'metadataWarnings': ['private-value\n::error::secret'],
    'summary': {'operationCount': 1, 'fragmentCount': 0, 'documentCount': 1},
    'scalarAudit': audit,
  };
  String withAudit(Object? value) =>
      jsonEncode({...report, 'scalarAudit': value});

  test(
    'older reports target a file and hidden filenames leave no location',
    () {
      expect(
        scalarAnnotations(jsonEncode(report)).single,
        startsWith('::warning file=lib/Čas a datum.yaml::Timestamp '),
      );
      final result = scalarAnnotations(
        withAudit({
          'mappingFile': null,
          'riskCount': 5,
          'groups': [
            {...group, 'line': 2, 'column': 3},
            {
              ...group,
              'scalar': 'Zone',
              'count': 4,
              'examples': [
                for (final field in ['a', 'b', 'c'])
                  {
                    ...sample,
                    'path': r'Find.$slots[][].' + field,
                    'value': 'private-value',
                  },
              ],
              'extra': 'private-value\n::add-mask::secret',
            },
          ],
        }),
      );
      expect(result, hasLength(2));
      expect(result.first, startsWith('::warning::Timestamp '));
      expect(result.last, startsWith('::warning::Zone '));
      expect(
        result.last,
        contains(
          r'4 positions (e.g. Find.$slots[][].a, Find.$slots[][].b, Find.$slots[][].c)',
        ),
      );
      expect(result.join(), isNot(contains('private-value')));
      expect(result.join(), isNot(contains('\n')));
    },
  );

  test('rejects failed, skipped, detailed and incomplete reports', () {
    for (final broken in [
      {...report, 'version': 1.0},
      {...report, 'version': 2},
      for (final status in ['invalid', 'inputError', 'unknown'])
        {...report, 'status': status},
      {...report, 'summary': null},
      {...report, 'metadataWarnings': null},
      {...report, 'scalarAudit': null},
      for (final change in [
        {'findings': <Object>[]},
        {'groups': <Object>[]},
        {'riskCount': 2},
        {'riskCount': 1.0},
        {
          'riskCount': 2,
          'groups': [group, group],
        },
      ])
        {
          ...report,
          'scalarAudit': {...audit, ...change},
        },
      {
        ...report,
        'status': 'scalarRisk',
        'scalarAudit': {...audit, 'riskCount': 0, 'groups': <Object>[]},
      },
    ]) {
      expect(
        () => scalarAnnotations(jsonEncode(broken)),
        throwsFormatException,
      );
    }
  });

  test('rejects unsafe labels, invalid coordinates and forged examples', () {
    for (final file in [
      '../secret.yaml',
      '/tmp/secret.yaml',
      'lib/../secret.yaml',
      'a,b',
      'a::b',
      'a%0Ab',
      'a\n::error::secret',
      'a\rb',
      'a\u2028b',
      'a\x1bb',
    ]) {
      expect(
        () => scalarAnnotations(withAudit({...audit, 'mappingFile': file})),
        throwsFormatException,
      );
    }
    for (final change in [
      {'file': 'other.yaml'},
      {'line': 0, 'column': 2},
      {'line': 2, 'column': '3'},
      {'line': 2},
      {'scalar': 'Date\n::error::secret'},
      {'count': 0},
      {
        'suggestion': {'rejectNullEncoding': false},
      },
      {'examples': <Object>[]},
      for (final field in [
        {'variable': 'other'},
        {'operation': 'Other'},
        {'path': r'Find.$slots[0]'},
        {'path': r'Find.$slots%0A'},
        {'path': '\n::warning::secret'},
      ])
        {
          'examples': [
            {...sample, ...field},
          ],
        },
    ]) {
      final input = withAudit({
        ...audit,
        'groups': [
          {...group, ...change},
        ],
      });
      expect(() => scalarAnnotations(input), throwsFormatException);
    }
  });

  test(
    'malformed stdin and invalid last groups emit no partial commands',
    () async {
      for (final input in [
        'private-value\n::error::secret',
        withAudit({
          ...audit,
          'riskCount': 2,
          'groups': [
            group,
            {'private-value': 'secret'},
          ],
        }),
      ]) {
        final process = await Process.start(Platform.resolvedExecutable, [
          'example/scalar_annotations.dart',
        ]);
        process.stdin.write(input);
        await process.stdin.close();
        expect(await process.stdout.transform(utf8.decoder).join(), isEmpty);
        expect(
          (await process.stderr.transform(utf8.decoder).join()).trim(),
          'Expected a complete version 1 grouped scalar audit.',
        );
        expect(await process.exitCode, 1);
      }
    },
  );
}
