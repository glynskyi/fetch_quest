import 'dart:convert';
import 'dart:io';

import 'shared.dart';

Future<void> main() async {
  final introspection = File('introspection.graphql').readAsStringSync();
  for (final entry in cases.entries) {
    final id = entry.key;
    final c = entry.value;
    final ok = await read(id, c);
    if (ok && c['schema'] == null) {
      await read(id, c, introspection);
    }
  }
}

Future<bool> read(String id, Json c, [String? introspection]) async {
  final transport = PublicClient(
    id,
    introspection == null ? 'raw' : 'introspection',
  );
  final client = connect(c, transport);
  try {
    if (introspection == null) {
      final query = c['query'] as String;
      final r = await client.executeRaw(
        query,
        operationName: RegExp(r'^query\s+(\w+)').firstMatch(query)![1],
        variables: c['variables'] as Json,
      );
      if (r.errors.isNotEmpty) throw StateError(r.errors.first.message);
      probe(c, r.dataOrThrow);
      print('raw $id HTTP ${r.statusCode}');
    } else {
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
    }
    transport.record();
    return true;
  } catch (e) {
    transport.record(error: e);
    return false;
  } finally {
    client.close();
    transport.close();
  }
}
