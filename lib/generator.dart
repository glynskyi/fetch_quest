/// Validate GraphQL operations and generate Dart source without file I/O.
library;

import 'src/compiler/compiler.dart';
import 'src/compiler/emitter.dart';
import 'src/compiler/enum_policy.dart';
import 'src/compiler/scalar_audit.dart';
import 'src/compiler/scalars.dart';
import 'src/introspection.dart';
import 'src/validation_failure.dart';

export 'src/compiler/compiler.dart'
    show
        CacheObject,
        CacheKeyAdvice,
        CacheKeyCoverage,
        CacheKeyUsage,
        CacheKeyOrigin,
        CacheSelectionRisk;
export 'src/compiler/enum_policy.dart';
export 'src/compiler/scalar_audit.dart' show ScalarEncodingRisk;
export 'src/compiler/scalars.dart' show ScalarMapping, ScalarWireFormat;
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
/// [addCacheKeys] and [cacheKeys] work as in [generateSources].
/// [allowDeprecatedImplementations] permits a field to be deprecated while
/// the corresponding interface field remains active.
/// Throws [FormatException] for invalid definitions or scalar mappings.
String generate({
  required String schema,
  required String document,
  Map<String, ScalarMapping> scalars = const {},
  UnknownEnumPolicy unknownEnums = UnknownEnumPolicy.reject,
  bool addCacheKeys = false,
  Map<String, List<String>> cacheKeys = const {},
  bool allowDeprecatedImplementations = false,
}) => generateSources(
  schema: schema,
  documents: {'operations.graphql': document},
  scalars: scalars,
  unknownEnums: unknownEnums,
  addCacheKeys: addCacheKeys,
  cacheKeys: cacheKeys,
  allowDeprecatedImplementations: allowDeprecatedImplementations,
);

/// Validates a single GraphQL [document] against [schema] without emitting code.
///
/// Supply [onScalarRisk] to audit nullable inputs, [onCacheRisk] to audit wire
/// selections, [onCacheKeyAdvice] to review missing custom scalar IDs,
/// [onCacheKeyUsage] to inspect key declarations or [onCacheKeyCoverage]
/// to check their selection at each path as in [validateSources].
/// [allowDeprecatedImplementations] has the same effect as in [generate].
/// Throws [FormatException] on the first invalid or unsupported definition.
/// [onCacheKeyOrigin] identifies explicit, automatic, missing and disabled keys.
/// [onOperationDocument] receives the exact wire documents after validation.
/// Supplying [onOperationError] collects the first error per independent operation
/// before throwing the first one. Schema and document setup errors still fail fast.
ValidationSummary validate({
  required String schema,
  required String document,
  Map<String, ScalarMapping> scalars = const {},
  void Function(ScalarEncodingRisk risk)? onScalarRisk,
  void Function(CacheSelectionRisk risk)? onCacheRisk,
  void Function(CacheKeyAdvice advice)? onCacheKeyAdvice,
  void Function(CacheObject object)? onCacheObject,
  void Function(CacheKeyUsage usage)? onCacheKeyUsage,
  void Function(CacheKeyCoverage coverage)? onCacheKeyCoverage,
  void Function(CacheKeyCoverage coverage, CacheKeyOrigin origin)?
  onCacheKeyOrigin,
  void Function(String operation, FormatException error)? onOperationError,
  void Function(String operation, String document)? onOperationDocument,
  bool addCacheKeys = false,
  Map<String, List<String>> cacheKeys = const {},
  bool allowDeprecatedImplementations = false,
}) => validateSources(
  schema: schema,
  documents: {'operations.graphql': document},
  scalars: scalars,
  onScalarRisk: onScalarRisk,
  onCacheRisk: onCacheRisk,
  onCacheKeyAdvice: onCacheKeyAdvice,
  onCacheObject: onCacheObject,
  onCacheKeyUsage: onCacheKeyUsage,
  onCacheKeyCoverage: onCacheKeyCoverage,
  onCacheKeyOrigin: onCacheKeyOrigin,
  onOperationError: onOperationError,
  onOperationDocument: onOperationDocument,
  addCacheKeys: addCacheKeys,
  cacheKeys: cacheKeys,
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
///
/// [addCacheKeys] adds missing `__typename` and entity keys to the wire
/// document only. Query and mutation roots receive only `__typename`, and
/// subscription roots stay unchanged. By default, nested objects use an
/// argument-free `id` of type ID, String or Int. [cacheKeys] overrides the
/// fields for each named object, including members of abstract types. Each
/// field must return a single scalar and accept a call without arguments.
/// An empty list turns off the entity key for that type.
///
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
  bool addCacheKeys = false,
  Map<String, List<String>> cacheKeys = const {},
  bool allowDeprecatedImplementations = false,
}) {
  final source = _loadSchema(schema, schemaName, onWarning);
  validateMappings(scalars);
  final program = compile(
    source.text,
    schemaName,
    documents,
    convertedSdl: source.convertedSdl,
    scalars: scalars,
    addCacheKeys: addCacheKeys,
    cacheKeys: cacheKeys,
    allowDeprecatedImplementations: allowDeprecatedImplementations,
  );
  return emitDart(program, scalars: scalars, unknownEnums: unknownEnums);
}

