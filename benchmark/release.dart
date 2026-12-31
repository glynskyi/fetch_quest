// From the repository root, run dart run benchmark/release.dart.
// Uses a primed pub cache, disposable consumers and no live endpoints.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

const _trials = 10;
const _runner = '2.17.2';
const _buildApi = '5.0.0';
const _output = 'lib/api.fetch_quest.dart';
const _manifest = 'lib/api.fetch_quest.yaml';
const _build = ['run', 'build_runner', 'build'];
final _root = File.fromUri(Platform.script).parent.parent;
final _dart = Platform.resolvedExecutable;

void main() {
  final temp = Directory.systemTemp.createTempSync('fetch-quest-benchmark-');
  try {
    stdout.writeln(
      'Dart ${Platform.version} · build_runner $_runner · build $_buildApi',
    );
    final before = _Consumer(temp, 'hosted', local: false);
    final after = _Consumer(temp, 'candidate', local: true);
    for (final app in [before, after]) {
      app.prepare();
      stdout.writeln('${app.name}: ${app.sizes}');
    }
    if (before.dependencies != after.dependencies) {
      throw StateError('The two consumers resolved different dependencies.');
    }
    // A discarded full pair primes both arms. Every measured pair uses
    // identical transitions. Reverse which arm starts on the next pair.
    for (var i = 0; i <= _trials; i++) {
      final order = i.isOdd ? [before, after] : [after, before];
      for (final app in order) {
        final row = app.measure(i.isEven);
        if (i > 0) app.samples.add(row);
        stdout.writeln(
          '${i == 0 ? 'warm-up' : i} ${app.name} ${jsonEncode(row)}',
        );
      }
    }
    stdout.writeln('metric | hosted | candidate | change in medians');
    for (final metric in before.samples.first.keys) {
      final (a, old) = before.summary(metric);
      final (b, next) = after.summary(metric);
      stdout.writeln(
        '$metric | $old | $next | ${(100 * (b / a - 1)).toStringAsFixed(1)}%',
      );
    }
  } finally {
    temp.deleteSync(recursive: true);
  }
}

final class _Consumer {
  _Consumer(Directory parent, this.name, {required this.local})
    : dir = Directory(p.join(parent.path, name))..createSync();

  final String name;
  final Directory dir;
  final bool local;
  final samples = <Map<String, double>>[];
  final sizes = <String, int>{};
  late final String dependencies;
  late final String _cli;
  late final String _binary = file(Platform.isWindows ? 'app.exe' : 'app').path;

  File file(String path) => File(p.join(dir.path, path));
  void write(String path, String content) {
    final target = file(path);
    target.parent.createSync(recursive: true);
    target.writeAsStringSync(content);
  }

  (double, String) run(List<String> args, {String? program}) {
    final watch = Stopwatch()..start();
    final result = Process.runSync(
      program ?? _dart,
      args,
      workingDirectory: dir.path,
    );
    watch.stop();
    if (result.exitCode != 0) {
      throw StateError(
        '$name ${program ?? 'dart'} ${args.join(' ')}\n${result.stdout}\n${result.stderr}',
      );
    }
    return (watch.elapsedMicroseconds / 1000, result.stdout.toString());
  }

