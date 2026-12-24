import 'package:fetch_quest/fetch_quest.dart';

import 'cli.dart';
import 'github.g.dart';

T _publicRepo<T extends FragmentPublicRepo>(T? repository, String name) {
  if (repository == null ||
      repository.isPrivate ||
      repository.nameWithOwner != name) {
    throw StateError('Expected public repository $name.');
  }
  return repository;
}

Future<void> main() async {
  final client = GraphQLClient(GitHubCli());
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
