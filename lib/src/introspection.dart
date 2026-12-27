import 'dart:collection';
import 'dart:convert';

import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:source_span/source_span.dart';

import 'compiler/diagnostics.dart' show parseSource;
import 'compiler/document.dart' show printValue;
import 'validation_failure.dart';

/// Converts a GraphQL introspection response or its `data` object to SDL.
///
/// Definitions and members are sorted by name. Standard introspection types,
/// built-in scalars and specified directives are implicit. `warnings` in the
/// result describe metadata missing from the snapshot. Introspection cannot
/// recover arbitrary applied directives or members excluded by the query.
///
/// Throws [FormatException] labelled with [schemaName] for malformed snapshots
/// or GraphQL errors. Validate the resulting SDL with your operations to check
/// schema semantics, including empty types and interface implementations.
({String sdl, List<String> warnings}) importIntrospection(
  String source, {
  String schemaName = 'schema.json',
}) {
  final Object? json;
  try {
    json = jsonDecode(source);
  } on FormatException catch (error) {
    final offset = error.offset;
    throw ValidationFailure(
      '$schemaName: Invalid JSON. ${error.message}',
      ValidationCode.invalidIntrospection,
      file: schemaName,
      location: offset == null
          ? null
          : SourceFile.fromString(source).location(offset),
    );
  }
  try {
    final response = _Node(json, 'response');
    if (response.read<List<Object?>>('errors') case [final first, ...]) {
      final message = _Node(first, 'errors[0]').read<String>('message');
      throw FormatException(
        'GraphQL errors in introspection response: ${jsonEncode(message)}',
      );
    }
    final data = response.has('data') ? response.child('data') : response;
    return _Importer(data.child('__schema')).convert();
  } on FormatException catch (error) {
    throw ValidationFailure(
      '$schemaName: ${error.message}',
      ValidationCode.invalidIntrospection,
      file: schemaName,
    );
  }
}

final _namePattern = RegExp(r'^[_A-Za-z][_0-9A-Za-z]*$');

String _name(Object? value, String path) {
  if (value is String && _namePattern.hasMatch(value)) return value;
  throw FormatException('$path: Expected a GraphQL name.');
}

// Keep a path for diagnostics, including when a deeply nested ofType is absent.
final class _Node {
  _Node(Object? value, this.path)
    : _data = value is Map<String, Object?>
          ? value
          : throw FormatException('$path: Expected an object.');

  final String path;
  final Map<String, Object?> _data;

  bool has(String key) => _data.containsKey(key);

  T? read<T extends Object>(String key) {
    final value = _data[key];
    if (value == null) return null;
    if (value is T) return value;
    throw FormatException('$path.$key: Expected $T.');
  }

  _Node child(String key) => _Node(_data[key], '$path.$key');

  String get name => _name(_data['name'], '$path.name');

  List<Object?> list(String key) =>
      read<List<Object?>>(key) ??
      (throw FormatException('$path.$key: Expected a list.'));

  Map<String, _Node> named(String key) {
    final result = SplayTreeMap<String, _Node>();
    for (final (index, value) in list(key).indexed) {
      final item = _Node(value, '$path.$key[$index]');
      final name = item.name;
      if (result.containsKey(name)) {
        throw FormatException('${item.path}: Duplicate name "$name".');
      }
      result[name] = item;
    }
    return result;
  }

  String description([String indent = '']) {
    final text = read<String>('description');
    return text == null ? '' : '$indent${jsonEncode(text)}\n';
  }
}

const _scalars = {'Int', 'Float', 'String', 'Boolean', 'ID'};
const _directives = {'include', 'skip', 'deprecated', 'specifiedBy', 'oneOf'};
const _introspectionTypes = {
  '__Schema',
  '__Type',
  '__TypeKind',
  '__Field',
  '__InputValue',
  '__EnumValue',
  '__Directive',
  '__DirectiveLocation',
};

final class _Importer {
  _Importer(this.schema);

  final _Node schema;
  final warnings = <String>{};
  final kinds = {for (final name in _scalars) name: 'SCALAR'};

