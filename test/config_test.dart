import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/config.dart';
import 'package:fetch_quest/generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/cli.dart';

const _manifest = 'lib/books.fetch_quest.yaml';
const _schema = 'enum Status { OPEN } type Query { status: Status! }';
const _config = '''
schema: lib/schema.graphql
operations:
  - 'lib/**/*.graphql'
  - lib/nested/read.graphql
unknown_enums: preserve
''';

void main() {
  Future<FetchQuestProject> load(
    String config, {
    String name = _manifest,
    String schema = _schema,
    Iterable<String>? found,
  }) {
    final assets = {
      name: config,
      'lib/schema.graphql': schema,
      'lib/nested/read.graphql': 'query Read { status }',
      'lib/another.graphql': 'query Another { status }',
    };
    return FetchQuestProject.load(
      name,
      read: (path) async => assets[path]!,
      find: (pattern) =>
          Stream.fromIterable(found ?? assets.keys.where(pattern.matches)),
    );
  }

  test(
    'one output per manifest, sorted unique documents, schema excluded',
    () async {
      final project = await load(_config);
      expect(project.inputPaths, [
        _manifest,
        'lib/schema.graphql',
        'lib/another.graphql',
        'lib/nested/read.graphql',
      ]);
      expect(project.outputPath, 'lib/books.fetch_quest.dart');
      expect(project.documentCount, 2);
      expect(project.validate(), (
        operationCount: 2,
        fragmentCount: 0,
        documentCount: 2,
      ));
      expect(
        project.generate(),
        generateSources(
          schema: _schema,
          documents: {
            'lib/nested/read.graphql': 'query Read { status }',
            'lib/another.graphql': 'query Another { status }',
          },
          unknownEnums: UnknownEnumPolicy.preserve,
        ),
      );
    },
  );

  test(
    'allows deprecated implementations only when enabled in the manifest',
    () async {
      const schema = '''
interface Tracked { status: String }
type Query implements Tracked { status: String @deprecated }
''';
      for (final config in [
        _config,
        '${_config}allow_deprecated_implementations: false',
      ]) {
        final project = await load(config, schema: schema);
        expect(project.validate, throwsFormatException);
        expect(project.generate, throwsFormatException);
      }
      final project = await load(
        '${_config}allow_deprecated_implementations: true',
        schema: schema,
      );
      expect(project.validate().operationCount, 2);
      expect(project.generate(), contains('status'));
    },
  );

  test(
    'normalizes finder paths before excluding inputs and duplicates',
    () async {
      final project = await load(
        "schema: lib/schema.graphql\noperations: ['lib/*.graphql']",
        found: [
          './lib/schema.graphql',
          './lib/another.graphql',
          'lib//./another.graphql',
          r'.\lib\another.graphql',
          'lib/nested/read.graphql',
        ],
      );
      expect(project.inputPaths, [
        _manifest,
        'lib/schema.graphql',
        'lib/another.graphql',
      ]);
      expect(project.validate(), (
        operationCount: 1,
        fragmentCount: 0,
        documentCount: 1,
      ));
    },
  );

  test('matches Windows finder paths against overlapping patterns', () async {
    final project = await load(
      _config,
      found: [r'.\lib\schema.graphql', r'lib\nested\read.graphql'],
    );
    expect(project.inputPaths, [
      _manifest,
      'lib/schema.graphql',
      'lib/nested/read.graphql',
    ]);
  });

  test('rejects absolute paths and traversal from the finder', () async {
    for (final unsafe in [
      '/lib/another.graphql',
      r'C:\lib\another.graphql',
      r'\\host\share\another.graphql',
      '../lib/another.graphql',
      r'lib\..\lib\another.graphql',
    ]) {
      await expectLater(
        load(_config, found: ['lib/nested/read.graphql', unsafe]),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('package-relative'),
          ),
        ),
        reason: unsafe,
      );
    }
  });

  test(
    'rejects invalid manifests with the filename in the diagnostic',
    () async {
      for (final config in [
        '',
        '[]',
        'schema: [',
        'schema: lib/schema.graphql',
        'schema: lib/schema.graphql\noperations: []',
        'schema: lib/schema.graphql\noperations: [lib/schema.graphql]',
        'schema: lib/schema.graphql\noperations: [lib/another.graphql, lib/missing.gql]',
        '$_config\nunknown: true',
        '$_config\nscalars: lib/schema.graphql',
        '$_config\nscalars: lib/books.fetch_quest.dart',
        _config.replaceAll('preserve', 'ignore'),
        _config.replaceAll('preserve', 'null'),
        for (final value in ['"true"', '1', 'null'])
          '${_config}allow_deprecated_implementations: $value',
        for (final path in [
          '../escape.graphql',
          './lib/another.graphql',
          'lib/../query.gql',
          '/abs.gql',
          r'C:\work\query.gql',
          'package:foo/query.gql',
          'lib/*.dart',
          'lib//*.graphql',
          'lib/./*.graphql',
          'lib/[abc].graphql',
        ])
          'schema: lib/schema.graphql\noperations: ["$path"]',
      ]) {
        await expectLater(
          load(config),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains(_manifest),
            ),
          ),
          reason: config,
        );
      }
      for (final path in [
        'books.yaml',
        '.fetch_quest.yaml',
        '../books.fetch_quest.yaml',
      ]) {
        await expectLater(load(_config, name: path), throwsFormatException);
      }
    },
  );

  group('CLI --config', () {
    late Directory dir;
    File file(String path) => File(p.join(dir.path, path));
    final cli = setUpCli();
    Future<ProcessResult> run(List<String> args) => cli(dir, args);
    const generate = ['generate', '--config', _manifest];
    const check = [...generate, '--check'];
    const output = 'lib/books.fetch_quest.dart';

    Future<void> checkInvalidPath(String manifest) async {
      final result = await run(['validate', '--config', manifest, '--json']);
      expect(result.exitCode, 1);
      expect(result.stderr, isEmpty);
      final report =
          jsonDecode(result.stdout as String) as Map<String, dynamic>;
      expect(report['status'], 'invalid');
      expect(report['error'], {'code': 'invalidConfig', 'file': manifest});
    }

    setUp(() {
      dir = Directory.systemTemp.createTempSync('fetch_quest_manifest-');
      file('lib/nested/read.graphql').createSync(recursive: true);
      file('lib/nested/read.graphql')
          .writeAsStringSync('query Read { status }');
      file('lib/schema.graphql').writeAsStringSync(_schema);
      file(_manifest).writeAsStringSync(_config);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test(
      'rejects a literal backslash that aliases another file on POSIX',
      () async {
        file(r'lib/nested\read.graphql')
            .writeAsStringSync('query Other { status }');
        final result = await run(generate);
        expect(result.exitCode, 1);
        expect(result.stderr, contains('literal backslash'));
        await checkInvalidPath(_manifest);
        expect(file(output).existsSync(), isFalse);
      },
      skip: Platform.isWindows,
    );

    test(
      'reports operations separately from files and shared fragments',
      () async {
        const operations = 'query A { ...Status } query B { ...Status }';
        const shared = 'fragment Status on Query { status }';
        file('lib/nested/read.graphql').writeAsStringSync(operations);
        file('lib/shared.graphql').writeAsStringSync(shared);
        for (final args in [
          ['validate', '--config', _manifest],
          [
            'validate',
            '--schema',
            'lib/schema.graphql',
            'lib/shared.graphql',
            'lib/nested/read.graphql',
            'lib/./shared.graphql',
          ],
        ]) {
          final result = await run(args);
          expect(result.exitCode, 0, reason: result.stderr.toString());
          expect(
            result.stdout.toString().trim(),
            'Validated 2 operations and 1 fragment in 2 files.',
          );
        }
        expect(validate(schema: _schema, document: '$operations $shared'), (
          operationCount: 2,
          fragmentCount: 1,
          documentCount: 1,
        ));
      },
    );

    test(
      'validate, generate and check share the same input set as explicit flags',
      () async {
        final result = await run(['validate', '--config', _manifest]);
        expect(result.exitCode, 0, reason: result.stderr.toString());
        expect(
          result.stdout.toString().trim(),
          'Validated 1 operation and 0 fragments in 1 file.',
        );
        expect((await run(check)).exitCode, 1);
        expect(file(output).existsSync(), isFalse);
        expect((await run(generate)).exitCode, 0);
        expect((await run(check)).exitCode, 0);
        expect(
          (await run([
            'generate',
            '--schema',
            'lib/schema.graphql',
            '--output',
            output,
            '--unknown-enums',
            'preserve',
            '--check',
            'lib/nested/read.graphql',
          ])).exitCode,
          0,
        );
        final before = file(output).readAsStringSync();
        file('lib/new.graphql').writeAsStringSync('query New { status }');
        expect((await run(check)).exitCode, 1);
        expect(file(output).readAsStringSync(), before);
        file('lib/new.graphql').writeAsStringSync('query New { missing }');
        final failed = await run(generate);
        expect(failed.exitCode, 1);
        // The manifest loader supplies package-relative names with forward
        // slashes on every platform. Diagnostics preserve those names.
        const source = 'lib/new.graphql';
        expect(
          failed.stderr,
          contains('$source:1:13: Unknown field "Query.missing"'),
        );
        final json = await run(['validate', '--config', _manifest, '--json']);
        expect(json.exitCode, 1);
        final report =
            jsonDecode(json.stdout as String) as Map<String, dynamic>;
        expect(report['error'], {
          'code': 'graphqlValidation',
          'file': source,
          'line': 1,
          'column': 13,
        });
        expect(file(output).readAsStringSync(), before);
      },
    );

    test(
      'refuses conflicting options and protects handwritten files',
      () async {
        for (final options in [
          ['--schema', 'lib/schema.graphql'],
          ['--output', output],
          ['--unknown-enums', 'reject'],
          ['--allow-deprecated-implementations'],
          ['lib/nested/read.graphql'],
        ]) {
          expect((await run([...generate, ...options])).exitCode, 64);
        }
        file(output).writeAsStringSync('void main() {}');
        final result = await run(generate);
        expect(result.exitCode, 1);
        expect(result.stderr, contains('Refusing to overwrite'));
        expect(file(output).readAsStringSync(), 'void main() {}');
      },
    );

    test('rejects a symlinked manifest outside the app', () async {
      final other = Directory.systemTemp.createTempSync(
        'fetch_quest_external-',
      );
      addTearDown(() => other.deleteSync(recursive: true));
      File(p.join(other.path, 'books.fetch_quest.yaml'))
          .writeAsStringSync(_config);
      Link(p.join(dir.path, 'other')).createSync(other.path);
      final result = await run([
        'generate',
        '--config',
        'other/books.fetch_quest.yaml',
      ]);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('outside the package'));
      await checkInvalidPath('other/books.fetch_quest.yaml');
      expect(
        File(p.join(other.path, 'books.fetch_quest.dart')).existsSync(),
        isFalse,
      );
    }, skip: Platform.isWindows);
  });
}
