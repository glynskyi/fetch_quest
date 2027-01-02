import 'package:source_span/source_span.dart';

import '../validation_failure.dart';
import 'diagnostics.dart';

/// Additional validation for the JSON exchanged with a custom scalar codec.
enum ScalarWireFormat {
  /// A 24-hour time from `00:00` through `23:59` with two digits per field.
  hourMinute,
}

/// Maps one custom GraphQL scalar to a non-nullable Dart [type].
///
/// [import] exports both conversion functions. The decoder takes one JSON
/// value (such as a String or an int) and returns [type]. The encoder takes
/// [type] and returns JSON-compatible data. The generator handles nulls.
final class const ScalarMapping({
  required final String type,
  required final String import,
  required final String fromJsonFunctionName,
  required final String toJsonFunctionName,

  /// Library exporting [type]. Defaults to dart:core for common core types
  /// and to [import] for other types.
  final String? typeImport,

  /// Reject a null encoder result even in nullable GraphQL positions.
  ///
  /// Non-null positions always reject null results. Omitted values and
  /// explicit null inputs bypass the encoder regardless of this setting.
  final bool rejectNullEncoding = false,

  /// Check non-null JSON values before decoding and after encoding.
  final ScalarWireFormat? wireFormat,
}) {
  /// The resolved import URI for [type].
  String get typeLibrary =>
      typeImport ?? (_coreTypes.contains(type) ? 'dart:core' : import);
}

// Keep the coordinates on the parsed mapping, not on the public risk record.
// Programmatic mappings have no YAML location.
final class YamlScalarMapping({
  required final String name,
  required final String file,
  required final SourceLocation key,
  required final Map<String, SourceLocation> settings,
  required super.type,
  required super.import,
  super.typeImport,
  required super.fromJsonFunctionName,
  required super.toJsonFunctionName,
  required super.rejectNullEncoding,
  required super.wireFormat,
}) extends ScalarMapping;

extension ScalarLocations on Map<String, ScalarMapping> {
  // Callers can copy or re-key the map returned by parseScalarMappings.
  YamlScalarMapping? yamlMapping(String name) {
    final mapping = this[name];
    return mapping is YamlScalarMapping && mapping.name == name
        ? mapping
        : null;
  }

  ({int line, int column})? scalarMappingLocation(String name) {
    final key = yamlMapping(name)?.key;
    return key == null ? null : (line: key.line + 1, column: key.column + 1);
  }
}

final scalarName = RegExp(r'^[_A-Za-z][_0-9A-Za-z]*$');

const _coreTypes = {
  'BigInt',
  'DateTime',
  'Duration',
  'Object',
  'String',
  'Uri',
  'bool',
  'double',
  'int',
  'num',
};

void validateMappings(Map<String, ScalarMapping> scalars) {
  for (final MapEntry(key: name, value: mapping) in scalars.entries) {
    if (!scalarName.hasMatch(name)) {
      fail(
        'Expected a scalar name.',
        code: ValidationCode.invalidScalarMapping,
      );
    }
    void check(String property, String value, RegExp pattern) {
      if (!pattern.hasMatch(value) ||
          _invalidNames.contains(value) ||
          (property == 'type' && _invalidTypes.contains(value))) {
        final yaml = scalars.yamlMapping(name);
        fail(
          'Invalid $property for scalar "$name".',
          code: ValidationCode.invalidScalarMapping,
          scalar: name,
          path: yaml?.file,
          location: yaml?.settings[property],
        );
      }
    }

    check('type', mapping.type, _identifier);
    check('import', mapping.import, _library);
    if (mapping.typeImport case final uri?) check('typeImport', uri, _library);
    check('fromJsonFunctionName', mapping.fromJsonFunctionName, _identifier);
    check('toJsonFunctionName', mapping.toJsonFunctionName, _identifier);
  }
}

// Only public identifiers and plain library URIs can enter generated code.
final _identifier = RegExp(r'^[a-zA-Z$][a-zA-Z0-9_$]*$');
final _library = RegExp(
  r'^(?:dart:[a-z][a-z0-9_]*|'
  r'(?:package:[a-zA-Z_][a-zA-Z0-9_]*/|(?:\.\.?/)*)'
  r'(?:[a-zA-Z0-9_-]+/)*[a-zA-Z0-9_-][a-zA-Z0-9_.-]*\.dart)$',
);

const _invalidNames = {
  // Reserved words, plus names that can't describe a non-nullable value.
  'assert', 'await', 'break', 'case', 'catch', 'class', 'const', 'continue',
  'default', 'do', 'dynamic', 'else', 'enum', 'extends', 'false', 'final',
  'finally', 'for', 'if', 'in', 'is', 'new', 'null', 'rethrow', 'return',
  'super', 'switch', 'this', 'throw', 'true', 'try', 'var', 'void', 'while',
  'with', 'yield', 'Never', 'Null',
};

// Built-in identifiers are allowed as function names but not as types.
const _invalidTypes = {
  'abstract',
  'as',
  'covariant',
  'deferred',
  'export',
  'extension',
  'external',
  'factory',
  'Function',
  'get',
  'implements',
  'import',
  'interface',
  'late',
  'library',
  'mixin',
  'operator',
  'part',
  'required',
  'set',
  'static',
  'typedef',
};