  ({String sdl, List<String> warnings}) convert() {
    final types = schema.named('types')
      ..removeWhere((name, _) => _introspectionTypes.contains(name));
    for (final MapEntry(key: name, value: type) in types.entries) {
      final kind = type.read<String>('kind');
      if (kind == null || (_scalars.contains(name) && kind != 'SCALAR')) {
        throw FormatException('Invalid type kind for "$name".');
      }
      kinds[name] = kind;
    }
    final definitions = [_roots()];
    if (schema.has('directives')) {
      for (final directive in schema.named('directives').values) {
        if (!_directives.contains(directive.name)) {
          definitions.add(_directive(directive));
        }
      }
    } else {
      warnings.add(
        'Missing __Schema.directives. Custom directives are unknown.',
      );
    }
    for (final type in types.values) {
      if (!_scalars.contains(type.name)) definitions.add(_type(type));
    }
    return (sdl: '${definitions.join('\n\n')}\n', warnings: warnings.toList());
  }

  String _roots() {
    final roots = <String>[];
    for (final operation in ['query', 'mutation', 'subscription']) {
      final key = '${operation}Type';
      if (operation != 'query' && schema.read<Object>(key) == null) continue;
      final root = _namedType(schema.child(key), expected: 'OBJECT');
      roots.add('  $operation: $root');
    }
    return '${schema.description()}schema {\n${roots.join('\n')}\n}';
  }

  String _namedType(_Node node, {String? expected}) {
    final name = node.name;
    final kind = kinds[name];
    final given = node.read<String>('kind');
    if (kind == null ||
        (given != null && kind != given) ||
        (expected != null && kind != expected)) {
      throw FormatException('${node.path}: Unknown or invalid type "$name".');
    }
    return name;
  }

  String _reference(_Node node) {
    final kind = node.read<String>('kind');
    if (kind != 'NON_NULL' && kind != 'LIST') return _namedType(node);
    if (node.read<Object>('ofType') == null) {
      throw FormatException(
        '${node.path}.ofType: Truncated $kind reference. Include more '
        'nested ofType selections in the introspection query.',
      );
    }
    final inner = node.child('ofType');
    if (kind == 'NON_NULL' && inner.read<String>('kind') == 'NON_NULL') {
      throw FormatException('${node.path}: Unexpected nested NON_NULL.');
    }
    final type = _reference(inner);
    return kind == 'LIST' ? '[$type]' : '$type!';
  }

  String _type(_Node type) {
    final name = type.name;
    final kind = kinds[name];
    final description = type.description();
    switch (kind) {
      case 'SCALAR':
        if (!type.has('specifiedByURL')) {
          warnings.add(
            'Missing __Type.specifiedByURL. Scalar specifications may be absent.',
          );
        }
        final url = type.read<String>('specifiedByURL');
        final directive = url == null
            ? ''
            : ' @specifiedBy(url: ${jsonEncode(url)})';
        return '${description}scalar $name$directive';
      case 'UNION':
        final members = type
            .named('possibleTypes')
            .values
            .map((member) => _namedType(member, expected: 'OBJECT'));
        final suffix = members.isEmpty ? '' : ' = ${members.join(' | ')}';
        return '${description}union $name$suffix';
      case 'ENUM':
        final values = type
            .named('enumValues')
            .values
            .map(
              (value) =>
                  '${value.description('  ')}  ${value.name}${_deprecated(value)}',
            );
        return '${description}enum $name${_body(values)}';
      case 'INPUT_OBJECT':
        final oneOf = type.read<bool>('isOneOf');
        if (oneOf == null) {
          warnings.add(
            'Missing __Type.isOneOf. OneOf constraints may be absent.',
          );
        }
        final fields = type.named('inputFields').values;
        return '${description}input $name${oneOf == true ? ' @oneOf' : ''}'
            '${_body(fields.map((field) => _input(field, '  ')))}';
      case 'OBJECT':
      case 'INTERFACE':
        final keyword = kind == 'OBJECT' ? 'type' : 'interface';
        var interfaces = '';
        if (type.read<Object>('interfaces') == null) {
          warnings.add(
            'Missing __Type.interfaces. Interface implementations may be absent.',
          );
        } else {
          final parents = type
              .named('interfaces')
              .values
              .map((parent) => _namedType(parent, expected: 'INTERFACE'));
          if (parents.isNotEmpty) {
            interfaces = ' implements ${parents.join(' & ')}';
          }
        }
        final fields = type.named('fields').values.map(_field);
        return '$description$keyword $name$interfaces${_body(fields)}';
      default:
        throw FormatException('Unsupported type kind "$kind" for "$name".');
    }
  }

