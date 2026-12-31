import 'dart:async';
import 'dart:convert';

import 'package:fetch_quest/cache.dart';
import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/books.g.dart' show GetBook;
import '../example/cache.g.dart';

const _query = CachedBook(id: '42');
const _edit = PublishBook(id: '42');
const _book = {
  '__typename': 'Book',
  'id': '42',
  'label': 'Dune',
  'status': 'DRAFT',
};
const _data = {'book': _book};

void main() {
  late GraphQLClient client;
  late GraphQLCacheAdapter cache;
  late Map<String, Object?> response;
  late int status;
  late int authorizations;
  late List<CacheRequest> reads;
  late Map<CacheRequest, Map<String, Object?>> writes;
  late List<CacheFailure> failures;
  late List<http.Request> posts;
  late Completer<void> sent;
  Completer<void>? delivery;
  setUp(() {
    status = 200;
    response = {
      'data': _data,
      'extensions': {'trace': 'server-only'},
    };
    authorizations = 0;
    posts = [];
    sent = Completer<void>();
    delivery = null;
    reads = [];
    writes = {};
    failures = [];
    final httpClient = MockClient((post) async {
      posts.add(post);
      if (!sent.isCompleted) sent.complete();
      await delivery?.future;
      return http.Response(
        jsonEncode(response),
        status,
        headers: {
          'content-type': 'application/graphql-response+json',
          'retry-after': '5',
        },
      );
    });
    client = GraphQLClient.http(
      Uri.https('example.org', '/graphql'),
      client: httpClient,
      requestHeaders: (_) {
        authorizations++;
        return {'Authorization': 'Bearer example'};
      },
    );
    addTearDown(httpClient.close);
    addTearDown(client.close);
    cache = GraphQLCacheAdapter(
      read: (request) {
        reads.add(request);
        return writes[request];
      },
      write: (request, {required data}) => writes[request] = data,
      onError: failures.add,
    );
  });

  test(
    'read, miss, network, then a typed hit without headers or metadata',
    () async {
      expect(cache.read(_query), isNull);
      final server = await client.executeCached(_query, cache: cache);
      expect(server.statusCode, 200);
      expect(server.extensions, {'trace': 'server-only'});
      expect(server.retryAfter, const Duration(seconds: 5));
      final hit = await client.executeCached(_query, cache: cache);
      expect(hit.dataOrThrow.book!.label, 'Dune');
      expect(cache.read(_query), server.data);
      expect(cache.read(const CachedBook(id: '43')), isNull);
      expect(hit.data, server.data);
      expect(hit.extensions, isNull);
      expect(hit.statusCode, isNull);
      expect(hit.retryAfter, isNull);
      expect(authorizations, 1);
      expect(posts, hasLength(1));
      expect(writes.values.single, _data);
      expect(writes.keys.single.operation.operationName, 'CachedBook');
      expect(writes.keys.single.variables, {'id': '42'});
      expect(failures, isEmpty);
    },
  );

  test('networkOnly refreshes while noCache bypasses the store', () async {
    await client.executeCached(_query, cache: cache);
    response = {
      'data': {'book': null},
    };
    final uncached = await client.executeCached(
      _query,
      cache: cache,
      policy: CachePolicy.noCache,
    );
    expect(uncached.dataOrThrow.book, isNull);
    expect(reads, hasLength(1));
    expect(cache.read(_query)!.book, isNotNull);
    await client.executeCached(
      _query,
      cache: cache,
      policy: CachePolicy.networkOnly,
    );
    expect(reads, hasLength(2));
    expect(cache.read(_query)!.book, isNull);
    expect(posts, hasLength(3));
  });

  test(
    'mutations never read and failed writes cannot mask success or replay',
    () async {
      response = {
        'data': {'editBook': _book},
      };
      final broken = GraphQLCacheAdapter(
        read: (_) => throw StateError('unexpected read'),
        write: (request, {required data}) {
          writes[request] = data;
          throw StateError('store full');
        },
        onError: (failure) {
          failures.add(failure);
          throw StateError('observer failed');
        },
      );
      final result = await client.executeCached(_edit, cache: broken);
      expect(result.dataOrThrow.editBook.status, Status.DRAFT);
      expect(writes.keys.single.operation.operationName, 'PublishBook');
      expect(posts, hasLength(1));
      expect(failures, [CacheFailure.write]);
    },
  );

  test('incomplete or corrupt cached data falls back once', () async {
    final broken = GraphQLCacheAdapter(
      read: (_) =>
          reads.isEmpty ? {'book': {}} : throw StateError('store offline'),
      write: (request, {required data}) => reads.add(request),
      onError: failures.add,
    );
    for (var n = 0; n < 2; n++) {
      final result = await client.executeCached(_query, cache: broken);
      expect(result.dataOrThrow.book!.label, 'Dune');
    }
    expect(failures, [CacheFailure.read, CacheFailure.read]);
    expect(posts, hasLength(2));
  });

  test(
    'never writes partial, null, error-only or unsuccessful HTTP data',
    () async {
      const errors = [
        {'message': 'failed'},
      ];
      for (final payload in [
        {'errors': errors, 'data': _data},
        {'data': null},
        {'errors': errors},
      ]) {
        response = payload;
        await client.executeCached(_query, cache: cache);
      }
      status = 429;
      response = {'data': _data};
      final result = await client.executeCached(_query, cache: cache);
      expect(result.statusCode, 429);
      expect(result.retryAfter, const Duration(seconds: 5));
      expect(writes, isEmpty);
    },
  );

  test('incomplete nullable selections never poison a store and a hit with '
      'an explicit null stays valid', () async {
    const read = GetBook(id: '42');
    const incomplete = {
      'book': {..._book, 'revision': null, 'authors': <Object?>[]},
    };
    response = {'data': incomplete};
    await expectLater(
      client.executeCached(read, cache: cache),
      throwsA(
        isA<GraphQLProtocolException>()
            .having((e) => e.rawResult?.data, 'partial data', incomplete)
            .having(
              (e) => e.cause,
              'decoder',
              isA<FormatException>().having(
                (error) => error.message,
                'response key',
                contains('"subtitle"'),
              ),
            ),
      ),
    );
    expect(writes, isEmpty);
    expect(posts, hasLength(1));
    // Simulate an incomplete entry left by a previous client.
    writes[reads.single] = incomplete;
    final complete = {
      'book': {...incomplete['book']!, 'subtitle': null},
    };
    response = {'data': complete};
    final result = await client.executeCached(read, cache: cache);
    expect(result.dataOrThrow.book!.subtitle, isNull);
    expect(failures, [CacheFailure.read]);
    expect(writes.values.single, complete);
    expect(posts, hasLength(2));
    final hit = await client.executeCached(read, cache: cache);
    expect(hit.data, result.data);
    expect(posts, hasLength(2));
  });
  test(
    'preserves decode failure and raw HTTP response before writing',
    () async {
      response = {
        'data': {'book': <String, Object?>{}},
      };
      await expectLater(
        client.executeCached(_query, cache: cache),
        throwsA(
          isA<GraphQLProtocolException>()
              .having((e) => e.rawResult?.statusCode, 'http', 200)
              .having((e) => e.rawResult?.data, 'raw', response['data']),
        ),
      );
      expect(writes, isEmpty);
    },
  );

  test(
    'client closure and timeout validation take precedence over hits',
    () async {
      await client.executeCached(_query, cache: cache);
      await expectLater(
        client.executeCached(_query, cache: cache, timeout: Duration.zero),
        throwsArgumentError,
      );
      client.close();
      await expectLater(
        client.executeCached(_query, cache: cache),
        throwsStateError,
      );
      expect(reads, hasLength(1));
    },
  );

  test(
    'client close prevents a late write from repopulating a cleared store',
    () async {
      delivery = Completer<void>();
      final pending = client.executeCached(_query, cache: cache);
      await sent.future;
      client.close();
      delivery!.complete();
      await pending;
      expect(writes, isEmpty);
    },
  );

  test(
    'snapshots nested variable lists once for the lookup, send and write',
    () async {
      final ids = ['42'];
      var encodes = 0;
      final query = _Lookup(() {
        encodes++;
        return {
          'filter': {'ids': ids},
        };
      });
      final pending = client.executeCached(query, cache: cache);
      ids.add('43');
      await pending;
      final expected = {
        'filter': {
          'ids': ['42'],
        },
      };
      expect(reads.single.variables, expected);
      expect(writes.keys.single.variables, expected);
      expect((jsonDecode(posts.single.body) as Map)['variables'], expected);
      expect(encodes, 1);
    },
  );

  test(
    'variable encoding failure retains before-send stage and skips cache',
    () async {
      final query = _Lookup(() => throw const FormatException('bad scalar'));
      await expectLater(
        client.executeCached(query, cache: cache),
        throwsA(
          isA<GraphQLProtocolException>().having(
            (e) => e.requestStage,
            'stage',
            GraphQLRequestStage.beforeSend,
          ),
        ),
      );
      expect(reads, isEmpty);
      expect(writes, isEmpty);
      expect(posts, isEmpty);
    },
  );
}

final class _Lookup(final Map<String, Object?> Function() encode)
    implements GraphQLQuery<String> {
  @override
  String get document =>
      r'query Lookup($filter: Filter!) { book(filter: $filter) { id } }';
  @override
  String get operationName => 'Lookup';
  @override
  Map<String, Object?> get variables => encode();
  @override
  String decode(Map<String, Object?> data) =>
      (data['book']! as Map<String, Object?>)['id']! as String;
}
