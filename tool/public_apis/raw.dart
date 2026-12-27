import 'dart:convert';
import 'dart:io';

import 'shared.dart';

Future<void> main() async {
  final introspection = File('introspection.graphql').readAsStringSync();
  for (final entry in cases.entries) {
    final id = entry.key;
    final c = entry.value;
    final transport = PublicClient();
    final client = connect(c, transport);
    var stage = 'raw';
    try {
      final query = c['query'] as String;
      final r = await client.executeRaw(
        query,
        operationName: RegExp(r'^query\s+(\w+)').firstMatch(query)![1],
        variables: c['variables'] as Json,
      );
      if (r.errors.isNotEmpty) throw StateError(r.errors.first.message);
      probe(c, r.dataOrThrow);
      transport.record(id, stage);
      print('raw $id HTTP ${r.statusCode}');
      if (c['schema'] != null) continue;
      stage = 'introspection';
      final s = await client.executeRaw(
        introspection,
        operationName: 'IntrospectionQuery',
      );
      if (s.errors.isNotEmpty) throw StateError(s.errors.first.message);
      final schema = s.dataOrThrow['__schema'];
      if (schema is! Json || schema['types'] is! List) {
        throw StateError('Schema unavailable');
      }
      File('cache/$id.intro').writeAsStringSync(jsonEncode(s.data));
      transport.record(id, stage);
    } catch (e) {
      transport.record(id, stage, error: e);
    } finally {
      client.close();
      transport.close();
    }
  }
}