  // Empty types must remain visible for subsequent schema diagnostics.
  String _body(Iterable<String> lines) =>
      lines.isEmpty ? '' : ' {\n${lines.join('\n')}\n}';

  String _field(_Node field) =>
      '${field.description('  ')}  ${field.name}${_arguments(field, '  ')}: '
      '${_reference(field.child('type'))}${_deprecated(field)}';

  String _arguments(_Node node, String indent) {
    final args = node.named('args').values;
    if (args.isEmpty) return '';
    if (args.every((a) => a.read<String>('description') == null)) {
      return '(${args.map((a) => _input(a, '')).join(', ')})';
    }
    return '(\n${args.map((a) => _input(a, '$indent  ')).join('\n')}\n$indent)';
  }

  String _input(_Node node, String indent) {
    if (!node.has('defaultValue')) {
      warnings.add(
        'Missing __InputValue.defaultValue. Input defaults may be absent.',
      );
    }
    final value = node.read<String>('defaultValue');
    final suffix = value == null
        ? ''
        : ' = ${_defaultLiteral(value, node.path)}';
    return '${node.description(indent)}$indent${node.name}: '
        '${_reference(node.child('type'))}$suffix'
        '${_deprecated(node, input: true)}';
  }

  String _deprecated(_Node node, {bool input = false}) {
    final flag = node.read<bool>('isDeprecated');
    final reason = node.read<String>('deprecationReason');
    if (flag == null) {
      warnings.add(
        input
            ? 'Missing __InputValue.isDeprecated. Input deprecations may be absent.'
            : 'Missing isDeprecated. Field or enum deprecations may be absent.',
      );
    }
    if (flag == false || (flag == null && reason == null)) return '';
    return reason == null
        ? ' @deprecated'
        : ' @deprecated(reason: ${jsonEncode(reason)})';
  }

  String _directive(_Node node) {
    final locations =
        node
            .list('locations')
            .map((value) => _name(value, '${node.path}.locations'))
            .toList()
          ..sort();
    if (locations.isEmpty || locations.toSet().length != locations.length) {
      throw FormatException('Expected unique locations for @${node.name}.');
    }
    // Let the same parser used for SDL identify unsupported locations.
    try {
      parseString('directive @${node.name} on ${locations.join(' | ')}');
    } on SourceSpanException catch (error) {
      throw FormatException('${node.path}.locations: ${error.message}');
    }
    final repeatable = node.read<bool>('isRepeatable');
    if (repeatable == null) {
      warnings.add(
        'Missing __Directive.isRepeatable. Directive repetition may be restricted.',
      );
    }
    return '${node.description()}directive @${node.name}${_arguments(node, '')}'
        '${repeatable == true ? ' repeatable' : ''} on ${locations.join(' | ')}';
  }
}

// Parse in a constant context. Keep the closing brace on a separate line so
// a comment cannot hide it, and emit only the value without source comments.
String _defaultLiteral(String value, String path) {
  Never invalid() =>
      throw FormatException('$path.defaultValue: Expected a GraphQL constant.');
  final DocumentNode document;
  try {
    document = parseSource('input Check { arg: String = $value\n}', path);
  } on FormatException {
    invalid();
  }
  if (document.definitions case [
    InputObjectTypeDefinitionNode(
      fields: [
        InputValueDefinitionNode(defaultValue: final literal?, directives: []),
      ],
    ),
  ]) {
    return printValue(literal);
  }
  invalid();
}
