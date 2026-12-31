// Run with the Flutter SDK's Dart. Use --offline with a populated pub cache.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

final _root = File.fromUri(Platform.script).parent.parent.path;

void main(List<String> args) {
  if (args.any((arg) => arg != '--offline' && arg != '--hosted')) {
    throw ArgumentError(
      'Usage: dart run tool/check_onboarding.dart [--offline] [--hosted]',
    );
  }
  final readme = _read('README.md');
  final quickstart = _section(readme, 'Quickstart');
  final builder = _section(readme, 'Generate with build_runner');
  final setup = _read('skills/fetch-quest/references/setup.md');

  void check(String name, void Function(_Project) test) {
    final dir = Directory.systemTemp.createTempSync('fetch_quest_$name-');
    try {
      test(
        _Project(
          dir,
          offline: args.contains('--offline'),
          hosted: args.contains('--hosted'),
        ),
      );
      stdout.writeln('Passed $name onboarding checks.');
    } finally {
      dir.deleteSync(recursive: true);
    }
  }

  check('quickstart', (app) => _checkReadme(app, readme, quickstart));
  check('builder', (app) => _checkBuilder(app, quickstart, builder));
  check('skill', (app) => _checkSkill(app, setup));
}

String _read(String path) =>
    File(p.join(_root, path)).readAsStringSync().replaceAll('\r\n', '\n');

String _section(String markdown, String heading) {
  final sections = markdown
      .split('\n## ')
      .where((s) => s.startsWith('$heading\n'));
  if (sections.length != 1) {
    throw StateError('Expected one ## $heading section');
  }
  return sections.single;
}

// Scope fences to their section and identify them by content, not position.
String _fence(String markdown, String language, [String containing = '']) {
  final pattern = RegExp(
    '^```$language\\n(.*?)^```\\s*\$',
    multiLine: true,
    dotAll: true,
  );
  final matches = pattern
      .allMatches(markdown)
      .map((match) => match[1]!)
      .where((block) => block.contains(containing));
  if (matches.length != 1) {
    throw StateError('Expected one $language block containing "$containing"');
  }
  return matches.single;
}

const _smoke = 'dart run lib/read_book.dart';
const _readmeOutput = 'A Small Planet by Ada Green';

void _checkReadme(_Project app, String readme, String quickstart) {
  app.resolve(validationOnly: true);
  app.write('schema.graphql', _fence(quickstart, 'graphql', 'type Query'));
  final invalid = RegExp(r'`(query Read [^`\n]+)`').firstMatch(quickstart);
  if (invalid == null) throw StateError('Missing invalid README query');
  app.write('books.graphql', invalid[1]!);
  const validate =
      'dart run fetch_quest validate --schema schema.graphql books.graphql';
  final diagnostic = _fence(quickstart, 'text', 'fetch_quest:').trim();
  app.run(validate, docs: readme, failure: diagnostic);
  app.write('books.graphql', _fence(quickstart, 'graphql', 'query GetBook'));
  app.run(validate);

  app.resolve();
  const generate =
      'dart run fetch_quest generate --schema schema.graphql --output lib/books.g.dart books.graphql';
  app.run(generate, docs: quickstart);
  app.run('$generate --check');
  app.write('lib/read_book.dart', _fence(quickstart, 'dart', 'void main'));
  // Compile-check the HTTP example without contacting a server.
  app.write('lib/http.dart', _fence(quickstart, 'dart', 'readBook('));
  app.run('dart analyze --fatal-infos');
  if (!_fence(quickstart, 'sh', _smoke).contains('# $_readmeOutput\n')) {
    throw StateError('Unexpected README output for $_smoke');
  }
  app.run(_smoke, docs: quickstart, output: _readmeOutput);
}

void _checkBuilder(_Project app, String quickstart, String builder) {
  app.resolve(builder: true);
  app.write(
    'lib/graphql/schema.graphql',
    _fence(quickstart, 'graphql', 'type Query'),
  );
  const path = 'lib/graphql/books.graphql';
  final query = _fence(quickstart, 'graphql', 'query GetBook');
  app.write(path, query);
  const manifest = 'lib/books.fetch_quest.yaml';
  app.write(manifest, _fence(builder, 'yaml'));
  const build = 'dart run build_runner build';
  const cli = 'dart run fetch_quest generate --config $manifest';
  const runnerCheck = '$build --only-check';
  const cliCheck = '$cli --check';
  app.run(build, docs: builder);
  app.run(runnerCheck, docs: builder);
  app.run(cliCheck, docs: builder);

  const generated = 'lib/books.fetch_quest.dart';
  final output = app.file(generated);
  String bytes() => base64Encode(output.readAsBytesSync());
  final original = bytes();
  final smoke = _fence(quickstart, 'dart', 'void main');
  app.write(
    'lib/read_book.dart',
    smoke.replaceFirst('books.g.dart', 'books.fetch_quest.dart'),
  );
  app.run('dart analyze --fatal-infos');
  app.run(_smoke, output: _readmeOutput);

  // A valid query can make generated files stale. Neither check may repair it.
  final changed = query.replaceFirst('label: title', 'id label: title');
  if (changed == query) throw StateError('Missing label alias in $path');
  app.write(path, changed);
  app.run('dart run fetch_quest validate --config $manifest');
  for (final (command, diagnostic) in [
    (cliCheck, 'stale at ${p.normalize(generated)}'),
    (runnerCheck, 'I $generated'),
  ]) {
    app.run(command, failure: diagnostic);
    if (bytes() != original) throw StateError('$command changed output');
  }

  app.write(path, query);
  output.deleteSync();
  app.run(cli);
  if (bytes() != original) throw StateError('Builder and CLI output differ');
  app.run(runnerCheck);
  app.run(cliCheck);

  // A fresh file can still fail Dart analysis. Exercise a reserved name
  // through the actual builder, the CLI check and a compiled caller.
  app.write(path, query.replaceFirst('query GetBook', 'query main'));
  app.run(build);
  app.run(cliCheck);
  app.write(
    'lib/read_book.dart',
    smoke
        .replaceFirst('books.g.dart', 'books.fetch_quest.dart')
        .replaceFirst('GetBook(', 'main2('),
  );
  app.run('dart analyze --fatal-infos');
  app.run(_smoke, output: _readmeOutput);
}

