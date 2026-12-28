@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/cli.dart';

void main() {
  final cli = setUpCli();
  late Directory app;
  File file(String name) => File(p.join(app.path, name));

  setUp(() {
    app = Directory.systemTemp.createTempSync('fq_helpers-');
    addTearDown(() => app.delete(recursive: true));
    Directory(p.join(app.path, 'tool')).createSync();
    for (final name in ['scalar_annotations.dart', 'scalar_baseline.dart']) {
      File('example/$name').copySync(file('tool/$name').path);
    }
  });

  test('both scripts pass strict local and constructor lints', () async {
    file('analysis_options.yaml').writeAsStringSync('''
analyzer:
  language:
    strict-casts: true
    strict-inference: true
    strict-raw-types: true
linter:
  rules:
    - prefer_final_locals
    - unnecessary_type_name_in_constructor
    - use_declaring_parameters
    - use_primary_constructors
''');
    final result = await Process.run(Platform.resolvedExecutable, [
      'analyze',
      '--fatal-infos',
      'tool',
    ], workingDirectory: app.path);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  test('two manifests annotate one shared key until it is guarded', () async {
    const mapping = 'спільні типи.yaml';
    const sources = ['capacity', 'update'];
    for (final name in ['schema', ...sources]) {
      final path = '$name.graphql';
      File('example/patch/$path').copySync(file(path).path);
    }
    for (final name in sources) {
      file('$name.fetch_quest.yaml').writeAsStringSync('''
schema: schema.graphql
operations: [$name.graphql]
scalars: "$mapping"
''');
    }
    final guarded = File('example/patch/scalars.yaml').readAsStringSync();
    Future<String> annotate({required bool strict, required bool guard}) async {
      file(mapping).writeAsStringSync(
        guard ? guarded : guarded.replaceFirst('true', 'false'),
      );
      for (final name in sources) {
        final report = await cli(app, [
          'validate',
          '--config',
          '$name.fetch_quest.yaml',
          '--group-scalars',
          '--json',
          if (strict) '--fail-on-scalar-risk',
        ]);
        expect(
          report.exitCode,
          strict && !guard ? 1 : 0,
          reason: '${report.stdout}',
        );
        file('$name.json').writeAsStringSync(report.stdout as String);
      }
      final result = await Process.run(
        Platform.resolvedExecutable,
        [
          'tool/scalar_annotations.dart',
          for (final name in sources) '$name.json',
        ],
        workingDirectory: app.path,
        stdoutEncoding: utf8,
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stderr, isEmpty);
      return result.stdout as String;
    }

    const message =
        ' file=$mapping,line=2,col=3::SeatCount accepts a null '
        'encoder result at 2 positions (e.g. '
        r'SetCapacity.$capacity, UpdateShows.$shows[].capacity). '
        'Consider rejectNullEncoding: true.';
    expect(await annotate(strict: false, guard: false), '::warning$message\n');
    expect(await annotate(strict: true, guard: false), '::error$message\n');
    expect(await annotate(strict: true, guard: true), isEmpty);
  });
}
