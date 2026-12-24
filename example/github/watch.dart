import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';

import 'cli.dart';
import 'github.g.dart';

Future<void> main(List<String> args) async {
  final number = args.length == 3 ? int.tryParse(args.last) : null;
  if (number == null || number < 1 || number > 0x7fffffff) {
    stderr.writeln(
      'Usage: dart run example/github/watch.dart OWNER REPO PR_NUMBER',
    );
    exitCode = 64;
    return;
  }

  // Only the arguments select the pull request. Each event signals a refresh.
  final pull = WorkItem(owner: args[0], name: args[1], number: number);
  // Keep fd 0 open on macOS so gh can still read its own stdin after EOF.
  final input = Platform.isMacOS ? File('/dev/stdin').openRead() : stdin;
  final events = input
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .where((line) => line.trim().isNotEmpty);
  final client = GraphQLClient(GitHubCli());
  try {
    final snapshots = client.watchQuery(
      pull,
      refreshOn: events,
      timeout: const Duration(seconds: 20),
    );
    await for (final snapshot in snapshots) {
      final repo = snapshot.dataOrThrow.repository;
      final item = repo?.item;
      if (repo == null ||
          repo.isPrivate ||
          item is! WorkItemDataRepositoryItemPullRequest ||
          item.number != number) {
        throw StateError('Expected a public pull request.');
      }
      print('${repo.nameWithOwner}#${item.number} merged=${item.merged}');
    }
  } finally {
    client.close();
  }
}
