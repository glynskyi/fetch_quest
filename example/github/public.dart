import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';

import 'github.g.dart';

// Keep authentication in the GitHub CLI. Only the GraphQL request goes to stdin.
final class _GitHubCli implements GraphQLTransport {
  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) async {
    final process = await Process.start('gh', [
      'api',
      'graphql',
      '--hostname',
      'github.com',
      '--input',
      '-',
    ]);
    final response = process.stdout.transform(utf8.decoder).join();
    final drained = process.stderr.drain<void>();
    process.stdin.writeln(jsonEncode(request.toJson()));
    await process.stdin.close();
    final code = await process.exitCode;
    await drained;
    final body = await response;
    if (code != 0) {
      throw const GraphQLTransportException(
        'GitHub request failed. Check gh auth status and API limits.',
      );
    }
    return jsonDecode(body) as Map<String, Object?>;
  }
}

T _publicRepo<T extends FragmentPublicRepo>(T? repository, String name) {
  if (repository == null ||
      repository.isPrivate ||
      repository.nameWithOwner != name) {
    throw StateError('Expected public repository $name.');
  }
  return repository;
}

Future<void> main() async {
  final client = GraphQLClient(_GitHubCli());
  try {
    const cards = [
      RepositoryCard(owner: 'glynskyi', name: 'fetch_quest'),
      RepositoryCard(owner: 'flutter', name: 'flutter'),
    ];
    for (final card in cards) {
      final result = await client.execute(card);
      final repo = _publicRepo(
        result.dataOrThrow.repository,
        '${card.owner}/${card.name}',
      );
      final owner = repo.owner;
      if (owner.login != card.owner) throw StateError('Unexpected owner.');
      print(
        '${repo.nameWithOwner} (${owner.gqlTypeName}): ${repo.stars} stars',
      );

      // Discover current numbers instead of relying on hard-coded issues.
      if (card.owner != 'flutter') continue;
      final issue = repo.issues.nodes?.singleOrNull?.number;
      final pull = repo.pullRequests.nodes?.singleOrNull?.number;
      if (issue == null || pull == null) {
        throw StateError('Expected an issue and a pull request.');
      }
      for (final number in [issue, pull]) {
        final response = await client.execute(
          WorkItem(owner: card.owner, name: card.name, number: number),
        );
        final details = _publicRepo(
          response.dataOrThrow.repository,
          repo.nameWithOwner,
        );
        switch (details.item) {
          case WorkItemDataRepositoryItemIssue(number: final id, :final closed)
              when id == number && number == issue:
            print('Issue #$number, closed=$closed');
          case WorkItemDataRepositoryItemPullRequest(
                number: final id,
                :final merged,
              )
              when id == number && number == pull:
            print('Pull request #$number, merged=$merged');
          default:
            throw StateError('Unexpected item for #$number.');
        }
      }
    }
  } finally {
    client.close();
  }
}
