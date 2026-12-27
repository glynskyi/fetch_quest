import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;

typedef Json = Map<String, dynamic>;

final cases = {
  for (final c in (jsonDecode(
    File('cases.json').readAsStringSync(),
  ) as List<dynamic>).cast<Json>())
    c['id'] as String: c,
};

// All phases run sequentially in a fresh workspace. Stop sending to a
// throttled host for the rest of this run, including aliases and later phases.
class PublicClient extends http.BaseClient {
  PublicClient({http.Client? client, File? limits})
    : _client = client ?? http.Client(),
      _limits = limits ?? File('limited-hosts');

  final http.Client _client;
  final File _limits;
  int? status;
  bool blocked = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final host = request.url.host;
    status = null;
    blocked = _limits.existsSync() && _limits.readAsLinesSync().contains(host);
    if (blocked) {
      throw StateError('Host rate limited earlier in this run');
    }
    final response = await _client.send(request);
    status = response.statusCode;
    if (status == 429 ||
        response.headers.keys.any((h) => h.toLowerCase() == 'retry-after')) {
      _limits.writeAsStringSync('$host\n', mode: FileMode.append);
    }
    return response;
  }

  void record(String id, String stage, {Object? error}) {
    final state = blocked
        ? 'rate-limited'
        : error == null
        ? 'ok'
        : 'failed';
    final reason = error?.toString().split('\n').first;
    File('cache/$id.$stage.json').writeAsStringSync(
      jsonEncode({'status': state, 'http': ?status, 'reason': ?reason}),
    );
    if (error != null) {
      stderr.writeln('FAIL $id $stage $reason');
      exitCode = 1;
    }
  }

  @override
  void close() => _client.close();
}

GraphQLClient connect(Json c, PublicClient transport) {
  final url = Uri.parse(c['url'] as String);
  if (url.scheme != 'https' || !(c['query'] as String).startsWith('query ')) {
    throw StateError('Expected an HTTPS query');
  }
  return GraphQLClient.http(
    url,
    client: transport,
    headers: {
      'User-Agent':
          'FetchQuest/0.0.20 (+https://github.com/glynskyi/fetch_quest)',
      ...?(c['headers'] as Json?)?.cast<String, String>(),
    },
    requestTimeout: const Duration(seconds: 35),
  );
}

Object probe(Json c, Object? value) {
  for (final key in c['probe'] as List<dynamic>) {
    value = key is int ? (value as List<dynamic>)[key] : (value as Json)[key];
  }
  if (value == null || value is List || value is Map || value == '') {
    throw StateError('No scalar at probe path');
  }
  return value;
}
