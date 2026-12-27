import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/generator.dart';

void main(List<String> ids) {
  for (final id in ids) {
    final path = 'lib/$id';
    var schema = '$path/schema.json';
    late final query = File('$path/read.graphql').readAsStringSync();
    final record = <String, dynamic>{};
    var allowDeprecated = false;
    String compile(UnknownEnumPolicy policy) => generateSources(
      schemaName: schema,
      schema: File(schema).readAsStringSync(),
      documents: {'$path/read.graphql': query},
      unknownEnums: policy,
      allowDeprecatedImplementations: allowDeprecated,
    );
    try {
      try {
        compile(UnknownEnumPolicy.reject);
        record['strict'] = 'ok';
      } on FormatException catch (e) {
        record['strict'] = e.message;
        if (id == 'wpgraphql' && e.message.contains('Cannot deprecate')) {
          allowDeprecated = true;
        } else if (e.message.contains(
              'Type "GiftCard" has no fields. Referenced by QueryRoot.giftCard.',
            ) &&
            File('$path/catalog.json').existsSync()) {
          schema = '$path/catalog.json';
          try {
            compile(UnknownEnumPolicy.reject);
          } on FormatException catch (catalogError) {
            if (!catalogError.message.contains('Cannot deprecate')) rethrow;
            record['catalog'] = catalogError.message;
            allowDeprecated = true;
          }
        } else {
          rethrow;
        }
      }
      final outputs = {for (final p in UnknownEnumPolicy.values) p: compile(p)};
      for (final MapEntry(key: policy, value: code) in outputs.entries) {
        record[policy.name] = utf8.encode(code).length;
        if (policy == UnknownEnumPolicy.reject) {
          File('cache/$id.expected').writeAsStringSync(code);
          File('$path/api.fetch_quest.yaml').writeAsStringSync(
            'schema: $schema\noperations: [$path/read.graphql]\n${allowDeprecated ? "allow_deprecated_implementations: true\n" : ""}',
          );
        } else {
          File('$path/preserve.dart').writeAsStringSync(code);
        }
      }
    } catch (e) {
      record['error'] = e is FormatException
          ? e.message
          : e.toString().split('\n').first;
      exitCode = 1;
    }
    File('cache/$id.gen.json').writeAsStringSync(jsonEncode(record));
    print('$id $record');
  }
}
