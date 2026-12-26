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

GraphQLClient connect(Json c, {http.Client? transport}) {
  final url = Uri.parse(c['url'] as String);
  if (url.scheme != 'https' || !(c['query'] as String).startsWith('query ')) {
    throw StateError('Expected an HTTPS query');
  }
  return GraphQLClient.http(
    url,
    client: transport,
    headers: {
      'User-Agent':
          'FetchQuest/0.0.16 (+https://github.com/glynskyi/fetch_quest)',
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
