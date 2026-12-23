import 'dart:async';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:test/test.dart';

import '../example/reconcile.dart' show Book, BookFeed, Json, OfflineBooks;

Json book(int revision) => {
  'data': {
    'book': {'revision': revision, 'title': 'Edition $revision'},
  },
};

void main() {
  late OfflineBooks server;
  late BookFeed feed;
  late List<Book> updates;
  late List<Object> errors;
  late void Function(Object) report;
  late Completer<void> firstUpdate;
  late Completer<Json> snapshot;

  setUp(() {
    updates = [];
    errors = [];
    report = errors.add;
    firstUpdate = Completer<void>();
    server = OfflineBooks((request) {
      expect(request.operationName, 'GetBook');
      expect(request.variables, server.watch.variables);
      snapshot = Completer<Json>();
      return snapshot.future;
    });
    final client = GraphQLClient(server, subscriptionTransport: server);
    feed = BookFeed(
      client,
      '42',
      onBook: (value) {
        updates.add(value);
        if (!firstUpdate.isCompleted) firstUpdate.complete();
      },
      onError: (error) => report(error),
    );
    addTearDown(server.events.close);
    addTearDown(client.close);
    addTearDown(feed.cancel);
  });

  test(
    'a quiet feed refreshes the same book only after resubscription',
    () async {
      expect(server.watch.operationName, 'WatchBook');
      expect(server.watch.variables, {'id': '42'});
      expect(feed.latestRefresh, isNull);
      server.watch.notifyResubscribed();
      snapshot.complete(book(7));
      await feed.latestRefresh;
      expect(updates, [(revision: 7, title: 'Edition 7')]);
      expect(errors, isEmpty);
    },
  );

  test('a newer event wins over a late snapshot', () async {
    server.watch.notifyResubscribed();
    server.events.add(book(8));
    await firstUpdate.future;
    snapshot.complete(book(7));
    await feed.latestRefresh;
    expect(updates.map((b) => b.revision), [8]);
    expect(errors, isEmpty);
  });

  test('overlapping refreshes discard older and duplicate revisions', () async {
    server.watch.notifyResubscribed();
    final earlier = snapshot;
    final processed = feed.latestRefresh;
    server.watch.notifyResubscribed();
    snapshot.complete(book(9));
    await feed.latestRefresh;
    earlier.complete(book(7));
    await processed;

    server.watch.notifyResubscribed();
    snapshot.complete(book(9));
    await feed.latestRefresh;
    expect(updates.map((b) => b.revision), [9]);
    expect(errors, isEmpty);
  });

  test('an earlier request can still return the newest revision', () async {
    server.watch.notifyResubscribed();
    final earlier = snapshot;
    final processed = feed.latestRefresh;
    server.watch.notifyResubscribed();
    snapshot.complete(book(9));
    await feed.latestRefresh;
    earlier.complete(book(12));
    await processed;
    expect(updates.map((b) => b.revision), [9, 12]);
    expect(errors, isEmpty);
  });

  test('an earlier snapshot cannot hide a later refresh failure', () async {
    server.watch.notifyResubscribed();
    final earlier = snapshot;
    final processed = feed.latestRefresh;
    server.watch.notifyResubscribed();
    earlier.complete(book(7));
    await processed;
    const failure = GraphQLTransportException('Offline');
    snapshot.completeError(failure);
    await feed.latestRefresh;
    expect(updates, [(revision: 7, title: 'Edition 7')]);
    expect(errors, [same(failure)]);
  });

  test(
    'a terminal stream error suppresses a pending snapshot immediately',
    () async {
      server.watch.notifyResubscribed();
      const failure = GraphQLTransportException('Connection lost');
      report = (error) {
        errors.add(error);
        snapshot.complete(book(8));
      };
      server.events.addError(failure);
      await feed.latestRefresh;
      expect(errors, [same(failure)]);
      expect(updates, isEmpty);
    },
  );

  test('cancellation discards pending successes and failures', () async {
    server.watch.notifyResubscribed();
    final earlier = snapshot;
    final processed = feed.latestRefresh;
    server.watch.notifyResubscribed();
    await feed.cancel();
    expect(server.events.hasListener, isFalse);
    earlier.complete(book(12));
    snapshot.completeError(const GraphQLTransportException('Offline'));
    await processed;
    await feed.latestRefresh;
    expect(updates, isEmpty);
    expect(errors, isEmpty);
  });

  test('a superseded refresh failure stays silent', () async {
    server.watch.notifyResubscribed();
    final earlier = snapshot;
    final processed = feed.latestRefresh;
    server.watch.notifyResubscribed();
    snapshot.complete(book(9));
    await feed.latestRefresh;
    earlier.completeError(const GraphQLTransportException('Offline'));
    await processed;
    expect(updates.map((b) => b.revision), [9]);
    expect(errors, isEmpty);
  });

  test('failed and partial snapshots leave the listener usable', () async {
    server.watch.notifyResubscribed();
    snapshot.completeError(const GraphQLTransportException('Offline'));
    await feed.latestRefresh;
    server.watch.notifyResubscribed();
    snapshot.complete({
      ...book(10),
      'errors': [
        {'message': 'Incomplete'},
      ],
    });
    await feed.latestRefresh;
    expect(errors, [
      isA<GraphQLTransportException>(),
      isA<GraphQLResponseException>(),
    ]);
    expect(updates, isEmpty);
    server.events.add(book(8));
    await firstUpdate.future;
    expect(updates.map((b) => b.revision), [8]);
  });
}
