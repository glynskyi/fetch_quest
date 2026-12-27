import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../shared.dart';

void main() {
  for (final (code, headers) in [
    (429, <String, String>{}),
    (503, {'Retry-After': '60'}),
  ]) {
    test('HTTP $code suppresses later checks on the same host', () async {
      final work = Directory.systemTemp.createTempSync('public-limits-');
      addTearDown(() => work.deleteSync(recursive: true));
      final hits = <String>[];
      Future<int> post(String url) async {
        // Each runner phase opens its own client.
        final client = PublicClient(
          limits: File('${work.path}/limits'),
          client: MockClient((request) async {
            hits.add(request.url.host);
            return http.Response('', code, headers: headers);
          }),
        );
        addTearDown(client.close);
        return (await client.post(Uri.parse(url))).statusCode;
      }

      expect(await post('https://one.invalid/graphql'), code);
      await expectLater(post('https://one.invalid/other'), throwsStateError);
      expect(await post('https://two.invalid/graphql'), code);
      expect(hits, ['one.invalid', 'two.invalid']);
    });
  }
}
