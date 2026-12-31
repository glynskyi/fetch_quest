// Upgrade the Books consumer in place. Pass --offline to use an existing pub
// cache or --hosted to verify the released version in this checkout's pubspec.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

const _baseline = '0.0.31';
const _digest =
    '0d4826d4756d1e9bbc2b8e9db69ee34ce76f0008b86c34051fdbb39c4b63787f';

void main(List<String> args) {
  if (args.any((arg) => arg != '--offline' && arg != '--hosted')) {
    throw ArgumentError('Expected [--offline] [--hosted].');
  }
  final workspace = Directory.systemTemp.createTempSync('fetch_quest_upgrade-');
  try {
    _check(
      workspace,
      offline: args.contains('--offline'),
      hosted: args.contains('--hosted'),
    );
  } finally {
    workspace.deleteSync(recursive: true);
  }
}

void _check(
  Directory workspace, {
  required bool offline,
  required bool hosted,
}) {
  final root = File.fromUri(Platform.script).parent.parent
      .resolveSymbolicLinksSync();
  final pubspec = loadYaml(
    File(p.join(root, 'pubspec.yaml')).readAsStringSync(),
  ) as YamlMap;
  final candidate = pubspec['version'] as String;
  final dart = Platform.resolvedExecutable;
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  final flutter = Platform.isWindows ? 'flutter.bat' : 'flutter';
  File file(String name) => File(p.join(workspace.path, name));

  String run(String executable, List<String> args, {bool stale = false}) {
    final result = Process.runSync(
      executable,
      args,
      workingDirectory: workspace.path,
      stdoutEncoding: utf8,
    );
    if (stale
        ? result.exitCode != 1 ||
              !result.stderr.toString().contains('Generated output is stale')
        : result.exitCode != 0) {
      throw StateError(
        '$executable ${args.join(' ')} exited ${result.exitCode}\n'
        '${result.stdout}\n${result.stderr}',
      );
    }
    return result.stdout as String;
  }

  void install(String version, {bool local = false}) {
    final dependency = local ? '\n    path: ${jsonEncode(root)}' : ' $version';
    file('pubspec.yaml').writeAsStringSync('''
name: upgrade_check
publish_to: none
environment:
  sdk: ^3.14.0
dependencies:
  fetch_quest:$dependency
''');
    run(flutterRoot == null ? flutter : p.join(flutterRoot, 'bin', flutter), [
      'pub',
      'get',
      if (offline) '--offline',
    ]);
    final lock = loadYaml(file('pubspec.lock').readAsStringSync()) as YamlMap;
    final core = lock['packages']['fetch_quest'] as YamlMap;
    final description = core['description'] as YamlMap;
    if (core['version'] != version ||
        (local
            ? core['source'] != 'path' || description['path'] != root
            : core['source'] != 'hosted' ||
                  description['url'] != 'https://pub.dev' ||
                  (version == _baseline && description['sha256'] != _digest))) {
      throw StateError('Unexpected dependency for $version: $core');
    }
    stdout.writeln(
      'Resolved fetch_quest $version from ${core['source']}'
      '${local ? '' : ' (sha256 ${description['sha256']})'}.',
    );
  }

  for (final name in ['books.graphql', 'schema.graphql']) {
    File(p.join(root, 'example', name)).copySync(file(name).path);
  }
  const generate = [
    'run',
    'fetch_quest',
    'generate',
    '--schema',
    'schema.graphql',
    '--output',
    'lib/books.g.dart',
    'books.graphql',
  ];
  const check = [...generate, '--check'];
  final generated = file('lib/books.g.dart');
  final original = file('lib/baseline.g.dart');
  generated.parent.createSync();
  file('consumer.dart').writeAsStringSync(_consumer);

  install(_baseline);
  run(dart, generate);
  run(dart, check);
  generated.copySync(original.path);
  final source = original.readAsStringSync();

  String exercise(String stage, {String? expected}) {
    run(dart, ['analyze', '--fatal-infos']);
    final transcript = run(dart, ['run', 'consumer.dart']);
    if (original.readAsStringSync() != source ||
        file('consumer.dart').readAsStringSync() != _consumer) {
      throw StateError('$stage changed the original consumer.');
    }
    if (expected != null && transcript != expected) {
      throw StateError(
        '$stage changed request bytes.\nBefore: $expected\nAfter: $transcript',
      );
    }
    stdout.writeln('$stage passed.');
    return transcript;
  }

  final expected = exercise('Original generated client on $_baseline');
  install(candidate, local: !hosted);
  exercise('Original generated client on $candidate', expected: expected);
  // Only the regenerated source contains the stricter response decoders.
  run(dart, check, stale: true);
  if (generated.readAsStringSync() != source) {
    throw StateError(
      'Runtime upgrade or freshness check modified generated Dart.',
    );
  }
  run(dart, generate);
  run(dart, check);
  exercise(
    'Regeneration and reader/writer rollback on $candidate',
    expected: expected,
  );

  original.copySync(generated.path);
  install(_baseline);
  run(dart, check);
  exercise(
    'Restored generated client and runtime on $_baseline',
    expected: expected,
  );
}

