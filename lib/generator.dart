/// Validate GraphQL operations and generate Dart source without file I/O.
library;

import 'src/compiler/compiler.dart';
import 'src/compiler/emitter.dart';
import 'src/compiler/enum_policy.dart';
import 'src/compiler/scalar_audit.dart';
import 'src/compiler/scalars.dart';
import 'src/introspection.dart';
import 'src/validation_failure.dart';

export 'src/compiler/enum_policy.dart';
export 'src/compiler/scalar_audit.dart' show ScalarEncodingRisk;
export 'src/compiler/scalars.dart' show ScalarMapping;
export 'src/introspection.dart' show importIntrospection;

/// Counts of executable operations, named fragment definitions and input
/// documents in a valid project. A shared fragment is counted once, regardless
/// of how many operations use it. Schema and configuration files are excluded.
typedef ValidationSummary = ({
  int operationCount,
  int fragmentCount,
  int documentCount,
});

/// Generates Dart operations for one GraphQL [document] against [schema] SDL.
///
/// [scalars] maps custom GraphQL scalar names to Dart types and codecs.
/// [unknownEnums] controls forward compatibility for enum response values.
/// [allowDeprecatedImplementations] permits a field to be deprecated while
/// the corresponding interface field remains active.
/// Throws [FormatException] for invalid definitions or scalar mappings.
String generate({
  required String schema,
  required String document,
  Map<String, ScalarMapping> scalars = const {},
  UnknownEnumPolicy unknownEnums = UnknownEnumPolicy.reject,
  bool allowDeprecatedImplementations = false,
}) => generateSources(
  schema: schema,
  documents: {'operations.graphql': document},
  scalars: scalars,
  unknownEnums: unknownEnums,
  allowDeprecatedImplementations: allowDeprecatedImplementations,
);

/// Validates a single GraphQL [document] against [schema] without emitting code.
///
/// Supply [onScalarRisk] to audit nullable inputs as in [validateSources].
/// [allowDeprecatedImplementations] has the same effect as in [generate].
/// Throws [FormatException] on the first invalid or unsupported definition.
ValidationSummary validate({
  required String schema,
  required String document,
  Map<String, ScalarMapping> scalars = const {},
  void Function(ScalarEncodingRisk risk)? onScalarRisk,
  bool allowDeprecatedImplementations = false,
}) => validateSources(
  schema: schema,
  documents: {'operations.graphql': document},
  scalars: scalars,
  onScalarRisk: onScalarRisk,
  allowDeprecatedImplementations: allowDeprecatedImplementations,
);

/// Generates one Dart library from named sources, ordered by filename.
///
/// A [schemaName] ending in `.json` selects a local introspection snapshot.
/// [onWarning] reports missing metadata during conversion.
///
/// Keys of [documents] and [schemaName] label diagnostics. Named fragments may
/// be shared across files. [scalars] maps custom GraphQL scalar names to Dart
/// types and codecs. [unknownEnums] applies to every enum in this library.
/// [allowDeprecatedImplementations] permits a field to be deprecated while
/// the corresponding interface field remains active.
/// Throws [FormatException] if validation fails.
String generateSources({
  required String schema,
  required Map<String, String> documents,
  String schemaName = 'schema.graphql',
  void Function(String message)? onWarning,
  Map<String, ScalarMapping> scalars = const {},
  UnknownEnumPolicy unknownEnums = UnknownEnumPolicy.reject,
  bool allowDeprecatedImplementations = false,
}) {
  final source = _loadSchema(schema, schemaName, onWarning);
  validateMappings(scalars);
  final program = compile(
    source.text,
    schemaName,
    documents,
    convertedSdl: source.convertedSdl,
    scalarNames: scalars.keys,
    allowDeprecatedImplementations: allowDeprecatedImplementations,
  );
  return emitDart(program, scalars: scalars, unknownEnums: unknownEnums);
}

/// Checks named GraphQL [documents] with the same rules as [generateSources].
///
/// After successful validation, [onScalarRisk] receives each nullable mapped
/// scalar input that permits a null encoder result. For each variable the
/// audit shows one shortest path per input field, including recursive types.
/// The callback is optional and has no effect on validation or generation.
///
/// A [schemaName] ending in `.json` selects a local introspection snapshot.
/// [onWarning] reports missing metadata during conversion.
///
/// [allowDeprecatedImplementations] has the same effect as in [generateSources].
/// Throws [FormatException] on the first validation failure.
ValidationSummary validateSources({
  required String schema,
  required Map<String, String> documents,
  String schemaName = 'schema.graphql',
  void Function(String message)? onWarning,
  void Function(ScalarEncodingRisk risk)? onScalarRisk,
  Map<String, ScalarMapping> scalars = const {},
  bool allowDeprecatedImplementations = false,
}) {
  final source = _loadSchema(schema, schemaName, onWarning);
  validateMappings(scalars);
  final program = compile(
    source.text,
    schemaName,
    documents,
    convertedSdl: source.convertedSdl,
    scalarNames: scalars.keys,
    includeDocuments: false,
    allowDeprecatedImplementations: allowDeprecatedImplementations,
  );
  final summary = (
    operationCount: program.operations.length,
    fragmentCount: program.fragments?.definitions.length ?? 0,
    documentCount: documents.length,
  );
  if (onScalarRisk != null) auditScalarInputs(program, scalars, onScalarRisk);
  return summary;
}

({String text, bool convertedSdl}) _loadSchema(
  String schema,
  String schemaName,
  void Function(String message)? onWarning,
) {
  if (!schemaName.toLowerCase().endsWith('.json')) {
    if (RegExp(r'^\s*\{\s*"').hasMatch(schema)) {
      throw ValidationFailure(
        '$schemaName: Expected GraphQL SDL. For introspection JSON use a '
        '.json schema path or call importIntrospection first.',
        ValidationCode.graphqlSyntax,
        file: schemaName,
      );
    }
    return (text: schema, convertedSdl: false);
  }
  final snapshot = importIntrospection(schema, schemaName: schemaName);
  for (final warning in snapshot.warnings) {
    onWarning?.call('$schemaName: $warning');
  }
  return (text: snapshot.sdl, convertedSdl: true);
}
