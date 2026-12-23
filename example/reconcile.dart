import 'dart:async';

import 'package:fetch_quest/fetch_quest.dart';

typedef Book = ({int revision, String title});
typedef Json = Map<String, Object?>;

// Both operations return a complete book with the same increasing revision.
const _watch = r'''
  subscription WatchBook($id: ID!) {
    book: bookChanged(id: $id) { revision title }
  }
''';
const _snapshot = r'''
  query GetBook($id: ID!) { book(id: $id) { revision title } }
''';

/// Start one feed per book. Cancel it before switching books or signing out.
final class BookFeed {
  BookFeed(
    this.client,
    this.id, {
    required this.onBook,
    required this.onError,
  }) {
    _listener = client
        .subscribeRaw(
          _watch,
          operationName: 'WatchBook',
          variables: {'id': id},
          onResubscribe: () {
            _latestRefresh = _refresh(++_generation);
          },
        )
        .listen(
          _accept,
          onError: (Object error) {
            // A stream error is terminal. A query may finish before onDone.
            _active = false;
            onError(error);
          },
          onDone: () => _active = false,
        );
  }

  final GraphQLClient client;
  final String id;
  final void Function(Book) onBook;
  final void Function(Object) onError;
  late final StreamSubscription<GraphQLResult<Json>> _listener;
  bool _active = true;
  int? _revision;
  int _generation = 0;
  Future<void>? _latestRefresh;

  /// The latest snapshot attempt, or null until the first resubscription.
  Future<void>? get latestRefresh => _latestRefresh;

  Future<void> _refresh(int generation) async {
    final GraphQLResult<Json> result;
    try {
      result = await client.executeRaw(
        _snapshot,
        operationName: 'GetBook',
        variables: {'id': id},
      );
    } on Exception catch (error) {
      if (_active && generation == _generation) onError(error);
      return;
    }
    _accept(result, refresh: generation);
  }

  void _accept(GraphQLResult<Json> result, {int? refresh}) {
    if (!_active) return;

    // Server revisions decide which data wins, regardless of arrival order.
    if (result.data?['book']
        case {'revision': final int revision, 'title': final String title}
        when result.errors.isEmpty) {
      if (_revision != null && revision <= _revision!) return;
      _revision = revision;
      // Only a live event supersedes every pending refresh. An older
      // snapshot may predate a second disconnect and its latest request.
      if (refresh == null) _generation++;
      onBook((revision: revision, title: title));
    } else if (refresh == null || refresh == _generation) {
      // A newer refresh or accepted update supersedes earlier failures.
      onError(
        result.errors.isEmpty
            ? const GraphQLProtocolException('Expected a complete book.')
            : GraphQLResponseException(result),
      );
    }
  }

  Future<void> cancel() {
    // The query may still finish after the stream has been canceled.
    _active = false;
    return _listener.cancel();
  }
}

/// One offline listener and an injected snapshot query.
final class OfflineBooks
    implements GraphQLTransport, GraphQLSubscriptionTransport {
  OfflineBooks(this.query);

  final Future<Json> Function(GraphQLRequest) query;
  final events = StreamController<Json>();
  late final GraphQLRequest watch;

  @override
  Future<Json> send(GraphQLRequest request) => query(request);

  @override
  Stream<Json> subscribe(GraphQLRequest request) {
    watch = request;
    return events.stream;
  }
}

Future<void> main() async {
  final server = OfflineBooks(
    (_) async => {
      'data': {
        'book': {'revision': 7, 'title': 'A Small Planet'},
      },
    },
  );
  final client = GraphQLClient(server, subscriptionTransport: server);
  final feed = BookFeed(
    client,
    '42',
    onBook: (book) => print('Revision ${book.revision}: ${book.title}'),
    onError: (error) => print('Book unavailable (${error.runtimeType})'),
  );
  try {
    // The book changed while disconnected. No new stream event follows.
    server.watch.notifyResubscribed();
    await feed.latestRefresh;
  } finally {
    await feed.cancel();
    client.close();
    await server.events.close();
  }
}
