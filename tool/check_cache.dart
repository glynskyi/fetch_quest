// Exercise the optional cache API against both clients outside the root package.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

void main() {
  final workspace = Directory.systemTemp.createTempSync('fetch_quest_cache-');
  try {
    _check(workspace);
  } finally {
    workspace.deleteSync(recursive: true);
  }
}

void _check(Directory workspace) {
  final tool = File.fromUri(Platform.script).parent;
  final root = tool.parent.path;
  File file(String path) => File(p.join(workspace.path, path));
  file('pubspec.yaml').writeAsStringSync('''
name: cache_interop
publish_to: none
environment:
  sdk: ^3.14.0
dependencies:
  fetch_quest:
    path: ${jsonEncode(root)}
  ferry_cache: 0.10.2
  ferry_exec: 0.8.0
  gql: ^1.0.1
  gql_exec: ^1.0.0
  graphql: 5.2.4
dev_dependencies:
  lints: ^6.0.0
  test: ^1.29.0
''');
  File(p.join(root, 'analysis_options.yaml'))
      .copySync(file('analysis_options.yaml').path);
  void copyFixture(String name, String path) {
    final target = file(path);
    target.parent.createSync(recursive: true);
    File(p.join(tool.path, 'cache_interop', name)).copySync(target.path);
  }

  copyFixture('schema.graphql', 'lib/schema.graphql');
  copyFixture('books.graphql', 'lib/books.graphql');
  copyFixture('holdings.graphql', 'lib/holdings.graphql');
  const policies = [
    'defaults.fetch_quest.yaml',
    'mixed.fetch_quest.yaml',
    'complete.fetch_quest.yaml',
  ];
  for (final policy in policies) {
    copyFixture(policy, 'lib/$policy');
  }
  copyFixture('cache_test.dart.in', 'test/cache_test.dart');
  file('lib/instant.dart').writeAsStringSync('''
DateTime readInstant(String text) => DateTime.parse(text);
String writeInstant(DateTime value) => value.toUtc().toIso8601String();
''');
  file('lib/scalars.yaml').writeAsStringSync('''
scalars:
  Instant:
    type: DateTime
    import: instant.dart
    fromJsonFunctionName: readInstant
    toJsonFunctionName: writeInstant
''');
  const project = '''
schema: lib/schema.graphql
operations: [lib/books.graphql]
scalars: lib/scalars.yaml
''';
  const manifest = 'lib/api.fetch_quest.yaml';
  const original = 'lib/original.fetch_quest.yaml';
  const keyed = 'lib/keyed.fetch_quest.yaml';
  const automatic = '${project}add_cache_keys: true\n';
  file(original).writeAsStringSync(project);
  file(manifest).writeAsStringSync(automatic);
  file(keyed).writeAsStringSync('${automatic}cache_keys: {Copy: [id]}\n');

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
  for (final config in [
    original,
    manifest,
    keyed,
    for (final policy in policies) 'lib/$policy',
  ]) {
    run(dart, ['run', 'fetch_quest', 'generate', '--config', config]);
  }
  // Both stores use the same union. A single policy can deliberately
  // embed Disc. Mixing that reader with a keyed writer must fail.
  for (final (manifests, expected, compared) in [
    ([policies[1]], 0, 1),
    ([policies[2]], 0, 2),
    ([policies[1], policies[2]], 1, 2),
  ]) {
    final result = Process.runSync(dart, [
      'run',
      'fetch_quest',
      'check-cache',
      '--json',
      for (final name in manifests) 'lib/$name',
    ], workingDirectory: workspace.path);
    final report = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    final issues = report['issues'] as List;
    if (result.exitCode != expected ||
        report['comparedTypes'] != compared ||
        issues.length != expected ||
        (expected == 1 && (issues.single as Map)['type'] != 'Disc')) {
      throw StateError('Unexpected reader/writer comparison: $report');
    }
  }
  run(dart, ['analyze', '--fatal-infos']);
  run(dart, ['test']);
  stdout.writeln('GraphQL and Ferry cache interoperability checks passed.');
}
