import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/cli.dart';

void main() {
  final cli = setUpCli();
  late Directory workspace;

  Future<ProcessResult> run(List<String> arguments) =>
      cli(workspace, arguments);

  File file(String name) => File(p.join(workspace.path, name));

  List<String> generate({
    String output = 'lib/generated.dart',
    bool check = false,
    List<String> inputs = const ['a.graphql', 'b.graphql'],
  }) => [
    'generate',
    '--schema',
    'schema.graphql',
    '--output',
    output,
    if (check) '--check',
    ...inputs,
  ];

  setUp(() {
    workspace = Directory.systemTemp.createTempSync('fetch_quest_cli_test-');
    file('schema.graphql')
        .writeAsStringSync('type Query { greeting: String! count: Int! }');
    file('a.graphql').writeAsStringSync('query Greeting { greeting }');
    file('b.graphql').writeAsStringSync('query Count { count }');
  });

  tearDown(() => workspace.deleteSync(recursive: true));

  test('generates consistently regardless of input order', () async {
    final first = await run(generate(inputs: ['b.graphql', 'a.graphql']));
    expect(first.exitCode, 0, reason: '${first.stderr}');
    final generated = file('lib/generated.dart').readAsStringSync();
    expect(generated, startsWith('// GENERATED CODE'));

    final sorted = await run(generate());
    expect(sorted.exitCode, 0, reason: '${sorted.stderr}');
    expect(sorted.stdout, contains('up to date'));
    expect(file('lib/generated.dart').readAsStringSync(), generated);
  });

  test('check detects missing and stale output without writing', () async {
    final missing = await run(generate(check: true));
    expect(missing.exitCode, 1);
    expect(missing.stderr, contains('missing at'));
    expect(missing.stderr, isNot(contains('stale')));
    expect(file('lib/generated.dart').existsSync(), isFalse);

    final generated = await run(generate());
    expect(generated.exitCode, 0, reason: '${generated.stderr}');
    expect((await run(generate(check: true))).exitCode, 0);

    final output = file('lib/generated.dart');
    final previous = output.readAsStringSync();
    final stale = '$previous// stale\n';
    output.writeAsStringSync(stale);
    final check = await run(generate(check: true));
    expect(check.exitCode, 1);
    expect(check.stderr, contains('stale at'));
    final line = '\n'.allMatches(previous).length + 1;
    expect(check.stderr, contains('first difference on line $line)'));
    expect(output.readAsStringSync(), stale);
  });

  test(
    'check identifies the first differing line without printing it',
    () async {
      expect((await run(generate())).exitCode, 0);
      final output = file('lib/generated.dart');
      final text = output.readAsStringSync();
      final thirdLine = text.indexOf('\n', text.indexOf('\n') + 1) + 1;
      for (final stale in [
        text.replaceRange(thirdLine, thirdLine, '// private marker\n'),
        text.substring(0, thirdLine),
      ]) {
        output.writeAsStringSync(stale);
        final check = await run(generate(check: true));
        expect(check.exitCode, 1);
        expect(check.stderr, contains('first difference on line 3)'));
        expect(check.stderr, isNot(contains('private marker')));
        expect(check.stdout, isEmpty);
        expect(output.readAsStringSync(), stale);
      }
    },
  );

  test('check catches CRLF and a UTF-8 BOM without rewriting bytes', () async {
    expect((await run(generate())).exitCode, 0);
    final output = file('lib/generated.dart');
    final text = output.readAsStringSync();
    final original = output.readAsBytesSync();
    for (final (stale, reason) in [
      (text.replaceAll('\n', '\r\n'), 'only line endings differ'),
      ('\uFEFF$text', 'first difference on line 1)'),
    ]) {
      output.writeAsStringSync(stale);
      final bytes = output.readAsBytesSync();
      final check = await run(generate(check: true));
      expect(check.exitCode, 1);
      expect(check.stderr, contains(reason));
      expect(output.readAsBytesSync(), bytes);
      expect((await run(generate())).exitCode, 0);
      expect(output.readAsBytesSync(), original);
    }
  });

  test('validate reports the input file with an invalid operation', () async {
    const arguments = ['validate', '--schema', 'schema.graphql', 'a.graphql'];
    final valid = await run(arguments);
    expect(valid.exitCode, 0, reason: '${valid.stderr}');
    file('a.graphql').writeAsStringSync('query Greeting { missing }');

    final invalid = await run(arguments);
    expect(invalid.exitCode, 1);
    expect(invalid.stderr, contains('a.graphql'));
    expect(invalid.stderr, contains('missing'));
  });

  test('validate and generate opt in to deprecated implementations', () async {
    file('schema.graphql').writeAsStringSync('''
      interface Message { greeting: String! }
      type Query implements Message { greeting: String! @deprecated }
    ''');
    for (final args in [
      ['validate', '--schema', 'schema.graphql'],
      generate(inputs: []),
    ]) {
      final strict = await run([...args, 'a.graphql']);
      expect(strict.exitCode, 1);
      expect(strict.stderr, contains('Cannot deprecate "Query.greeting"'));
      expect(strict.stderr, contains('--allow-deprecated-implementations'));
      final allowed = await run([
        ...args,
        '--allow-deprecated-implementations',
        'a.graphql',
      ]);
      expect(allowed.exitCode, 0, reason: '${allowed.stderr}');
    }
    expect(file('lib/generated.dart').readAsStringSync(), contains('greeting'));
  });

  test('failed argument and spread checks preserve previous output', () async {
    file('schema.graphql').writeAsStringSync('''
      type Query { book(id: ID!): Book }
      type Book { title: String }
      type Author { name: String }
    ''');
    file('a.graphql').writeAsStringSync('query Read { book(id: 1) { ...B } }');
    file('b.graphql').writeAsStringSync('fragment B on Book { title }');
    final success = await run(generate());
    expect(success.exitCode, 0, reason: '${success.stderr}');
    final original = file('lib/generated.dart').readAsStringSync();
    for (final (source, fragment, message) in [
      ('book', 'Book { title }', 'Missing required argument'),
      ('book(id: 1)', 'Author { name }', 'Cannot spread fragment'),
    ]) {
      file('a.graphql').writeAsStringSync('query Read { $source { ...B } }');
      file('b.graphql').writeAsStringSync('fragment B on $fragment');
      final result = await run(generate());
      expect(result.exitCode, 1);
      expect(result.stderr, allOf(contains('a.graphql:1:'), contains(message)));
      expect(file('lib/generated.dart').readAsStringSync(), original);
    }
  });

  test('refuses to overwrite source and hand-written files', () async {
    file('hand_written.dart').writeAsStringSync(
      '// GENERATED CODE - DO NOT MODIFY BY HAND\nvoid main() {}\n',
    );
    for (final name in ['schema.graphql', 'a.graphql', 'hand_written.dart']) {
      final original = file(name).readAsStringSync();
      final result = await run(generate(output: name));
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect(result.stderr, contains(name));
      expect(file(name).readAsStringSync(), original);
    }
  });
  test('refuses to write through an output symlink', () async {
    final destination = file('schema.graphql');
    final original = destination.readAsStringSync();
    final link = Link(file('linked.dart').path)..createSync(destination.path);

    final result = await run(generate(output: 'linked.dart'));
    expect(result.exitCode, 1, reason: '${result.stderr}');
    expect(result.stderr, contains('regular file'));
    expect(link.targetSync(), destination.path);
    expect(destination.readAsStringSync(), original);
  }, skip: Platform.isWindows);

  test('shows usage for missing required arguments', () async {
    final result = await run([
      'generate',
      '--schema',
      'schema.graphql',
      'a.graphql',
    ]);
    expect(result.exitCode, 64);
    expect(result.stderr, contains('--output'));
    expect(result.stderr, contains('Usage:'));
  });
}
