/// Validate GraphQL operations and generate Dart source without file I/O.
library;

import 'src/compiler/compiler.dart';
import 'src/compiler/emitter.dart';

/// Generates Dart operations for one GraphQL [document] against [schema] SDL.
///
/// Throws [FormatException] for invalid or unsupported definitions.
String generate({required String schema, required String document}) =>
    generateSources(
      schema: schema,
      documents: {'operations.graphql': document},
    );

/// Validates a single GraphQL [document] against [schema] without emitting code.
///
/// Throws [FormatException] on the first invalid or unsupported definition.
void validate({required String schema, required String document}) =>
    validateSources(
      schema: schema,
      documents: {'operations.graphql': document},
    );

/// Generates one Dart library from named sources, ordered by filename.
///
/// Keys of [documents] and [schemaName] label diagnostics. Named fragments may
/// be shared across files. Throws [FormatException] if validation fails.
String generateSources({
  required String schema,
  required Map<String, String> documents,
  String schemaName = 'schema.graphql',
}) => emitDart(compile(schema, schemaName, documents));

/// Checks named GraphQL [documents] with the same rules as [generateSources].
///
/// Throws [FormatException] on the first validation failure.
void validateSources({
  required String schema,
  required Map<String, String> documents,
  String schemaName = 'schema.graphql',
}) {
  compile(schema, schemaName, documents, includeDocuments: false);
}
