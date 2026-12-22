/// Validate GraphQL operations and generate Dart source without file I/O.
library;

import 'src/compiler/compiler.dart';
import 'src/compiler/emitter.dart';
import 'src/compiler/scalars.dart';

export 'src/compiler/scalars.dart' show ScalarMapping;

/// Generates Dart operations for one GraphQL [document] against [schema] SDL.
///
/// [scalars] maps custom GraphQL scalar names to Dart types and codecs.
/// Throws [FormatException] for invalid definitions or scalar mappings.
String generate({
  required String schema,
  required String document,
  Map<String, ScalarMapping> scalars = const {},
}) => generateSources(
  schema: schema,
  documents: {'operations.graphql': document},
  scalars: scalars,
);

/// Validates a single GraphQL [document] against [schema] without emitting code.
///
/// Throws [FormatException] on the first invalid or unsupported definition.
void validate({
  required String schema,
  required String document,
  Map<String, ScalarMapping> scalars = const {},
}) => validateSources(
  schema: schema,
  documents: {'operations.graphql': document},
  scalars: scalars,
);

/// Generates one Dart library from named sources, ordered by filename.
///
/// Keys of [documents] and [schemaName] label diagnostics. Named fragments may
/// be shared across files. [scalars] maps custom GraphQL scalar names to Dart
/// types and codecs. Throws [FormatException] if validation fails.
String generateSources({
  required String schema,
  required Map<String, String> documents,
  String schemaName = 'schema.graphql',
  Map<String, ScalarMapping> scalars = const {},
}) {
  validateMappings(scalars);
  final program = compile(
    schema,
    schemaName,
    documents,
    scalarNames: scalars.keys,
  );
  return emitDart(program, scalars: scalars);
}

/// Checks named GraphQL [documents] with the same rules as [generateSources].
///
/// Throws [FormatException] on the first validation failure.
void validateSources({
  required String schema,
  required Map<String, String> documents,
  String schemaName = 'schema.graphql',
  Map<String, ScalarMapping> scalars = const {},
}) {
  validateMappings(scalars);
  compile(
    schema,
    schemaName,
    documents,
    scalarNames: scalars.keys,
    includeDocuments: false,
  );
}
