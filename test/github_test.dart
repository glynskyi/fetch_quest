import 'package:test/test.dart';

import '../example/github/github.g.dart';

void main() {
  const repository = {'nameWithOwner': 'sample/books', 'isPrivate': false};

  test('repository aliases and nullable connections decode offline', () {
    const card = RepositoryCard(owner: 'sample', name: 'books');
    final repo = card.decode({
      'repository': {
        ...repository,
        'owner': {'__typename': 'User', 'login': 'sample', 'name': null},
        'stars': 0,
        'issues': {
          'nodes': [null],
        },
        'pullRequests': {'nodes': null},
      },
    }).repository!;
    expect(repo.owner, isA<RepositoryCardDataRepositoryOwnerUser>());
    expect(repo.owner.login, 'sample');
    expect(repo.stars, 0);
    expect(repo.issues.nodes, [null]);
    expect(repo.pullRequests.nodes, isNull);
  });

  test('one generated operation handles both work item types', () {
    const query = WorkItem(owner: 'sample', name: 'books', number: 42);
    expect(query.variables, {'owner': 'sample', 'name': 'books', 'number': 42});
    expect(query.document, contains('__typename'));
    WorkItemDataRepositoryItem? decode(Map<String, Object?> item) => query
        .decode({
          'repository': {...repository, 'item': item},
        })
        .repository!
        .item;

    final issue = decode({'__typename': 'Issue', 'number': 42, 'closed': true});
    final pull = decode({
      '__typename': 'PullRequest',
      'number': 42,
      'merged': false,
    });
    expect((issue as WorkItemDataRepositoryItemIssue).closed, isTrue);
    expect((pull as WorkItemDataRepositoryItemPullRequest).merged, isFalse);
  });
}
