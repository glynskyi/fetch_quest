import 'dart:convert';
import 'dart:io';

import 'shared.dart';

Future<void> main() async {
  for (final entry in cases.entries) {
    final id = entry.key;
    if (entry.value['schema'] != null) continue;
    final path = 'cache/$id';
    final source = File('$path.intro');
    if (!source.existsSync()) continue;
    final transport = PublicClient(id, 'metadata');
    final client = connect(entry.value, transport);
    try {
      final schema =
          (jsonDecode(source.readAsStringSync()) as Json)['__schema'] as Json;
      bool supports(String type, String field) {
        // Some indexers omit the introspection types from a valid response.
        // Don't ask for optional fields unless they are advertised.
        final t = (schema['types'] as List<dynamic>).cast<Json>().firstWhere(
          (t) => t['name'] == type,
          orElse: () => const {},
        );
        return (t['fields'] as List<dynamic>? ?? []).cast<Json>().any(
          (f) => f['name'] == field,
        );
      }

      final oneOf = supports('__Type', 'isOneOf');
      final byUrl = supports('__Type', 'specifiedByURL');
      final repeat = supports('__Directive', 'isRepeatable');
      final selections = [
        if (oneOf || byUrl)
          'types { name ${oneOf ? "isOneOf" : ""} ${byUrl ? "specifiedByURL" : ""} }',
        if (repeat) 'directives { name isRepeatable }',
      ];
      if (selections.isEmpty) {
        transport.record(metadata: {'status': 'unsupported'});
        continue;
      }
      final query = 'query Metadata { __schema { ${selections.join(' ')} } }';
      final r = await client.executeRaw(query, operationName: 'Metadata');
      if (r.errors.isNotEmpty) throw StateError(r.errors.first.message);
      final meta = r.dataOrThrow['__schema'] as Json;
      final types = oneOf || byUrl
          ? (meta['types'] as List<dynamic>).cast<Json>()
          : const <Json>[];
      final directives = repeat
          ? (meta['directives'] as List<dynamic>).cast<Json>()
          : const <Json>[];
      final report = {
        if (oneOf)
          'oneOf': [
            for (final t in types)
              if (t['isOneOf'] == true) t['name'],
          ],
        if (byUrl)
          'specifiedBy': [
            for (final t in types)
              if (t['specifiedByURL'] != null) t['name'],
          ],
        if (repeat)
          'repeatable': [
            for (final d in directives)
              if (d['isRepeatable'] == true) d['name'],
          ],
      };
      transport.record(metadata: report);
      print('$id $report');
    } catch (e) {
      transport.record(error: e);
    } finally {
      client.close();
      transport.close();
    }
  }
}