  void prepare() {
    // Freeze candidate libraries so a concurrent edit cannot affect a trial.
    final source = Directory(p.join(dir.parent.path, 'source'));
    final builder = Directory(
      p.join(source.path, 'packages/fetch_quest_builder'),
    );
    if (local) {
      for (final prefix in ['', 'packages/fetch_quest_builder/']) {
        for (final path in [
          'lib',
          'pubspec.yaml',
          if (prefix.isEmpty) 'bin' else 'build.yaml',
        ]) {
          final input = p.join(_root.path, '$prefix$path');
          final files = File(input).existsSync()
              ? [File(input)]
              : Directory(input).listSync(recursive: true).whereType<File>();
          for (final item in files) {
            final target = File(
              p.join(source.path, p.relative(item.path, from: _root.path)),
            );
            target.parent.createSync(recursive: true);
            item.copySync(target.path);
          }
        }
      }
    }
    write(
      'pubspec.yaml',
      jsonEncode({
        'name': 'release_benchmark',
        'publish_to': 'none',
        'environment': {'sdk': '^3.14.0'},
        'dependencies': {'fetch_quest': '0.0.31'},
        'dev_dependencies': {
          'fetch_quest_builder': '0.0.25',
          'build_runner': _runner,
          'build': _buildApi,
        },
        if (local)
          'dependency_overrides': {
            'fetch_quest': {'path': source.path},
            'fetch_quest_builder': {'path': builder.path},
          },
      }),
    );
    run(['pub', 'get', '--offline']);
    final lock = loadYaml(file('pubspec.lock').readAsStringSync()) as YamlMap;
    final entries = lock['packages'] as YamlMap;
    final versions = [
      for (final entry in entries.entries)
        if (entry.key != 'fetch_quest' && entry.key != 'fetch_quest_builder')
          '${entry.key} ${entry.value['version']}',
    ]..sort();
    dependencies = versions.join('\n');
    final config = file('.dart_tool/package_config.json');
    final packages = jsonDecode(config.readAsStringSync())['packages'] as List;
    final core = packages.singleWhere(
      (dynamic entry) => entry['name'] == 'fetch_quest',
    );
    final coreDir = Directory.fromUri(
      config.uri.resolve(core['rootUri'] as String),
    );
    _cli = p.join(coreDir.path, 'bin', 'fetch_quest.dart');

    write(_manifest, '''
schema: lib/schema.graphql
operations: [lib/read.graphql, lib/fragment.graphql]
''');
    write(
      'lib/read.graphql',
      [for (var i = 0; i < 16; i++) 'query Shelf$i { books { ...Summary } }']
          .join('\n'),
    );
    _fragment(false);
    _schema(false);
    write(
      'app.dart',
      File.fromUri(Platform.script.resolve('release_consumer.dart.in'))
          .readAsStringSync(),
    );
    run(_build);
    run(['analyze', '--fatal-infos']);
    run(['compile', 'exe', 'app.dart', '-o', _binary]);
    run([
      'compile',
      'js',
      '-O2',
      '--no-source-maps',
      'app.dart',
      '-o',
      'app.js',
    ]);
    sizes['Dart source'] = file(_output).lengthSync();
    sizes['AOT fixture'] = File(_binary).lengthSync();
    sizes['JS fixture'] = file('app.js').lengthSync();
  }

  void _fragment(bool edit) => write(
    'lib/fragment.graphql',
    'fragment Summary on Book { id title subtitle authors { name } ${edit ? 'revision' : ''} }',
  );
  void _schema(bool edit) => write(
    'lib/schema.graphql',
    [
      'type Query { books: [Book!]! }',
      'type Book { id: ID! title: String${edit ? '' : '!'} subtitle: String authors: [Author!]! revision: Int }',
      'type Author { name: String! }',
      for (var i = 0; i < 128; i++)
        'type Extra$i { id: ID! title: String! author: Author! }',
    ].join('\n'),
  );

  Map<String, double> measure(bool edit) {
    final output = file(_output);
    String bytes() => base64Encode(output.readAsBytesSync());
    final first = bytes();
    final unchanged = run(_build).$1;
    if (bytes() != first) throw StateError('No-change build changed output');
    _fragment(edit);
    final fragment = run(_build).$1;
    final second = bytes();
    if (first == second) throw StateError('Fragment edit ignored');
    _schema(edit);
    final schema = run(_build).$1;
    if (second == bytes()) throw StateError('Schema edit ignored');
    // Use Dart source entry points for both, avoiding different snapshot
    // reuse policies for hosted packages versus path dependencies.
    final cli = run([
      '--packages=.dart_tool/package_config.json',
      _cli,
      'generate',
      '--config',
      _manifest,
      '--check',
    ]).$1;
    final app = run([], program: _binary).$2;
    final runtime = jsonDecode(app) as Map<String, dynamic>;
    return {
      'Fresh CLI (ms)': cli,
      'Unchanged build (ms)': unchanged,
      'Fragment edit (ms)': fragment,
      'Schema edit (ms)': schema,
      for (final entry in runtime.entries) entry.key: entry.value as double,
    };
  }

  (double, String) summary(String metric) {
    final times = [for (final row in samples) row[metric]!]..sort();
    final n = times.length ~/ 2;
    final median = (times[n - 1] + times[n]) / 2;
    String fmt(double value) => value.toStringAsFixed(2);
    return (median, '${fmt(median)} (${fmt(times.first)}–${fmt(times.last)})');
  }
}