const _consumer = r'''
import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:upgrade_check/baseline.g.dart' as original;
import 'package:upgrade_check/books.g.dart' as current;

Future<void> main() async {
  final store = Store();
  final client = GraphQLClient(store);
  try {
    // Share an application-level view across both generated model families.
    const before = original.GetBook(id: '42');
    const after = current.GetBook(id: '42');
    const publish = original.EditBook(id: '42', patch: original.BookPatch(
      status: Optional.value(original.Status.PUBLISHED),
    ));
    const clear = current.EditBook(id: '42', patch: current.BookPatch(
      subtitle: Optional.value(null), tags: Optional.value([]),
    ));
    const restore = original.EditBook(id: '42', patch: original.BookPatch(
      subtitle: Optional.value('Restored'),
    ));

    void verify(String label, int? revision, String? subtitle) {
      if (label != 'Dune' || revision != store.writes || subtitle != store.subtitle) {
        throw StateError('Wrong view at revision $revision: $label / $subtitle');
      }
    }

    Future<void> readOriginal() async {
      final book = (await client.execute(before)).dataOrThrow.book!;
      verify(book.label, book.revision, book.subtitle);
    }

    await readOriginal();
    final first = (await client.execute(publish)).dataOrThrow.editBook;
    verify(first.label, first.revision, first.subtitle);

    // Adopt only the decoder. Keep the existing document and variables.
    final raw = await client.executeRaw(before.document,
        operationName: before.operationName, variables: before.variables);
    final preview = after.decode(raw.dataOrThrow).book!;
    verify(preview.label, preview.revision, preview.subtitle);

    final second = (await client.execute(clear)).dataOrThrow.editBook;
    verify(second.label, second.revision, second.subtitle);
    final refreshed = (await client.execute(after)).dataOrThrow.book!;
    verify(refreshed.label, refreshed.revision, refreshed.subtitle);

    // Switch back without replaying the mutation or losing the explicit null.
    await readOriginal();
    final last = (await client.execute(restore)).dataOrThrow.editBook;
    verify(last.label, last.revision, last.subtitle);
    await readOriginal();
    if (store.writes != 3 || store.requests.length != 8) {
      throw StateError('Unexpected reads or duplicate mutation.');
    }
    print(jsonEncode(store.requests));
  } finally {
    client.close();
  }
}

final class Store implements GraphQLTransport {
  final requests = <Map<String, Object?>>[];
  String? subtitle = 'Original';
  int writes = 0;

  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) async {
    requests.add(request.toJson());
    if (request.variables['id'] != '42' || !request.document.contains('label: title')) {
      throw StateError('Lost the ID or alias.');
    }
    final edit = request.operationName == 'EditBook';
    if (edit) {
      final patch = request.variables['patch'] as Map<String, Object?>;
      const expected = [
        '{"status":"PUBLISHED"}',
        '{"subtitle":null,"tags":[]}',
        '{"subtitle":"Restored"}',
      ];
      if (jsonEncode(patch) != expected[writes]) {
        throw StateError('Unexpected patch $patch');
      }
      if (patch.containsKey('subtitle')) subtitle = patch['subtitle'] as String?;
      writes++;
    } else if (request.operationName != 'GetBook') {
      throw StateError('Unexpected operation.');
    }
    return {
      'data': {
        (edit ? 'editBook' : 'book'): {
          'id': '42', 'revision': writes, 'label': 'Dune', 'subtitle': subtitle,
          'status': writes == 0 ? 'DRAFT' : 'PUBLISHED',
          if (!edit) 'authors': [{'name': 'Frank Herbert'}],
        }
      }
    };
  }
}
''';
