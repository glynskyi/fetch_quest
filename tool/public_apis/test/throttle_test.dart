import 'dart:async';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../shared.dart';

void main() {
  for (final (code, headers, stage) in [
    (429, <String, String>{}, 'introspection'),
    (429, {'Retry-After': '60'}, 'raw'),
    (429, {'ReTrY-AfTeR': 'private malformed value'}, 'typed'),
    (503, {'Retry-After': '60'}, 'raw'),
    (200, {'retry-after': '5'}, 'metadata'),
  ]) {
    test('HTTP $code in $stage suppresses the same host', () async {
      final work = Directory.systemTemp.createTempSync('public-limits-');
      addTearDown(() => work.deleteSync(recursive: true));
      final hits = <String>[];
      Future<Json> post(String id, String stage, String url) async {
        // Each runner phase opens its own client.
        final client = PublicClient(
          id,
          stage,
          limits: File('${work.path}/limits'),
          client: MockClient((request) async {
            hits.add(request.url.host);
            return http.Response(
              '{"data":{"ok":true}}',
              code,
              headers: headers,
            );
          }),
        );
        addTearDown(client.close);
        final graphql = GraphQLClient.http(Uri.parse(url), client: client);
        addTearDown(graphql.close);
        try {
          await graphql.executeRaw('query Check { ok }');
          return client.result();
        } on GraphQLTransportException catch (error) {
          return client.result(error: error);
        }
      }

      final first = await post('first', stage, 'https://one.invalid/graphql');
      expect(first, {
        'status': code == 200 ? 'ok' : 'failed',
        'attempted': true,
        'http': code,
        if (headers.isNotEmpty) 'retryAfter': true,
        if (code != 200) ...{
          'reason': 'transport',
          'failureKind': 'other',
          'requestStage': 'response',
        },
      });
      await post('other', 'raw', 'https://two.invalid/graphql');
      for (final next in ['raw', 'typed']) {
        final blocked = await post('alias', next, 'https://one.invalid/other');
        expect(blocked['status'], 'suppressed');
        expect(blocked['attempted'], isFalse);
        expect(blocked.containsKey('http'), isFalse);
        expect(blocked.containsKey('failureKind'), isFalse);
        expect(blocked.containsKey('reason'), isFalse);
        expect(blocked['suppressedBy'], {
          'id': 'first',
          'stage': stage,
          'http': code,
          'retryAfter': headers.isNotEmpty,
        });
      }
      expect(hits, ['one.invalid', 'two.invalid']);
    });
  }

  const secret = 'https://one.invalid/graphql?token=private';
  Future<Json> attempt(
    Future<http.Response> Function(http.Request) send, {
    String stage = 'raw',
    String query = 'query Private { private }',
  }) async {
    final work = Directory.systemTemp.createTempSync('public-report-');
    addTearDown(() => work.deleteSync(recursive: true));
    final transport = PublicClient(
      'first',
      stage,
      limits: File('${work.path}/limits'),
      client: MockClient(send),
    );
    addTearDown(transport.close);
    final client = GraphQLClient.http(
      Uri.parse(secret),
      client: transport,
      headers: {'Authorization': 'Bearer private'},
      requestTimeout: const Duration(milliseconds: 50),
    );
    addTearDown(client.close);
    try {
      final result = await client.executeRaw(query);
      result.dataOrThrow;
      return transport.result();
    } catch (error) {
      return transport.result(error: error);
    }
  }

  test(
    'optional introspection errors omit the HTTP 200 response body',
    () async {
      final metadata = await attempt(
        (_) async => http.Response(
          '{"data":{"__schema":null},"errors":[{"message":"$secret"}]}',
          200,
        ),
        stage: 'metadata',
        query: 'query Metadata { __schema { types { name isOneOf } } }',
      );
      expect(metadata, {
        'status': 'failed',
        'attempted': true,
        'reason': 'graphql',
        'http': 200,
      });
    },
  );

  test('an HTTP deadline is distinct from a native socket failure', () async {
    final pending = Completer<http.Response>();
    expect(await attempt((_) => pending.future), {
      'status': 'failed',
      'attempted': true,
      'reason': 'transport',
      'failureKind': 'timeout',
      'requestStage': 'inFlight',
      'timeoutPhase': 'http',
    });
    expect(await attempt((_) async => throw const SocketException(secret)), {
      'status': 'failed',
      'attempted': true,
      'reason': 'transport',
      'failureKind': 'socket',
      'requestStage': 'inFlight',
    });
  });

  test('client errors omit the URI and message', () async {
    expect(
      await attempt((r) async => throw http.ClientException(secret, r.url)),
      {
        'status': 'failed',
        'attempted': true,
        'reason': 'transport',
        'failureKind': 'client',
        'requestStage': 'inFlight',
      },
    );
  });

  test(
    'GraphQL and protocol failures retain status without response data',
    () async {
      expect(
        await attempt(
          (_) async => http.Response(
            '{"data":{"private":42},"errors":[{"message":"$secret"}]}',
            200,
          ),
        ),
        {
          'status': 'failed',
          'attempted': true,
          'reason': 'graphql',
          'http': 200,
        },
      );
      expect(await attempt((_) async => http.Response(secret, 200)), {
        'status': 'failed',
        'attempted': true,
        'reason': 'protocol',
        'http': 200,
        'requestStage': 'response',
      });
    },
  );

  test('cached and arbitrary failures stay distinct from transport', () {
    final client = PublicClient(
      'first',
      'replay',
      client: MockClient((_) async => throw StateError(secret)),
    );
    addTearDown(client.close);
    expect(client.result(error: StateError(secret)), {
      'status': 'failed',
      'attempted': false,
      'reason': 'other',
    });
    expect(client.result(error: const CachedGraphQLErrors()), {
      'status': 'failed',
      'attempted': false,
      'reason': 'graphql',
    });
    expect(
      client.result(
        error: const GraphQLTransportException(
          secret,
          cause: HandshakeException(secret),
          statusCode: 503,
        ),
      ),
      {
        'status': 'failed',
        'attempted': false,
        'reason': 'transport',
        'failureKind': 'tls',
        'http': 503,
      },
    );
  });
}