/// Checks named GraphQL [documents] with the same rules as [generateSources].
///
/// After successful validation, [onScalarRisk] receives each nullable mapped
/// scalar input that permits a null encoder result. For each variable the
/// audit shows one shortest path per input field, including recursive types.
/// [onCacheRisk] receives missing or conflicting keys by response path after
/// applying [addCacheKeys] and [cacheKeys] as in [generateSources].
/// [onCacheKeyAdvice] reports missing custom scalar IDs on nested objects
/// without an explicit key policy, even when [addCacheKeys] is enabled.
/// [onCacheObject] includes every nested concrete type and response path,
/// even on the side of a reader/writer comparison that defines no keys.
/// [onCacheKeyUsage] reports the schema declaration and policy of each key
/// on nested concrete objects, including keys already selected, candidate
/// custom scalar IDs and eligible IDs disabled by an empty key list.
/// A deprecated interface ID selected directly has its own shared entry.
/// [onCacheKeyCoverage] reports the same entries with missing and conflict
/// flags after applying [addCacheKeys]. All usage and coverage records
/// precede any cache risks or advice.
/// These callbacks are independent and receive no reports if validation fails.
///
/// A [schemaName] ending in `.json` selects a local introspection snapshot.
/// [onWarning] reports missing metadata during conversion.
///
/// [allowDeprecatedImplementations] has the same effect as in [generateSources].
/// Throws [FormatException] on the first validation failure.
/// [onCacheKeyOrigin] identifies explicit, automatic, missing and disabled keys.
/// [onOperationDocument] receives the exact wire documents after validation.
/// Supplying [onOperationError] collects the first error per independent operation
/// before throwing the first one. Schema and document setup errors still fail fast.
ValidationSummary validateSources({
  required String schema,
  required Map<String, String> documents,
  String schemaName = 'schema.graphql',
  void Function(String message)? onWarning,
  void Function(ScalarEncodingRisk risk)? onScalarRisk,
  void Function(CacheSelectionRisk risk)? onCacheRisk,
  void Function(CacheKeyAdvice advice)? onCacheKeyAdvice,
  void Function(CacheObject object)? onCacheObject,
  void Function(CacheKeyUsage usage)? onCacheKeyUsage,
  void Function(CacheKeyCoverage coverage)? onCacheKeyCoverage,
  void Function(CacheKeyCoverage coverage, CacheKeyOrigin origin)?
  onCacheKeyOrigin,
  void Function(String operation, FormatException error)? onOperationError,
  void Function(String operation, String document)? onOperationDocument,
  Map<String, ScalarMapping> scalars = const {},
  bool addCacheKeys = false,
  Map<String, List<String>> cacheKeys = const {},
  bool allowDeprecatedImplementations = false,
}) {
  final source = _loadSchema(schema, schemaName, onWarning);
  validateMappings(scalars);
  final documentCount = documents.length;
  final program = compile(
    source.text,
    schemaName,
    documents,
    convertedSdl: source.convertedSdl,
    scalars: scalars,
    includeDocuments: false,
    onCacheRisk: onCacheRisk,
    onCacheKeyAdvice: onCacheKeyAdvice,
    onCacheObject: onCacheObject,
    onCacheKeyUsage: onCacheKeyUsage,
    onCacheKeyCoverage: onCacheKeyCoverage,
    onCacheKeyOrigin: onCacheKeyOrigin,
    onOperationError: onOperationError,
    onOperationDocument: onOperationDocument,
    addCacheKeys: addCacheKeys,
    cacheKeys: cacheKeys,
    allowDeprecatedImplementations: allowDeprecatedImplementations,
  );
  final summary = (
    operationCount: program.operations.length,
    fragmentCount: program.fragments?.definitions.length ?? 0,
    documentCount: documentCount,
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
