import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/generator.dart';

void main() {
  final fixtures = jsonDecode(File('fixtures.json').readAsStringSync()) as List;
  final imports = StringBuffer(), checks = StringBuffer();
  Directory('lib').createSync();
  for (final (index, row) in fixtures.indexed) {
    final id = row['id'] as String;
    final path = '$id.graphql';
    final schema = File(path).readAsStringSync();
    final documents = {'read.graphql': row['query'] as String};
    final summary = validateSources(
      schemaName: path,
      schema: schema,
      documents: documents,
    );
    if (summary.operationCount != 1 || summary.fragmentCount != 1) {
      throw StateError('Expected one operation and fragment for $id');
    }
    final getter = _getter(row['steps'] as List);
    for (final mode in UnknownEnumPolicy.values) {
      String emit() => generateSources(
        schemaName: path,
        schema: schema,
        documents: documents,
        unknownEnums: mode,
      );
      final code = emit();
      if (code != emit()) throw StateError('Unstable output for $id');
      final prefix = 'case${index}_${mode.name}';
      final output = 'lib/$prefix.dart';
      File(output).writeAsStringSync(code);
      imports.writeln("import '$output' as $prefix;");
      checks.writeln('''
  await check<$prefix.ProbeData>(
    rows[$index],
    (details) => $prefix.Probe(details: details),
    (data) {
      final item = $getter;
      return (item.gql__typename, item.caption, item.extra);
    },
  );''');
    }
  }
  final program = File('exercise.dart.in')
      .readAsStringSync()
      .replaceFirst('// IMPORTS', imports.toString())
      .replaceFirst('// CHECKS', checks.toString());
  File('exercise.dart').writeAsStringSync(program);
  stdout.writeln(
    'Validated ${fixtures.length} schemas and generated two stable libraries per schema.',
  );
}

// Only fixed aliases and list/nullability wrappers enter the Dart program.
String _getter(List<dynamic> steps) {
  final result = StringBuffer('data');
  for (final (index, flags) in steps.indexed) {
    result.write(index == 0 ? '.record' : '.child');
    for (final (depth, nullable) in (flags as List).indexed) {
      if (depth != 0) result.write('.single');
      if (nullable as bool) result.write('!');
    }
  }
  return result.toString();
}
