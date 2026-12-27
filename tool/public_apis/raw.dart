import 'dart:convert';
import 'dart:io';

import 'shared.dart';

Future<void> main() async {
  final introspection = File('introspection.graphql').readAsStringSync();
  for (final entry in cases.entries) {
    final id = entry.key;
    final c = entry.value;
    final client = connect(c);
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
      print('raw $id HTTP ${r.statusCode}');
      if (c['schema'] != null) continue;
      stage = 'introspection';
      final s = await client.executeRaw(
        introspection,
        operationName: 'IntrospectionQuery',
      );
      if (s.errors.isNotEmpty) throw StateError(s.errors.first.message);
      if (s.dataOrThrow['__schema'] == null) {
        throw StateError('Schema unavailable');
      }
      File('cache/$id.intro').writeAsStringSync(jsonEncode(s.data));
    } catch (e) {
      stderr.writeln('FAIL $id $stage $e');
      exitCode = 1;
    } finally {
      client.close();
    }
  }
}
