import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../shared.dart';

void main() {
  for (final (code, headers, stage) in [
    (429, <String, String>{}, 'introspection'),
    (503, {'Retry-After': '60'}, 'raw'),
    (200, {'retry-after': '5'}, 'metadata'),
  ]) {
    test('HTTP $code suppresses later checks on the same host', () async {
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
            return http.Response('', code, headers: headers);
          }),
        );
        addTearDown(client.close);
        try {
          final response = await client.post(Uri.parse(url));
          return client.result(
            error: response.statusCode == 200 ? null : 'HTTP error',
          );
        } on StateError catch (error) {
          return client.result(error: error);
        }
      }

      final first = await post('first', stage, 'https://one.invalid/graphql');
      expect(first, {
        'status': code == 200 ? 'ok' : 'failed',
        'attempted': true,
        'http': code,
        if (headers.isNotEmpty) 'retryAfter': true,
        if (code != 200) 'reason': 'HTTP error',
      });
      await post('other', 'raw', 'https://two.invalid/graphql');
      for (final next in ['raw', 'typed']) {
        final blocked = await post('alias', next, 'https://one.invalid/other');
        expect(blocked['status'], 'suppressed');
        expect(blocked['attempted'], isFalse);
        expect(blocked.containsKey('http'), isFalse);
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

  test(
    'a connection failure is an attempted request without an HTTP code',
    () async {
      final work = Directory.systemTemp.createTempSync('public-limits-');
      addTearDown(() => work.deleteSync(recursive: true));
      final client = PublicClient(
        'first',
        'raw',
        limits: File('${work.path}/limits'),
        client: MockClient(
          (_) async => throw http.ClientException('unavailable'),
        ),
      );
      addTearDown(client.close);
      await expectLater(
        client.post(Uri.parse('https://one.invalid/graphql')),
        throwsA(isA<http.ClientException>()),
      );
      expect(client.result(error: 'unavailable'), {
        'status': 'failed',
        'attempted': true,
        'reason': 'unavailable',
      });
    },
  );
}
