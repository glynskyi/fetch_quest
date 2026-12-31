// Run both GraphQL builders against the public Books documents.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

void main() {
  final workspace = Directory.systemTemp.createTempSync(
    'fetch_quest_migration-',
  );
  try {
    _check(workspace);
  } finally {
    workspace.deleteSync(recursive: true);
  }
}

void _check(Directory workspace) {
  final root = File.fromUri(Platform.script).parent.parent.path;
  final builder = p.join(root, 'packages', 'fetch_quest_builder');
  File file(String path) => File(p.join(workspace.path, path));
  Directory(p.join(workspace.path, 'lib', 'books')).createSync(recursive: true);
  for (final name in ['books.graphql', 'schema.graphql']) {
    File(p.join(root, 'example', name)).copySync(file('lib/books/$name').path);
  }

  // graphql_codegen 3.0.2 requires build 4.
  file('pubspec.yaml').writeAsStringSync('''
name: migration_check
publish_to: none
environment:
  sdk: ^3.14.0
dependencies:
  fetch_quest: any
  gql: ^1.0.1
dev_dependencies:
  build_runner: 2.16.2+1
  fetch_quest_builder:
    path: ${jsonEncode(builder)}
  graphql_codegen: 3.0.2
  test: ^1.29.0
dependency_overrides:
  fetch_quest:
    path: ${jsonEncode(root)}
''');
  file('build.yaml').writeAsStringSync(r'''
targets:
  $default:
    builders:
      graphql_codegen:
        generate_for: ['lib/books/*.graphql']
        options:
          assetsPath: 'lib/books/*.graphql'
      fetch_quest_builder:
        generate_for: ['lib/api.fetch_quest.yaml']
''');
  const manifest = 'lib/api.fetch_quest.yaml';
  file(manifest).writeAsStringSync('''
schema: lib/books/schema.graphql
operations: ['lib/books/books.graphql']
''');
  final test = file('test/migration_test.dart');
  test.parent.createSync(recursive: true);
  test.writeAsStringSync(_migrationTest);

  void run(String executable, List<String> args) {
    final result = Process.runSync(
      executable,
      args,
      workingDirectory: workspace.path,
    );
    if (result.exitCode != 0) {
      throw StateError(
        '$executable ${args.join(' ')} exited ${result.exitCode}\n'
        '${result.stdout}\n${result.stderr}',
      );
    }
  }

  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  final flutter = Platform.isWindows ? 'flutter.bat' : 'flutter';
  run(flutterRoot == null ? flutter : p.join(flutterRoot, 'bin', flutter), [
    'pub',
    'get',
  ]);
  final dart = Platform.resolvedExecutable;
  const build = ['run', 'build_runner', 'build'];
  run(dart, build);
  run(dart, [...build, '--only-check']);
  const cli = ['run', 'fetch_quest', 'generate', '--config', manifest];
  run(dart, [...cli, '--check']);
  run(dart, ['analyze', '--fatal-infos']);
  run(dart, ['test']);
  stdout.writeln('GraphQL generator coexistence checks passed.');
}

const _migrationTest = r'''
import 'package:fetch_quest/fetch_quest.dart' show Optional;
import 'package:migration_check/api.fetch_quest.dart' as fq;
import 'package:migration_check/books/books.graphql.dart' as legacy;
import 'package:migration_check/books/schema.graphql.dart' as schema;
import 'package:test/test.dart';

void main() {
  test('read a legacy query response with Fetch Quest', () {
    const query = fq.GetBook(id: '42');
    final variables = legacy.Variables$Query$GetBook(id: '42');
    expect(query.variables, variables.toJson());
    final old = legacy.Query$GetBook.fromJson({
      '__typename': 'Query',
      'book': {
        '__typename': 'Book',
        'id': '42',
        'label': 'Dune',
        'revision': null,
        'subtitle': null,
        'status': 'PUBLISHED',
        'authors': [{'__typename': 'Author', 'name': 'Frank Herbert'}],
      },
    });
    final book = query.decode(old.toJson()).book!;
    final legacy.Fragment$BookSummary previous = old.book!;
    final fq.FragmentBookSummary current = book;
    expect(current.id, query.id);
    expect(current.label, previous.label);
    expect(current.subtitle, isNull);
    expect(current.status, fq.Status.PUBLISHED);
    expect(book.authors.single.name, old.book!.authors.single.name);
    // Both generators compare models by their contents.
    expect(legacy.Query$GetBook.fromJson(old.toJson()), old);
    expect(query.decode(old.toJson()).book, book);
  });

  test('preserve omitted fields and explicit nulls on mutation', () {
    final old = schema.Input$BookPatch(status: schema.Enum$Status.PUBLISHED);
    const status = Optional.value(fq.Status.PUBLISHED);
    for (final (before, after, expected) in [
      (old, const fq.BookPatch(status: status), {'status': 'PUBLISHED'}),
      (
        old.copyWith(subtitle: null, tags: []),
        const fq.BookPatch(
          status: status,
          subtitle: Optional.value(null),
          tags: Optional.value([]),
        ),
        {'status': 'PUBLISHED', 'subtitle': null, 'tags': <String>[]},
      ),
    ]) {
      final variables = legacy.Variables$Mutation$EditBook(
        id: '42',
        patch: before,
      ).toJson();
      expect(variables, {'id': '42', 'patch': expected});
      expect(fq.EditBook(id: '42', patch: after).variables, variables);
    }
  });
}
''';
