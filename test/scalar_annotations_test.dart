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

  String located(
    List<String> fields, {
    int? count,
    bool strict = false,
    String? file = 'lib/shared.yaml',
    bool? relative,
    int line = 2,
    int column = 3,
    String scalar = 'Timestamp',
  }) => jsonEncode({
    ...report,
    if (strict) 'status': 'scalarRisk',
    'scalarAudit': {
      'mappingFile': file,
      'mappingFileIsRelative': ?relative,
      'riskCount': count ?? fields.length,
      'groups': [
        {
          ...group,
          'file': file,
          'line': line,
          'column': column,
          'scalar': scalar,
          'count': count ?? fields.length,
          'examples': [
            for (final field in fields)
              {
                ...sample,
                'path': r'Find.$slots[][].' + field,
                'value': 'private-value\n::error::secret',
              },
          ],
        },
      ],
    },
  });

  Future<ProcessResult> annotate(List<String?> inputs) async {
    final dir = Directory.systemTemp.createTempSync('fq_annotations-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final files = <String>[];
    for (final input in inputs) {
      final file = File('${dir.path}/private-path-${files.length}.json');
      if (input != null) file.writeAsStringSync(input);
      files.add(file.path);
    }
    return Process.run(Platform.resolvedExecutable, [
      'example/scalar_annotations.dart',
      ...files,
    ], stdoutEncoding: utf8);
  }

  test(
    'shared mappings combine distinct paths in order and keep errors',
    () async {
      final result = await annotate([
        located(['b', 'a']),
        located(['a', 'c'], strict: true),
        located(['d', 'a']),
        located(['b', 'a']),
      ]);
      expect(result.exitCode, 0);
      expect(result.stderr, isEmpty);
      expect(
        (result.stdout as String).trim(),
        '::error file=lib/shared.yaml,line=2,col=3::Timestamp accepts a null '
        'encoder result at 4 positions (e.g. '
        r'Find.$slots[][].b, Find.$slots[][].a, Find.$slots[][].c). '
        'Consider rejectNullEncoding: true.',
      );
    },
  );

  test('bare labels merge only with other confirmed relative labels', () async {
    const file = 'shared.yaml';
    final result = await annotate([
      located(['a'], file: file),
      located(['b'], file: file, relative: true),
      located(['c'], file: file, strict: true),
      located(['d'], file: file, relative: true, strict: true),
      located(['e'], file: file, relative: false),
    ]);
    expect(result.exitCode, 0);
    final lines = const LineSplitter().convert(result.stdout as String);
    const key = 'file=shared.yaml,line=2,col=3::Timestamp';
    expect(lines, [
      startsWith('::warning $key '),
      startsWith('::error $key '),
      startsWith('::error $key '),
      startsWith('::warning $key '),
    ]);
    expect(lines.first, contains(r'at 1 position (e.g. Find.$slots[][].a)'));
    expect(
      lines[1],
      contains(r'at 2 positions (e.g. Find.$slots[][].b, Find.$slots[][].d)'),
    );
    expect(lines[2], contains(r'at 1 position (e.g. Find.$slots[][].c)'));
    expect(lines.last, contains(r'at 1 position (e.g. Find.$slots[][].e)'));
  });

  test(
    'truncated groups give a lower bound even when samples overlap',
    () async {
      final truncated = located(['a', 'b', 'c'], count: 8);
      final result = await annotate([
        truncated,
        truncated,
        located(['a', 'd']),
        located(['a', 'b', 'c'], count: 4, line: 4),
        located(['d', 'e'], line: 4),
      ]);
      expect(result.exitCode, 0);
      final lines = const LineSplitter().convert(result.stdout as String);
      expect(lines, hasLength(2));
      expect(lines.first, contains('at least 8 positions'));
      expect(lines.last, contains('at least 5 positions'));
    },
  );

  test(
    'distinct and incomplete locations stay separate in argument order',
    () async {
      final legacy = jsonEncode(report);
      final hidden = located(['a'], file: null);
      final result = await annotate([
        located(['a']),
        legacy,
        located(['a'], line: 7),
        located(['a'], column: 8),
        located(['a'], file: 'lib/other.yaml'),
        located(['a'], scalar: 'Zone'),
        hidden,
        legacy,
        hidden,
        located(['a']),
      ]);
      expect(result.exitCode, 0);
      final lines = const LineSplitter().convert(result.stdout as String);
      expect(lines, [
        startsWith('::warning file=lib/shared.yaml,line=2,col=3::Timestamp '),
        startsWith('::warning file=lib/Čas a datum.yaml::Timestamp '),
        startsWith('::warning file=lib/shared.yaml,line=7,col=3::Timestamp '),
        startsWith('::warning file=lib/shared.yaml,line=2,col=8::Timestamp '),
        startsWith('::warning file=lib/other.yaml,line=2,col=3::Timestamp '),
        startsWith('::warning file=lib/shared.yaml,line=2,col=3::Zone '),
        startsWith('::warning::Timestamp '),
        startsWith('::warning file=lib/Čas a datum.yaml::Timestamp '),
        startsWith('::warning::Timestamp '),
      ]);
      expect(lines.first, contains('at 1 position '));
    },
  );

  test('unreadable or invalid later files suppress every command', () async {
    for (final invalid in [
      null,
      'private-value\n::error::secret',
      located(['a', 'b', 'c\n::error::secret']),
      jsonEncode({...report, 'status': 'inputError'}),
    ]) {
      final result = await annotate([
        located(['a', 'b', 'c']),
        invalid,
      ]);
      expect(result.exitCode, 1);
      expect(result.stdout, isEmpty);
      expect(
        (result.stderr as String).trim(),
        invalid == null
            ? 'Could not read a grouped scalar audit.'
            : 'Expected a complete version 1 grouped scalar audit.',
      );
    }
  });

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
        {'mappingFileIsRelative': null},
        {'mappingFileIsRelative': 'true'},
        {'mappingFileIsRelative': true, 'mappingFile': null},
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
      r'C:\private\secret.yaml',
      r'\\server\private\secret.yaml',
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
