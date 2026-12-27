// Run with the Flutter SDK's Dart. Optionally pin build_runner, e.g.
// dart run tool/check_builder.dart 2.16.2+1
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

void main(List<String> args) {
  final runner = args.isEmpty ? '^2.16.2+1' : args.single;
  final workspace = Directory.systemTemp.createTempSync('fetch_quest_builder-');
  try {
    _check(workspace, runner);
  } finally {
    workspace.deleteSync(recursive: true);
  }
}

void _check(Directory workspace, String runner) {
  File file(String path) => File(p.join(workspace.path, path));
  final root = File.fromUri(Platform.script).parent.parent.path;
  final builder = p.join(root, 'packages', 'fetch_quest_builder');
  file('pubspec.yaml').writeAsStringSync('''
name: builder_consumer
publish_to: none
environment:
  sdk: ^3.14.0
dependencies:
  fetch_quest: any
dev_dependencies:
  fetch_quest_builder:
    path: ${jsonEncode(builder)}
  build_runner: ${jsonEncode(runner)}
dependency_overrides:
  fetch_quest:
    path: ${jsonEncode(root)}
''');
  const manifest = 'lib/api.fetch_quest.yaml';
  const outputPath = 'lib/api.fetch_quest.dart';
  final output = file(outputPath);
  final schema = file('lib/graphql/schema.graphql');
  final fields = file('lib/graphql/parts/fields.graphql');
  final extra = file('lib/graphql/extra.graphql');
  final scalars = file('lib/scalars.yaml');
  fields.parent.createSync(recursive: true);
  file(manifest).writeAsStringSync('''
schema: lib/graphql/schema.graphql
operations: ['lib/graphql/**/*.graphql']
scalars: lib/scalars.yaml
unknown_enums: preserve
''');
  schema.writeAsStringSync('''
scalar Timestamp
enum Status { NEW }
type Book { title: String!, pages: Int!, updated: Timestamp!, status: Status! }
type Query { book: Book! }
input BookPatch { updated: Timestamp }
type Mutation { updateBook(patch: BookPatch!): Boolean! }
''');
  const mapping = '''
scalars:
  Timestamp:
    type: DateTime
    import: package:builder_consumer/codecs.dart
    fromJsonFunctionName: readDate
    toJsonFunctionName: writeDate
    rejectNullEncoding: false
''';
  scalars.writeAsStringSync(mapping);
  file('lib/codecs.dart').writeAsStringSync('''
DateTime readDate(Object? value) => DateTime.parse(value as String);
DateTime readUtc(Object? value) => readDate(value).toUtc();
String writeDate(DateTime value) => value.toIso8601String();
''');
  final read = file('lib/graphql/read.graphql');
  const original = 'query Read { book { ...Fields } }';
  read.writeAsStringSync(original);
  file('lib/graphql/update.graphql').writeAsStringSync(
    r'mutation UpdateBook($patch: BookPatch!) { updateBook(patch: $patch) }',
  );
  fields.writeAsStringSync(
    'fragment Fields on Book { title pages updated status }',
  );

  void run(List<String> command, {String? timing, String? failure}) {
    final timer = Stopwatch()..start();
    final result = Process.runSync(
      command.first,
      command.skip(1).toList(),
      workingDirectory: workspace.path,
    );
    final log = '${result.stdout}\n${result.stderr}';
    if (result.exitCode != (failure == null ? 0 : 1) ||
        (failure != null && !log.contains(failure))) {
      throw StateError('${command.join(' ')} exited ${result.exitCode}\n$log');
    }
    if (timing != null) {
      stdout.writeln('$timing: ${timer.elapsedMilliseconds} ms');
    }
  }

  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  final flutter = Platform.isWindows ? 'flutter.bat' : 'flutter';
  run([
    flutterRoot == null ? flutter : p.join(flutterRoot, 'bin', flutter),
    'pub',
    'get',
  ]);
  final dart = Platform.resolvedExecutable;
  final build = [dart, 'run', 'build_runner', 'build'];
  final check = [...build, '--only-check'];
  final cli = [dart, 'run', 'fetch_quest', 'generate', '--config', manifest];
  String outputBytes() => base64Encode(output.readAsBytesSync());
  String generate({String? timing}) {
    run(build, timing: timing);
    run([...cli, '--check']);
    return output.readAsStringSync();
  }

  final cold = generate(timing: 'Cold build');
  final coldBytes = outputBytes();
  if (generate(timing: 'No-op build') != cold) {
    throw StateError('No-op build changed output');
  }
  run(check);

  // Compare bytes because reading UTF-8 as text strips a leading BOM.
  void checkStale(String? previous, {String? reason}) {
    final missing = previous == null;
    final expected = missing ? null : base64Encode(utf8.encode(previous));
    final path = p.normalize(outputPath);
    final detail = reason == null ? '' : ' ($reason)';
    for (final (command, diagnostic) in [
      (
        [...cli, '--check'],
        missing ? 'missing at $path' : 'stale at $path$detail',
      ),
      (check, missing ? 'M $outputPath' : 'I $outputPath'),
    ]) {
      run(command, failure: diagnostic);
      final actual = output.existsSync() ? outputBytes() : null;
      if (actual != expected) {
        throw StateError('${command.last} modified $outputPath');
      }
    }
  }

  // Restore the 0.0.7 Int decoder without changing inputs or clearing the
  // incremental build graph. That release used a cast and no range helper.
  final previous = cold
      .replaceFirst('_checkedInt(data["pages"])', 'data["pages"]! as int')
      .replaceFirst(RegExp(r'\nint _checkedInt\([^}]+\};\n'), '');
  if (!previous.contains('data["pages"]! as int') ||
      previous.contains('_checkedInt')) {
    throw StateError('Could not reconstruct the 0.0.7 Int decoder');
  }
  for (final (scenario, stale, reason) in [
    ('Generator upgrade', previous, null),
    ('Missing output', null, null),
    (
      'CRLF',
      cold.replaceAll('\n', '\r\n'),
      'only line endings differ, expected LF',
    ),
    ('UTF-8 BOM', '\uFEFF$cold', 'first difference on line 1'),
  ]) {
    if (stale == null) {
      output.deleteSync();
    } else {
      output.writeAsStringSync(stale);
    }
    checkStale(stale, reason: reason);
    generate(timing: scenario);
    if (outputBytes() != coldBytes) {
      throw StateError('$scenario failed to restore the current library');
    }
    run(check);
  }

  // Only the nullable BookPatch.updated encoder should change. Both check
  // modes must leave the previous bytes in place, even if the runner reports
  // a write while computing the diff.
  scalars.writeAsStringSync(mapping.replaceFirst('false', 'true'));
  checkStale(cold);
  final strict = generate(timing: 'Enable rejectNullEncoding');
  if (strict == cold ||
      strict != cold.replaceFirst('rejectNull: false', 'rejectNull: true')) {
    throw StateError('Expected only the nullable Timestamp guard to change');
  }
  run(check);
  scalars.writeAsStringSync(mapping);
  checkStale(strict);
  generate(timing: 'Disable rejectNullEncoding');
  if (outputBytes() != coldBytes) {
    throw StateError('Restoring rejectNullEncoding changed the original bytes');
  }
  run(check);

  // Watch a single operation change without touching its shared fragment.
  read.writeAsStringSync('query Read { entry: book { ...Fields } }');
  checkStale(cold);
  final aliased = generate(timing: 'Alias edit');
  if (!aliased.contains('entry: book')) {
    throw StateError('Operation alias edit ignored');
  }
  read.writeAsStringSync(original);
  checkStale(aliased);
  if (generate() != cold) throw StateError('Alias restore changed output');
  run(check);
  fields.writeAsStringSync(
    'fragment Fields on Book { name: title pages updated status }',
  );
  final edited = generate(timing: 'Fragment edit');
  if (edited == cold) throw StateError('Fragment edit ignored');

  extra.writeAsStringSync('query Extra { book { ...Fields } }');
  if (generate() == edited) throw StateError('New operation ignored');
  extra.deleteSync();
  if (generate() != edited) throw StateError('Deleted operation retained');

  schema.writeAsStringSync(
    schema.readAsStringSync().replaceFirst('NEW', 'NEW SOLD'),
  );
  checkStale(edited);
  if (!generate().contains('SOLD')) throw StateError('Schema edit ignored');
  scalars.writeAsStringSync(
    scalars.readAsStringSync().replaceFirst('readDate', 'readUtc'),
  );
  if (!generate().contains('readUtc')) throw StateError('Scalar edit ignored');
  extra.writeAsStringSync('query Broken { invalidField }');
  run(build, failure: 'invalidField');
  extra.writeAsStringSync('query Recovered { book { title } }');
  if (!generate().contains('Recovered')) throw StateError('Recovery failed');
  run(check);
  run([dart, 'analyze', '--fatal-infos', 'lib']);
  final bytes = outputBytes();
  output.deleteSync();
  run(cli);
  if (outputBytes() != bytes) {
    throw StateError('CLI and builder produced different bytes');
  }

  // Use the public lookup example in the same incremental build graph. Once
  // the ordinary input is built, only the snapshot's isOneOf flag changes.
  File lookup(String name) => File(p.join(root, 'example', 'lookup', name));
  final snapshot = file('lib/schema.json');
  final oneOf = lookup('schema.json').readAsStringSync();
  final ordinary = oneOf.replaceFirst(
    RegExp(r'"isOneOf"\s*:\s*true'),
    '"isOneOf": false',
  );
  snapshot.writeAsStringSync(ordinary);
  lookup('lookup.graphql').copySync(file('lib/lookup.graphql').path);
  file(manifest).writeAsStringSync('''
schema: lib/schema.json
operations: [lib/lookup.graphql]
''');
  final input = generate();
  final inputBytes = outputBytes();
  if (!input.contains('final class const BookKey(')) {
    throw StateError('Expected an ordinary BookKey input');
  }
  run(check);

  snapshot.writeAsStringSync(oneOf);
  checkStale(input);
  final choice = generate(timing: 'Enable isOneOf');
  if (!choice.contains('sealed class const BookKey(') ||
      !choice.contains('= BookKeyId;') ||
      !choice.contains('= BookKeyIsbn;')) {
    throw StateError('Expected a sealed BookKey with id and isbn choices');
  }
  run(check);
  run([dart, 'analyze', '--fatal-infos', 'lib']);

  snapshot.writeAsStringSync(ordinary);
  checkStale(choice);
  generate(timing: 'Disable isOneOf');
  if (outputBytes() != inputBytes) {
    throw StateError('Restoring isOneOf did not restore the original bytes');
  }
  run(check);
  stdout.writeln('Builder checks passed (build_runner $runner).');
}
