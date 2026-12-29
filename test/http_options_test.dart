import 'dart:async';
import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/authenticated.dart' show SessionHeaders;
import '../example/books.g.dart';

final _endpoint = Uri.https('example.test', '/graphql');
const _edit = EditBook(id: '42', patch: BookPatch());
const _short = Duration(milliseconds: 25);
const _long = Duration(seconds: 10);

final _timedOut = isA<GraphQLTransportException>()
    .having((e) => e.cause, 'cause', isA<TimeoutException>())
    .having((e) => e.failureKind, 'kind', GraphQLTransportFailureKind.timeout);

void main() {
  test('classifies by cause without guessing from the message', () {
    GraphQLTransportException failure(Object? cause) =>
        GraphQLTransportException('timeout', cause: cause);
    final external = failure(TimeoutException('private token'));
    expect(external.failureKind, GraphQLTransportFailureKind.timeout);
    expect(external.timeoutPhase, isNull);
    expect(external.toString(), isNot(contains('private')));
    expect(failure(null).failureKind, GraphQLTransportFailureKind.other);
    expect(
      failure(StateError('socket')).failureKind,
      GraphQLTransportFailureKind.other,
    );
    expect(
      failure(http.ClientException('timeout')).failureKind,
      GraphQLTransportFailureKind.client,
    );
    expect(failure(external).failureKind, GraphQLTransportFailureKind.other);
  });

  test(
    'reports Retry-After without leaking headers or replaying edits',
    () async {
      const responses = [
        (429, '00120', Duration(minutes: 2)),
        (503, 'private header', null),
        (503, 'Sun, 06 Nov 1994 08:49:37 GMT', Duration.zero),
        (429, null, null),
      ];
      var posts = 0;
      final httpClient = MockClient((_) async {
        final (status, value, _) = responses[posts++];
        return http.Response(
          'private body',
          status,
          headers: {'ReTrY-AfTeR': ?value},
        );
      });
      final client = GraphQLClient.http(_endpoint, client: httpClient);
      addTearDown(httpClient.close);
      addTearDown(client.close);
      for (final (status, _, delay) in responses) {
        await expectLater(
          client.execute(_edit),
          throwsA(
            isA<GraphQLTransportException>()
                .having((e) => e.statusCode, 'status', status)
                .having((e) => e.retryAfter, 'delay', delay)
                .having(
                  (e) => e.requestStage,
                  'stage',
                  GraphQLRequestStage.response,
                )
                .having((e) => e.timeoutPhase, 'timeout', isNull)
                .having((e) => e.cause, 'cause', isNull)
                .having(
                  (e) => e.toString(),
                  'message',
                  isNot(
                    anyOf(
                      contains('private'),
                      contains('00120'),
                      contains('1994'),
                    ),
                  ),
                ),
          ),
        );
      }
      expect(posts, responses.length);
    },
  );

  test(
    'redirects report the status without resending or exposing the target',
    () async {
      const redirects = [301, 302, 303, 307, 308];
      var posts = 0;
      final httpClient = MockClient((request) async {
        expect(request.followRedirects, isFalse);
        return http.Response(
          '',
          redirects[posts++],
          headers: {
            'location': 'https://other.example.test/api?token=private',
            'Content-Type': 'application/graphql-response+json',
            'retry-after': '5',
          },
        );
      });
      final client = GraphQLClient.http(_endpoint, client: httpClient);
      addTearDown(httpClient.close);
      addTearDown(client.close);
      for (final code in redirects) {
        await expectLater(
          client.execute(_edit),
          throwsA(
            isA<GraphQLTransportException>()
                .having((e) => e.statusCode, 'status', code)
                .having(
                  (e) => e.retryAfter,
                  'delay',
                  const Duration(seconds: 5),
                )
                .having(
                  (e) => e.requestStage,
                  'stage',
                  GraphQLRequestStage.response,
                )
                .having(
                  (e) => e.message,
                  'endpoint hint',
                  contains('endpoint URL'),
                )
                .having(
                  (e) => e.toString(),
                  'location',
                  isNot(contains('private')),
                ),
          ),
        );
      }
      expect(posts, redirects.length);
    },
  );

  test(
    'mixed-case headers preserve GraphQL errors, status and Retry-After',
    () async {
      final statuses = [200, 401, 503];
      var posts = 0;
      final httpClient = MockClient(
        (_) async => http.Response(
          '{"errors":[{"message":"private error"}],"extensions":{"statusCode":418}}',
          statuses[posts++],
          headers: {
            'Content-Type':
                'Application/GraphQL-Response+JSON; charset=utf-8; note="a,b"',
            'ReTrY-AfTeR': '10',
          },
        ),
      );
      final client = GraphQLClient.http(_endpoint, client: httpClient);
      addTearDown(httpClient.close);
      addTearDown(client.close);

      for (final status in statuses) {
        const delay = Duration(seconds: 10);
        final result = await client.execute(_edit, timeout: _long);
        expect(result.statusCode, status);
        expect(result.retryAfter, delay);
        expect(result.errors.single.message, 'private error');
        expect(result.extensions?['statusCode'], 418);
        final mapped = result.mapData((_) => fail('No data to map'));
        expect(mapped.statusCode, status);
        expect(mapped.retryAfter, delay);
        expect(
          () => mapped.dataOrThrow,
          throwsA(
            isA<GraphQLResponseException>()
                .having((e) => e.statusCode, 'status', status)
                .having((e) => e.retryAfter, 'delay', delay)
                .having((e) => e.result, 'response', same(mapped))
                .having(
                  (e) => e.toString(),
                  'safe message',
                  isNot(contains('private')),
                ),
          ),
        );
      }
      expect(posts, statuses.length);
    },
  );

  test('a non-2xx response needs one unambiguous GraphQL media type', () async {
    const graphql = 'application/graphql-response+json';
    const responses = [
      {'CoNtEnT-TyPe': 'application/json; charset=utf-8'},
      {'Content-Type': 'text/plain'},
      {'content-type': graphql, 'Content-Type': 'text/plain'},
      {'CONTENT-TYPE': 'application/json', 'content-type': graphql},
      {'Content-Type': graphql, 'content-type': graphql},
      {'content-type': '$graphql; charset=utf-8, text/plain'},
      {'Content-Type': '$graphql; charset="unterminated'},
    ];
    var posts = 0;
    final httpClient = MockClient(
      (_) async => http.Response.bytes(
        utf8.encode('{"errors":[{"message":"private body"}]}'),
        503,
        headers: {...responses[posts++], 'Retry-After': '8'},
      ),
    );
    final client = GraphQLClient.http(_endpoint, client: httpClient);
    addTearDown(httpClient.close);
    addTearDown(client.close);
    for (final fields in responses) {
      await expectLater(
        client.executeRaw('{ id }'),
        throwsA(
          isA<GraphQLTransportException>()
              .having((e) => e.statusCode, 'status', 503)
              .having(
                (e) => e.requestStage,
                'stage',
                GraphQLRequestStage.response,
              )
              .having((e) => e.retryAfter, 'delay', const Duration(seconds: 8))
              .having((e) => e.cause, 'cause', isNull)
              .having(
                (e) => e.toString(),
                'message',
                isNot(contains('private')),
              ),
        ),
        reason: fields.toString(),
      );
    }
    expect(posts, responses.length);
  });

  test('result equality includes the suggested delay', () {
    GraphQLResult<int> result(Duration? delay) =>
        GraphQLResult(data: 1, statusCode: 503, retryAfter: delay);
    final first = result(const Duration(seconds: 10));
    final equal = result(const Duration(milliseconds: 10000));
    expect(first, equal);
    expect(first.hashCode, equal.hashCode);
    expect(first, isNot(result(const Duration(seconds: 11))));
    expect(result(Duration.zero), isNot(result(null)));
  });

  test('overlapping HTTP requests keep separate response metadata', () async {
    final listening = Completer<void>();
    final firstBody = StreamController<List<int>>(onListen: listening.complete);
    var posts = 0;
    final httpClient = MockClient.streaming((request, bytes) async {
      await bytes.drain<void>();
      if (++posts == 1) {
        return http.StreamedResponse(
          firstBody.stream,
          200,
          headers: {'retry-after': '5'},
        );
      }
      return http.StreamedResponse(
        Stream.value(utf8.encode('{"errors":[{"message":"Denied"}]}')),
        403,
        headers: {
          'cOnTeNt-TyPe': 'application/graphql-response+json',
          'retry-after': '5',
          'Retry-After': '10',
        },
      );
    });
    final client = GraphQLClient.http(_endpoint, client: httpClient);
    addTearDown(httpClient.close);
    addTearDown(client.close);

    final first = client.execute(const GetBook(id: '42'));
    await listening.future.timeout(_long);
    final second = await client.executeRaw('query Read { title }');
    expect(second.statusCode, 403);
    expect(second.retryAfter, isNull);
    firstBody.add(
      utf8.encode(
        '{"data":{"book":null},"errors":[{"message":"Unavailable"}]}',
      ),
    );
    await firstBody.close();
    final partial = await first;
    expect(partial.statusCode, 200);
    expect(partial.isPartial, isTrue);
    expect(partial.mapData((data) => data.book?.label).statusCode, 200);
    expect(
      partial.mapData((data) => data.book?.label).retryAfter,
      const Duration(seconds: 5),
    );
    expect(posts, 2);
  });

  test('custom transport envelopes do not supply an HTTP status', () async {
    final client = GraphQLClient(
      _Transport(
        (_) async => {
          'data': {'book': null},
          'statusCode': 401,
          'retryAfter': 60,
        },
      ),
    );
    addTearDown(client.close);
    final response = await client.execute(const GetBook(id: '42'));
    expect(response.statusCode, isNull);
    expect(response.retryAfter, isNull);
  });

  test(
    'nested token request errors cannot masquerade as a mutation response',
    () async {
      const failure = GraphQLTransportException(
        'private token URL',
        statusCode: 403,
        retryAfter: Duration(minutes: 1),
        requestStage: GraphQLRequestStage.response,
      );
      var posts = 0;
      final httpClient = MockClient((_) async {
        posts++;
        return http.Response('{}', 200);
      });
      final client = GraphQLClient.http(
        _endpoint,
        client: httpClient,
        requestHeaders: (_) => throw failure,
      );
      addTearDown(httpClient.close);
      addTearDown(client.close);
      await expectLater(
        client.execute(_edit),
        throwsA(
          isA<GraphQLTransportException>()
              .having(
                (e) => e.requestStage,
                'stage',
                GraphQLRequestStage.beforeSend,
              )
              .having((e) => e.statusCode, 'status', isNull)
              .having((e) => e.retryAfter, 'delay', isNull)
              .having(
                (e) => e.failureKind,
                'kind',
                GraphQLTransportFailureKind.other,
              )
              .having((e) => e.cause, 'original error', same(failure))
              .having(
                (e) => e.toString(),
                'message',
                isNot(contains('private')),
              ),
        ),
      );
      expect(posts, 0);
    },
  );

  test(
    'network failures distinguish handoff from a broken response body',
    () async {
      for (final stage in [
        GraphQLRequestStage.inFlight,
        GraphQLRequestStage.response,
      ]) {
        final failure = http.ClientException('connection dropped');
        var calls = 0;
        final httpClient = MockClient.streaming((request, bytes) async {
          calls++;
          await bytes.drain<void>();
          if (stage == GraphQLRequestStage.inFlight) throw failure;
          return http.StreamedResponse(
            Stream.error(failure),
            503,
            headers: {'Retry-After': '8'},
          );
        });
        final client = GraphQLClient.http(_endpoint, client: httpClient);
        addTearDown(httpClient.close);
        addTearDown(client.close);
        for (final timeout in [null, _long]) {
          await expectLater(
            client.execute(_edit, timeout: timeout),
            throwsA(
              isA<GraphQLTransportException>()
                  .having((e) => e.requestStage, 'stage', stage)
                  .having(
                    (e) => e.statusCode,
                    'status',
                    stage == GraphQLRequestStage.response ? 503 : isNull,
                  )
                  .having(
                    (e) => e.retryAfter,
                    'delay',
                    stage == GraphQLRequestStage.response
                        ? const Duration(seconds: 8)
                        : isNull,
                  )
                  .having(
                    (e) => e.failureKind,
                    'kind',
                    GraphQLTransportFailureKind.client,
                  )
                  .having((e) => e.timeoutPhase, 'timeout', isNull)
                  .having((e) => e.cause, 'cause', same(failure)),
            ),
          );
        }
        expect(calls, 2);
      }
    },
  );

  test(
    'protocol failures distinguish variable encoding from response decoding',
    () async {
      const invalidBook = '{"data":{"book":5}}';
      const replies = [
        '{',
        '[]',
        '{}',
        '{"errors":[]}',
        '{"errors":[{"message":"denied","path":[-1]}]}',
        invalidBook,
      ];
      var posts = 0;
      final httpClient = MockClient(
        (_) async => http.Response(
          replies[posts++],
          422,
          headers: {
            'CONTENT-TYPE': 'application/graphql-response+json; charset=UTF-8',
            'Retry-After': '15',
          },
        ),
      );
      final client = GraphQLClient.http(_endpoint, client: httpClient);
      addTearDown(httpClient.close);
      addTearDown(client.close);
      Matcher stage(
        GraphQLRequestStage value, {
        int? status,
        bool typed = false,
      }) => throwsA(
        isA<GraphQLProtocolException>()
            .having((e) => e.requestStage, 'stage', value)
            .having((e) => e.statusCode, 'status', status)
            .having(
              (e) => e.retryAfter,
              'delay',
              status == null ? null : const Duration(seconds: 15),
            )
            .having(
              (e) => e.rawResult?.retryAfter,
              'raw result delay',
              typed ? const Duration(seconds: 15) : null,
            )
            .having(
              (e) => e.rawResult?.statusCode,
              'raw result status',
              typed ? status : null,
            ),
      );
      await expectLater(
        client.execute(_InvalidVariables()),
        stage(GraphQLRequestStage.beforeSend),
      );
      await expectLater(
        client.executeRaw('mutation Edit { edit }', variables: {'v': Object()}),
        stage(GraphQLRequestStage.beforeSend),
      );
      expect(posts, 0);
      for (final body in replies) {
        await expectLater(
          client.execute(const GetBook(id: '42')),
          stage(
            GraphQLRequestStage.response,
            status: 422,
            typed: body == invalidBook,
          ),
        );
      }
      expect(posts, replies.length);
    },
  );

  test(
    'per-operation headers override defaults without leaking between calls',
    () async {
      final auth = Completer<String>();
      final sent = <http.Request>[];
      const withCharset = 'application/json; charset=utf-8';
      final defaults = {
        'Authorization': 'initial',
        'X-Version': '1',
        'Content-Type': withCharset,
      };
      final httpClient = MockClient((req) async {
        sent.add(req);
        return http.Response('{"data":{"book":null}}', 200);
      });
      final client = GraphQLClient.http(
        _endpoint,
        client: httpClient,
        headers: defaults,
        requestHeaders: (request) async => switch (request.operationName) {
          'GetBook' => {
            'AUTHORIZATION': await auth.future,
            'CONTENT-TYPE': 'application/vnd.example+json',
            'X-Id': request.variables['id']! as String,
          },
          _ => {},
        },
      );
      addTearDown(httpClient.close);
      addTearDown(client.close);
      defaults['Authorization'] = 'changed';
      final first = client.execute(const GetBook(id: '42'));
      await client.executeRaw('{ book { id } }');
      auth.complete('fresh');
      await first;
      await client.executeRaw('{ book { id } }');
      expect(sent.map((r) => r.headers['authorization']), [
        'initial',
        'fresh',
        'initial',
      ]);
      expect(sent.map((r) => r.headers['x-id']), [null, '42', null]);
      expect(sent[1].headers['x-version'], '1');
      expect(sent.map((r) => r.headers['content-type']), [
        withCharset,
        'application/vnd.example+json',
        withCharset,
      ]);
      expect(
        sent[1].headers.keys.where((s) => s.toLowerCase() == 'authorization'),
        hasLength(1),
      );
    },
  );

  test(
    'concurrent refresh fails once and clears before a later call',
    () async {
      var lookups = 0, posts = 0;
      final session = SessionHeaders(() async {
        if (++lookups == 1) throw StateError('sensitive context');
        return 'new';
      });
      final httpClient = MockClient((req) async {
        posts++;
        expect(req.headers['authorization'], 'Bearer new');
        return http.Response('{"data":{}}', 200);
      });
      final client = GraphQLClient.http(
        _endpoint,
        client: httpClient,
        requestHeaders: session.call,
      );
      addTearDown(httpClient.close);
      addTearDown(client.close);
      final failure = throwsA(
        isA<GraphQLTransportException>().having(
          (e) => e.toString(),
          'message',
          isNot(contains('sensitive context')),
        ),
      );
      await Future.wait([
        expectLater(client.execute(_edit), failure),
        expectLater(client.executeRaw('{ id }'), failure),
      ]);
      expect(posts, 0);
      expect(lookups, 1);
      await client.executeRaw('{ id }');
      expect(posts, 1);
      expect(lookups, 2);
    },
  );

  test(
    'a timed-out edit cannot start a POST when its headers arrive late',
    () async {
      final pending = Completer<Map<String, String>>();
      var posts = 0;
      late GraphQLRequest captured;
      final httpClient = MockClient((_) async {
        posts++;
        return http.Response('{"data":{}}', 200);
      });
      final client = GraphQLClient.http(
        _endpoint,
        client: httpClient,
        requestTimeout: _long,
        requestHeaders: (request) {
          captured = request;
          return pending.future;
        },
      );
      addTearDown(httpClient.close);
      addTearDown(client.close);
      await expectLater(
        client.execute(_edit, timeout: _short),
        throwsA(
          _timedOut
              .having((e) => e.statusCode, 'status', isNull)
              .having(
                (e) => e.timeoutPhase,
                'phase',
                GraphQLTimeoutPhase.requestHeaders,
              )
              .having(
                (e) => e.requestStage,
                'stage',
                GraphQLRequestStage.beforeSend,
              ),
        ),
      );
      expect(captured.isAborted, isTrue);
      pending.complete({'Authorization': 'new'});
      await Future<void>.delayed(Duration.zero);
      expect(posts, 0);
    },
  );

  test(
    'closing during a header lookup prevents a late edit on a shared client',
    () async {
      final pending = Completer<Map<String, String>>();
      var posts = 0;
      final httpClient = MockClient((_) async {
        posts++;
        return http.Response('{"data":{}}', 200);
      });
      final client = GraphQLClient.http(
        _endpoint,
        client: httpClient,
        requestHeaders: (_) => pending.future,
      );
      addTearDown(httpClient.close);
      final call = client.execute(_edit);
      client.close();
      pending.complete({});
      await expectLater(call, throwsA(isA<GraphQLTransportException>()));
      expect(posts, 0);
      await httpClient.get(_endpoint);
      expect(posts, 1);
    },
  );

  test(
    'a deadline while waiting for a response does not retry the POST',
    () async {
      final pending = Completer<http.Response>();
      var calls = 0;
      final httpClient = MockClient((_) {
        calls++;
        return pending.future;
      });
      final client = GraphQLClient.http(_endpoint, client: httpClient);
      addTearDown(httpClient.close);
      addTearDown(client.close);
      await expectLater(
        client.execute(_edit, timeout: _short),
        throwsA(
          _timedOut
              .having((e) => e.statusCode, 'status', isNull)
              .having((e) => e.timeoutPhase, 'phase', GraphQLTimeoutPhase.http)
              .having(
                (e) => e.requestStage,
                'stage',
                GraphQLRequestStage.inFlight,
              ),
        ),
      );
      pending.complete(http.Response('{"data":{}}', 200));
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);
    },
  );

  test('the default deadline covers the body even if the HTTP client ignores abort', () async {
    final body = StreamController<List<int>>();
    final aborted = Completer<void>();
    final httpClient = MockClient.streaming((request, bytes) async {
      await bytes.drain<void>();
      (request as http.Abortable).abortTrigger!.then((_) => aborted.complete());
      return http.StreamedResponse(
        body.stream,
        200,
        headers: {'retry-after': '12'},
      );
    });
    final client = GraphQLClient.http(
      _endpoint,
      client: httpClient,
      requestTimeout: _short,
    );
    addTearDown(httpClient.close);
    addTearDown(client.close);
    await expectLater(
      client.executeRaw('{ id }'),
      throwsA(
        _timedOut
            .having((e) => e.statusCode, 'status', 200)
            .having((e) => e.retryAfter, 'delay', const Duration(seconds: 12))
            .having((e) => e.timeoutPhase, 'phase', GraphQLTimeoutPhase.http)
            .having(
              (e) => e.requestStage,
              'stage',
              GraphQLRequestStage.response,
            ),
      ),
    );
    await aborted.future.timeout(_long);
    body.addError(StateError('ignored late failure'));
    await body.close();
  });

  test('an HTTP 401 never replays the timed mutation', () async {
    var posts = 0;
    final httpClient = MockClient((request) async {
      posts++;
      expect(request.method, 'POST');
      expect(request.headers['authorization'], 'Bearer demo');
      expect(jsonDecode(request.body), {
        'query': _edit.document,
        'operationName': _edit.operationName,
        'variables': _edit.variables,
      });
      return http.Response('Unauthorized', 401);
    });
    final client = GraphQLClient.http(
      _endpoint,
      client: httpClient,
      requestTimeout: _long,
      requestHeaders: (_) => {'authorization': 'Bearer demo'},
    );
    addTearDown(httpClient.close);
    addTearDown(client.close);
    await expectLater(
      client.execute(_edit),
      throwsA(
        isA<GraphQLTransportException>()
            .having((e) => e.statusCode, 'HTTP status', 401)
            .having(
              (e) => e.requestStage,
              'stage',
              GraphQLRequestStage.response,
            )
            .having((e) => e.timeoutPhase, 'phase', isNull),
      ),
    );
    expect(posts, 1);
  });

  test(
    'custom transports observe timeouts without sending local metadata',
    () async {
      final pending = Completer<Map<String, Object?>>();
      late GraphQLRequest observed;
      final client = GraphQLClient(
        _Transport((request) {
          observed = request;
          return pending.future;
        }),
        requestTimeout: _short,
      );
      addTearDown(client.close);
      await expectLater(
        client.executeRaw('{ id }'),
        throwsA(
          _timedOut
              .having(
                (e) => e.timeoutPhase,
                'phase',
                GraphQLTimeoutPhase.transport,
              )
              .having((e) => e.requestStage, 'stage', isNull),
        ),
      );
      expect(observed.toJson(), {
        'query': '{ id }',
        'variables': <String, Object?>{},
      });
      expect(observed.isAborted, isTrue);
      await observed.abortTrigger!;
      pending.complete({'data': {}});
    },
  );

  test('non-positive timeouts fail before any callback or send', () async {
    var calls = 0;
    final transport = _Transport((_) async {
      calls++;
      return {'data': {}};
    });
    for (final invalid in [Duration.zero, const Duration(seconds: -1)]) {
      expect(
        () => GraphQLClient(transport, requestTimeout: invalid),
        throwsArgumentError,
      );
      expect(
        () => GraphQLClient.http(_endpoint, requestTimeout: invalid),
        throwsArgumentError,
      );
      final client = GraphQLClient(transport);
      await expectLater(
        client.executeRaw('{ id }', timeout: invalid),
        throwsArgumentError,
      );
      client.close();
    }
    expect(calls, 0);
  });
}

final class _Transport(
  final Future<Map<String, Object?>> Function(GraphQLRequest) sendRequest,
) implements GraphQLTransport {
  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) =>
      sendRequest(request);
}

final class _InvalidVariables implements Operation<bool> {
  @override
  String get document => 'mutation Edit { edit }';
  @override
  String get operationName => 'Edit';
  @override
  Map<String, Object?> get variables => throw const FormatException('codec');
  @override
  bool decode(Map<String, Object?> data) => true;
}
