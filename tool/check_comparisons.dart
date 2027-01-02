// Check the operation comparison API on a completed public fixture run.
// Pass that run's package_config.json to Dart to exercise a hosted version.
// All edits are in memory. No endpoints are contacted or files regenerated.
import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/config.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    throw ArgumentError('Pass the consumer workspace printed by the runner.');
  }
  final root = args.single;
  final sdl = File('$root/fixtures.json');
  final fromSdl = sdl.existsSync();
  final registry = fromSdl ? sdl : File('$root/cache/cases.json');
  final cases = jsonDecode(await registry.readAsString()) as List;
  final checked = <String>{};
  var edits = 0;
  if (cases.isEmpty) throw StateError('Expected at least one fixture.');
  for (final entry in cases) {
    final id = entry['id'] as String;
    if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(id) || !checked.add(id)) {
      throw FormatException('Invalid or duplicate fixture ID.');
    }
    final manifest = fromSdl
        ? 'api.fetch_quest.yaml'
        : 'lib/$id/api.fetch_quest.yaml';
    final read = fromSdl ? 'read.graphql' : 'lib/$id/read.graphql';
    final query = fromSdl
        ? entry['query'] as String
        : await File('$root/$read').readAsString();
    final sources = <String, String>{
      if (fromSdl) ...{
        manifest: 'schema: schema.graphql\noperations: [read.graphql]\n',
        'schema.graphql': await File('$root/$id.graphql').readAsString(),
      },
    };
    Future<ProjectInspection> inspect(String text) async {
      final project = await FetchQuestProject.load(
        manifest,
        read: (path) async {
          if (path == read) return text;
          return sources[path] ??= await File('$root/$path').readAsString();
        },
        find: (pattern) => Stream.value(read).where(pattern.matches),
      );
      return project.inspect();
    }

    final original = await inspect(query);
    Future<List<OperationChange>> compare(String text) async =>
        (await inspect(text))
            .changesFrom(original, compareDefaults: true, compareOutputs: true);
    if ((await compare('# Unchanged operation\n$query')).isNotEmpty) {
      throw StateError('Unexpected change on $id.');
    }
    if (!fromSdl) continue;
    // Every SDL fixture selects a conditional leaf under this fragment alias.
    final renamed = query.replaceFirst('extra: ', 'moved: ');
    final change = (await compare(renamed)).singleOrNull;
    if (change == null ||
        !change.documentChanged ||
        !change.requiresReview ||
        change.changedDefaults.isNotEmpty ||
        change.outputs.isEmpty ||
        change.outputs.any(
          (item) =>
              item.code != 'fieldRemoved' ||
              item.severity != OutputSeverity.breaking ||
              item.after != null ||
              !item.path.endsWith('.extra'),
        )) {
      throw StateError('Expected the old fragment alias to be missing on $id.');
    }
    edits++;
  }
  stdout.writeln('Passed ${checked.length} unchanged projects.');
  if (fromSdl) stdout.writeln('Detected $edits removed fragment aliases.');
}
