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

// Never stringify a request error or its cause. Both may contain credentials,
// request details or server data. Keep stderr and results.json on this path.
Json _failure(Object error) => switch (error) {
  GraphQLTransportException() => {
    'reason': 'transport',
    'failureKind': error.failureKind.name,
    'requestStage': ?error.requestStage?.name,
    'timeoutPhase': ?error.timeoutPhase?.name,
    'http': ?error.statusCode,
  },
  GraphQLProtocolException() => {
    'reason': 'protocol',
    'requestStage': ?error.requestStage?.name,
    'http': ?error.statusCode,
  },
  GraphQLResponseException() => {
    'reason': 'graphql',
    'http': ?error.statusCode,
  },
  CachedGraphQLErrors() => {'reason': 'graphql'},
  _ => {'reason': 'other'},
};

class CachedGraphQLErrors implements Exception {
  const CachedGraphQLErrors();
}

// All phases run sequentially in a fresh workspace. Stop sending to a
// throttled host for the rest of this run, including aliases and later phases.
class PublicClient extends http.BaseClient {
  PublicClient(this.id, this.stage, {http.Client? client, File? limits})
    : _client = client ?? http.Client(),
      _limits = limits ?? File('limited-hosts');

  final http.Client _client;
  final File _limits;
  final String id;
  final String stage;
  bool _attempted = false;
  int? _status;
  Json? _suppressedBy;
  bool _retryAfter = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final host = request.url.host;
    final limits = _limits.existsSync()
        ? jsonDecode(_limits.readAsStringSync()) as Json
        : <String, dynamic>{};
    _suppressedBy = limits[host] as Json?;
    if (_suppressedBy != null) {
      throw StateError('Host rate limited earlier in this run');
    }
    _attempted = true;
    final response = await _client.send(request);
    _status = response.statusCode;
    // Suppress even if the header is malformed or the response succeeds.
    // Only its presence goes into reports and the host list.
    _retryAfter = response.headers.keys.any(
      (h) => h.toLowerCase() == 'retry-after',
    );
    if (_status == 429 || _retryAfter) {
      limits[host] = {
        'id': id,
        'stage': stage,
        'http': _status,
        'retryAfter': _retryAfter,
      };
      _limits.writeAsStringSync(jsonEncode(limits));
    }
    return response;
  }

  Json result({Object? error}) => {
    'status': _suppressedBy != null
        ? 'suppressed'
        : error == null
        ? 'ok'
        : 'failed',
    'attempted': _attempted,
    if (_suppressedBy == null && error != null) ..._failure(error),
    'http': ?_status,
    if (_retryAfter) 'retryAfter': true,
    'suppressedBy': ?_suppressedBy,
  };

  void record({Object? error, Json? metadata}) {
    final report = result(error: error);
    File('cache/$id.$stage.json')
        .writeAsStringSync(jsonEncode({...report, ...?metadata}));
    if (error != null) {
      stderr.writeln('${report['status']} $id $stage ${jsonEncode(report)}');
      if (stage != 'metadata') exitCode = 1;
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
          'FetchQuest/0.0.27 (+https://github.com/glynskyi/fetch_quest)',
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