void _checkSkill(_Project app, String setup) {
  final example = _section(setup, 'One manifest for either workflow');
  app.resolve();
  app.write(
    'lib/books/schema.graphql',
    _fence(example, 'graphql', 'type Query'),
  );
  app.write(
    'lib/books/query.graphql',
    _fence(example, 'graphql', 'query GetBook'),
  );
  app.write('lib/api.fetch_quest.yaml', _fence(example, 'yaml'));
  app.write('lib/read_book.dart', _fence(example, 'dart', 'void main'));
  const config = '--config lib/api.fetch_quest.yaml';
  for (final command in [
    'dart run fetch_quest validate $config',
    'dart run fetch_quest generate $config',
    'dart run fetch_quest generate $config --check',
    'dart analyze --fatal-infos lib/api.fetch_quest.dart',
  ]) {
    app.run(command, docs: example);
  }
  app.run('dart analyze --fatal-infos');
  app.run(_smoke, output: 'A Small Planet');
}

class _Project {
  _Project(this.dir, {required this.offline, required this.hosted});

  final Directory dir;
  final bool offline;
  final bool hosted;

  File file(String path) => File(p.join(dir.path, path));

  void write(String path, String content) {
    final target = file(path);
    target.parent.createSync(recursive: true);
    target.writeAsStringSync(content);
  }

  void resolve({bool validationOnly = false, bool builder = false}) {
    final adapter = p.join(_root, 'packages', 'fetch_quest_builder');
    final versions = {
      for (final folder in [_root, if (builder) adapter])
        (loadYaml(File(p.join(folder, 'pubspec.yaml')).readAsStringSync())
            as YamlMap),
    };
    final pins = {
      for (final spec in versions)
        spec['name'] as String: spec['version'] as String,
    };
    final core = hosted ? pins['fetch_quest']! : 'any';
    final pubspec = {
      'name': 'onboarding_check',
      'publish_to': 'none',
      'environment': {'sdk': '^3.14.0'},
      'dependencies': {
        'flutter': {'sdk': 'flutter'},
        if (!validationOnly) 'fetch_quest': core,
      },
      'dev_dependencies': {
        'flutter_lints': '^6.0.0',
        if (validationOnly) 'fetch_quest': core,
        if (builder)
          'fetch_quest_builder': hosted
              ? pins['fetch_quest_builder']!
              : {'path': adapter},
        if (builder) 'build_runner': '^2.16.2+1',
      },
      if (!hosted)
        'dependency_overrides': {
          'fetch_quest': {'path': _root},
        },
    };
    write('pubspec.yaml', jsonEncode(pubspec));
    write(
      'analysis_options.yaml',
      'include: package:flutter_lints/flutter.yaml\n',
    );
    run(offline ? 'flutter pub get --offline' : 'flutter pub get');
    if (hosted) {
      final lock = loadYaml(file('pubspec.lock').readAsStringSync()) as YamlMap;
      for (final entry in pins.entries) {
        final actual = lock['packages'][entry.key];
        if (actual['source'] != 'hosted' ||
            actual['version'] != entry.value ||
            actual['description']['url'] != 'https://pub.dev') {
          throw StateError('Expected hosted ${entry.key} ${entry.value}.');
        }
      }
    }
  }

  // Verify the exact documented command without evaluating shell from Markdown.
  void run(String command, {String? docs, String? output, String? failure}) {
    if (docs != null &&
        !_fence(docs, 'sh', command).split('\n').contains(command)) {
      throw StateError('Expected command in documentation: $command');
    }
    final [tool, ...args] = command.split(' ');
    final root = Platform.environment['FLUTTER_ROOT'];
    final flutter = Platform.isWindows ? 'flutter.bat' : 'flutter';
    final executable = switch (tool) {
      'dart' => Platform.resolvedExecutable,
      'flutter' => root == null ? flutter : p.join(root, 'bin', flutter),
      _ => throw ArgumentError(command),
    };
    final result = Process.runSync(
      executable,
      args,
      workingDirectory: dir.path,
    );
    final log = '${result.stdout}\n${result.stderr}';
    if (result.exitCode != (failure == null ? 0 : 1) ||
        (failure != null && !log.contains(failure)) ||
        (output != null && result.stdout.toString().trim() != output)) {
      throw StateError(
        '$command exited ${result.exitCode}\n'
        'Expected ${failure ?? output ?? 'success'}\n$log',
      );
    }
  }
}
