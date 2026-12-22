import 'dart:io';

import 'package:fetch_quest/generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/cli.dart';

const _schema = '''
  type Query { statuses(filter: Filter, old: Status): [[Status]!]! }
  input Filter { include: [Status!]! }
  enum Status { READY DONE UNKNOWN raw isKnown index name value values }
''';

const _document = r'''
  query States($filter: Filter, $old: Status) {
    statuses(filter: $filter, old: $old)
  }
''';

void main() {
  for (final policy in UnknownEnumPolicy.values) {
    test(
      'enum JSON uses the wire name with $policy and a toJson collision',
      () async {
        final source = generate(
          schema: 'type Query { status: State! } enum State { toJson OPEN }',
          document: 'query Check { status }',
          unknownEnums: policy,
        );
        await _run(source, r'''
        import 'dart:convert';
        void main() {
          assert(State.fromJson('toJson').toJson() == 'toJson');
          assert(jsonEncode([State.OPEN]) == '["OPEN"]');
        }
      ''');
      },
    );
  }

  test(
    'default output stays strict and literals must belong to the schema',
    () {
      final strict = generate(schema: _schema, document: _document);
      expect(strict, contains('enum Status('));
      expect(strict, isNot(contains('StatusUnknown')));
      expect(
        generateSources(
          schema: _schema,
          documents: const {'states': _document},
          unknownEnums: UnknownEnumPolicy.reject,
        ),
        strict,
      );
      expect(
        () => generate(
          schema: _schema,
          document: 'query Invalid { statuses(old: FUTURE) }',
          unknownEnums: UnknownEnumPolicy.preserve,
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'preserved enums compile, decode, match and round-trip in inputs',
    () async {
      final source = generate(
        schema: _schema,
        document: _document,
        unknownEnums: UnknownEnumPolicy.preserve,
      );
      expect(
        source,
        generateSources(
          schema: _schema,
          documents: const {'q': _document},
          unknownEnums: UnknownEnumPolicy.preserve,
        ),
      );
      await _run(source, _consumer);
    },
  );

  test('allocates fresh variant names next to colliding user types', () async {
    final strict = generate(
      schema: 'type Query { match: RegExp! } enum RegExp { OK }',
      document: 'query Read { match }',
    );
    expect(strict, contains('enum RegExp('));
    final code = generate(
      schema: '''
        type Query { pick: Phase! index: PhaseKnown! one: PhaseUnknown! raw: RegExp! }
        enum Phase { PhaseKnown PhaseUnknown PhaseKnown2 fromJson isKnown }
        enum PhaseKnown { OK }
        enum PhaseUnknown { OK }
        enum RegExp { OK }
      ''',
      document: 'query Read { pick index one raw }',
      unknownEnums: UnknownEnumPolicy.preserve,
    );
    await _run(code, '''
      void main() {
        final data = const Read().decode({
          'pick': 'PhaseKnown2', 'index': 'FUTURE', 'one': 'OK', 'raw': 'OK',
        });
        assert(data.pick.isKnown && data.pick.value == 'PhaseKnown2');
        assert(!data.index.isKnown && data.one.isKnown && data.raw.isKnown);
      }
    ''');
  });

  final runCli = setUpCli();
  test('CLI honors the policy when checking stale output', () async {
    final dir = _workspace();
    File(p.join(dir.path, 'schema.graphql')).writeAsStringSync(_schema);
    File(p.join(dir.path, 'q.graphql')).writeAsStringSync(_document);
    Future<ProcessResult> cli(List<String> flags) => runCli(dir, [
      'generate',
      '--schema',
      'schema.graphql',
      '--output',
      'test.dart',
      ...flags,
      'q.graphql',
    ]);
    const preserve = ['--unknown-enums', 'preserve'];
    final initial = await cli(preserve);
    expect(initial.exitCode, 0, reason: '${initial.stderr}');
    final generated = File(p.join(dir.path, 'test.dart'));
    final original = generated.readAsStringSync();
    expect(original, contains('sealed class Status'));
    expect((await cli([...preserve, '--check'])).exitCode, 0);
    expect((await cli(['--check'])).exitCode, 1);
    expect((await cli(['--unknown-enums', 'ignore'])).exitCode, 64);
    expect(generated.readAsStringSync(), original);
  });
}

Directory _workspace() {
  final dir = Directory.systemTemp.createTempSync('fetch_quest_enums-');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

Future<void> _run(String source, String program) async {
  final dir = _workspace();
  File(p.join(dir.path, 'generated.dart')).writeAsStringSync(source);
  File(p.join(dir.path, 'main.dart'))
      .writeAsStringSync("import 'generated.dart';\n$program");
  final result = await Process.run(Platform.resolvedExecutable, [
    '--packages=${p.absolute('.dart_tool', 'package_config.json')}',
    '--enable-asserts',
    'main.dart',
  ], workingDirectory: dir.path);
  expect(result.exitCode, 0, reason: '${result.stderr}\n${result.stdout}');
}

const _consumer = r'''
import 'package:fetch_quest/fetch_quest.dart';

String display(Status status) => switch (status) {
  StatusKnown(:final value) => value,
  StatusUnknown(:final value) => 'future: $value',
};

void main() {
  final data = const States().decode({
    'statuses': [
      ['READY', 'AWAITING_2', null, 'UNKNOWN', 'raw', 'value', 'isKnown'],
      ['DONE', 'AWAITING_2', 'ARCHIVED'],
    ],
  });
  final first = data.statuses.first;
  final future = first[1]!;
  assert(identical(first.first, Status.READY));
  assert(Status.values.length == 9);
  assert(display(first.first!) == 'READY');
  assert(first[2] == null);
  assert(first[3]!.isKnown && identical(first[3], Status.UNKNOWN));
  assert(first.skip(4).every((s) => s!.isKnown));
  assert(!future.isKnown && future.value == 'AWAITING_2');
  assert(future.toJson() == 'AWAITING_2');
  assert(display(future) == 'future: AWAITING_2');
  assert(future == data.statuses.last[1]);
  assert({future, data.statuses.last[1], data.statuses.last[2]}.length == 2);
  assert(!Status.values.contains(future));
  final send = States(
    old: Optional.value(future),
    filter: Optional.value(Filter(include: [Status.READY, future])),
  ).variables;
  assert(send['old'] == 'AWAITING_2');
  final filter = send['filter'] as Map<String, Object?>;
  assert((filter['include'] as List<Object?>).join(',') == 'READY,AWAITING_2');
  for (final bad in [null, 1, true, '', 'no spaces', 'A\n', '9BAD', '__x',
                     'null', 'true', 'false', 'é', [], {}]) {
    try {
      Status.fromJson(bad);
      throw StateError('Accepted malformed value $bad');
    } on FormatException {
      // Malformed wire data is never a forward-compatible enum case.
    }
  }
}
''';
