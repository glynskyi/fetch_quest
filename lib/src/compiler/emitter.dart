import 'dart:convert';

import 'package:gql/ast.dart';

import 'enum_policy.dart';
import 'model.dart';
import 'scalars.dart';

String emitDart(
  Program program, {
  Map<String, ScalarMapping> scalars = const {},
  UnknownEnumPolicy unknownEnums = UnknownEnumPolicy.reject,
}) => _Emitter(program, scalars, unknownEnums).emit();

final class _Emitter {
  _Emitter(this.program, this._scalars, this._unknownEnums);

  final Program program;
  final Map<String, ScalarMapping> _scalars;
  final UnknownEnumPolicy _unknownEnums;
  final _imports = <String, String>{};
  bool _usesScalarDecoder = false;
  bool _usesScalarEncoder = false;
  bool _usesListEncoder = false;

  // Follow reverse edges so recursive and shared inputs get paths, while
  // input trees without mapped scalars keep their ordinary toJson calls.
  late final _encodingTypes = _findEncodingTypes();
  Set<String> _findEncodingTypes() {
    if (_scalars.isEmpty) return const {};
    final parents = <String, List<String>>{};
    for (final input in program.inputs.entries) {
      for (final field in input.value) {
        (parents[baseType(field.type)] ??= []).add(input.key);
      }
    }
    final pending = _scalars.keys.toList();
    final types = <String>{};
    while (pending.isNotEmpty) {
      final name = pending.removeLast();
      if (types.add(name)) pending.addAll(parents[name] ?? const []);
    }
    return types;
  }

  // GraphQL names starting with an underscore are always renamed by _Names.
  String _prefix(String uri) =>
      _imports.putIfAbsent(uri, () => '_scalar${_imports.length}');

  final _output = StringBuffer();
  final _enums = <String, String>{};
  final _inputs = <String, String>{};
  late final _typeNames = _Names(
    reserved: [
      // Dart treats a top-level main as the entry point even in a library.
      // Member names and wire names are unaffected.
      'main',
      if (_unknownEnums == UnknownEnumPolicy.preserve &&
          program.enums.isNotEmpty)
        'RegExp',
    ],
    originals: [
      for (final operation in program.operations) operation.name,
      ...program.enums.keys,
      ...program.inputs.keys,
    ],
  );
  bool _usesNullableDecoder = false;
  bool _usesRawJson = false;
  bool _usesInt = false;
  bool _usesFloat = false;
  bool _nonStandardMember = false;
  bool _nonStandardConstant = false;

  String emit() {
    // Give collisions a deterministic winner, independent of how operations
    // and fragments are grouped into files. Never reorder the wire document.
    final operations = program.operations.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final operationNames = {
      for (final operation in operations)
        operation: _typeNames.claim(
          operation.name,
          reserved: _operationMembers,
        ),
    };
    for (final name in program.enums.keys.toList()..sort()) {
      _enums[name] = _typeNames.claim(
        name,
        reserved: {
          ..._enumMembers,
          if (_unknownEnums == UnknownEnumPolicy.preserve) 'isKnown',
        },
      );
    }
    // Every choice variant has a field named value. Keep that field from
    // shadowing its own type, including the element type of a nested list.
    final inputMembers = program.oneOfInputs.isEmpty
        ? _inputMembers
        : const {..._inputMembers, 'value'};
    for (final name in program.inputs.keys.toList()..sort()) {
      _inputs[name] = _typeNames.claim(name, reserved: inputMembers);
    }

    if (program.fragments case final fragments?) {
      _nameFragments(fragments);
    }
    for (final entry in operationNames.entries) {
      final operation = entry.key;
      final name = entry.value;
      final resultName = _typeNames.claim('${name}Data');
      _writeOperation(name, operation, resultName);
      _writeResult(resultName, operation.fields);
    }
    for (final entry in _fragmentNames.entries) {
      _writeFragment(entry.value, entry.key);
    }
    for (final entry in _enums.entries) {
      _writeEnum(entry.value, program.enums[entry.key]!);
    }
    if (_unknownEnums == UnknownEnumPolicy.preserve && _enums.isNotEmpty) {
      _output.writeln();
      _output.writeln(
        r"final _enumName = RegExp(r'^[_A-Za-z][_0-9A-Za-z]*$');",
      );
      _output.writeln('bool _validEnumName(String value) =>');
      _output.writeln("    !value.startsWith('__') &&");
      _output.writeln(
        "    value != 'true' && value != 'false' && value != 'null' &&",
      );
      _output.writeln('    _enumName.hasMatch(value);');
    }
    for (final name in _inputs.keys) {
      _writeInput(
        name,
        program.inputs[name]!,
        oneOf: program.oneOfInputs.contains(name),
      );
    }
    if (_usesScalarEncoder) {
      // Preserve the name of any generated Error class.
      final error = _typeNames.isUsed('Error')
          ? '${_prefix('dart:core')}.Error'
          : 'Error';
      _output.writeln('''
Object? _encodeScalar<_T>(
  _T value,
  Object? Function(_T value) encode,
  String scalar,
  String Function() path, {
  required bool rejectNull,
  void Function(Object?)? validate,
}) {
  final Object? encoded;
  try {
    encoded = encode(value);
    if (encoded != null) validate?.call(encoded);
  } catch (cause, stack) {
    $error.throwWithStackTrace(
      fq.ScalarEncodingException(scalar: scalar, path: path(), cause: cause),
      stack,
    );
  }
  if (encoded == null && rejectNull) {
    throw fq.ScalarEncodingException(scalar: scalar, path: path());
  }
  return encoded;
}''');
    }
    if (_usesListEncoder) {
      _output.writeln('''
List<_R> _encodeList<_T, _R>(
  List<_T> values,
  _R Function(_T item, int index) encode,
) => [for (var i = 0; i < values.length; i++) encode(values[i], i)];''');
    }
    if (_usesInt) {
      _output.writeln();
      _output.writeln('int _checkedInt(Object? value) => switch (value) {');
      _output.writeln('  int n when n >= -2147483648 && n <= 2147483647 => n,');
      // JS and the VM disagree on the runtime type of JSON 1.0 and 1e0.
      _output.writeln(
        '  double n when n >= -2147483648 && n <= 2147483647 && n == n.truncateToDouble() => n.toInt(),',
      );
      _output.writeln(
        "  _ => throw const FormatException('Expected a signed 32-bit GraphQL Int.'),",
      );
      _output.writeln('};');
    }
    if (_usesFloat) {
      _output.writeln();
      _output.writeln(
        'double _checkedFloat(Object? value) => switch (value) {',
      );
      _output.writeln('  num n when n.isFinite => n.toDouble(),');
      _output.writeln(
        "  _ => throw const FormatException('Expected a finite GraphQL Float.'),",
      );
      _output.writeln('};');
    }
    if (_usesRawJson) {
      _output.writeln('''
Map<String, Object?> _freezeMap(Map<String, Object?> data) =>
    Map<String, Object?>.unmodifiable({
      for (final entry in data.entries) entry.key: _freezeJson(entry.value),
    });

Object? _freezeJson(Object? value) => switch (value) {
  Map<String, Object?> map => _freezeMap(map),
  List<Object?> items => List<Object?>.unmodifiable(items.map(_freezeJson)),
  _ => value,
};''');
    }
    if (_usesNullableDecoder) {
      _output.writeln();
      _output.writeln('_T? _decodeNullable<_T>(');
      _output.writeln('  Object? value,');
      _output.writeln('  _T Function(Object? value) decode,');
      _output.writeln(') => value == null ? null : decode(value);');
    }
    if (_usesScalarDecoder) {
      // Only the JSON argument must be an Object. An extension type returned
      // by the codec need not implement Object.
      _output.writeln();
      _output.writeln('_R _decodeScalar<_T extends Object, _R>(');
      _output.writeln('  Object? value,');
      _output.writeln('  _R Function(_T value) decode, {');
      _output.writeln('  void Function(Object?)? validate,');
      _output.writeln('}) {');
      _output.writeln('  validate?.call(value);');
      _output.writeln('  return decode(value! as _T);');
      _output.writeln('}');
    }
    // Each class passes itself as _T. A supertype shared by all models would
    // change the type Dart infers for a list of variants or fragment results.
    _output.writeln();
    _output.writeln('abstract class const _Model<_T extends _Model<_T>>() {');
    _output.writeln('  List<Object?> get _values => const [];');
    _output.writeln();
    _output.writeln('  @override');
    _output.writeln('  bool operator ==(Object other) =>');
    _output.writeln(
      '      other is _T && fq.deepEquals(_values, other._values);',
    );
    _output.writeln();
    _output.writeln('  @override');
    _output.writeln('  int get hashCode => fq.deepHash(_values);');
    _output.writeln('}');
    return '${_header()}$_output';
  }

  StringBuffer _header() {
    final header = StringBuffer()
      ..writeln('// GENERATED CODE - DO NOT MODIFY BY HAND')
      ..writeln('// Generated by Fetch Quest.')
      ..writeln('// @dart=3.14')
      ..writeln('// dart format off');
    // Preserve schema spelling without redundant lint suppressions for
    // documents whose names already follow Dart conventions.
    final ignores = [
      if (_typeNames.spellings.any(_notUpperCamel)) 'camel_case_types',
      if (_nonStandardConstant) 'constant_identifier_names',
      if (_nonStandardMember) 'non_constant_identifier_names',
      if (_imports.isNotEmpty) 'no_leading_underscores_for_library_prefixes',
    ];
    if (ignores.isNotEmpty) {
      header.writeln('// ignore_for_file: ${ignores.join(', ')}');
    }
    header.writeln();
    // Prefixes follow first use. Sort imports independently by URI.
    const runtime = 'package:fetch_quest/fetch_quest.dart';
    final imports = [
      if (program.operations.isNotEmpty) const MapEntry(runtime, 'fq'),
      ..._imports.entries,
    ]..sort((a, b) => _compareImports(a.key, b.key));
    for (final entry in imports) {
      // A prefixed dart:core import suppresses the implicit unprefixed one.
      if (entry.key == 'dart:core') header.writeln("import 'dart:core';");
      header.writeln("import '${entry.key}' as ${entry.value};");
    }
    return header;
  }

  void _writeOperation(
    String name,
    OperationModel operation,
    String resultName,
  ) {
    final names = _memberNames(
      name,
      operation.variables.map((variable) => variable.name),
      reserved: [
        ..._operationMembers,
        resultName,
        ...operation.variables.map((variable) => _namedType(variable.type)),
      ],
    );
    _output.writeln();
    _writeClass(
      name,
      _parameterMembers(operation.variables, names),
      interfaceName: switch (operation.kind) {
        OperationType.query => 'fq.GraphQLQuery<$resultName>',
        OperationType.mutation => 'fq.GraphQLMutation<$resultName>',
        OperationType.subscription => 'fq.Subscription<$resultName>',
      },
    );
    _output.writeln('  @override');
    _writeDocument(operation.document);
    _output.writeln();
    _output.writeln('  @override');
    _output.writeln(
      '  String get operationName => ${_nameLiteral(operation.name)};',
    );
    _output.writeln();
    _output.writeln('  @override');
    _writeSerialization(
      'get variables',
      operation.variables,
      names,
      operation: operation.name,
    );
    _output.writeln();
    _output.writeln('  @override');
    _output.writeln('  $resultName decode(Map<String, Object?> data) =>');
    _output.writeln('      $resultName.fromJson(data);');
    _output.writeln('}');
  }

  void _writeDocument(String document) {
    final lines = document.split('\n');
    _output.write('  String get document =>');
    if (lines.length == 1) {
      _output.write(' ${_literal(document)}');
    } else {
      for (final (index, line) in lines.indexed) {
        final part = index < lines.length - 1 ? '$line\n' : line;
        if (part.isNotEmpty) _output.write('\n      ${_literal(part)}');
      }
    }
    _output.writeln(';');
  }

  final _fragmentNames = Map<List<FieldModel>, String>.identity();
  final _getters = <String, String>{};

  void _nameFragments(FragmentContracts fragments) {
    final definitions = fragments.definitions.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    // All implementations need the same spelling even if just one operation
    // uses a conflicting alias. Reserve those spellings for result classes too.
    final keys = <String>{};
    void collect(List<FieldModel> fields) {
      for (final field in fields) {
        keys.add(field.key);
        if (field.composite) collect(field.children);
      }
    }

    for (final entry in definitions) {
      collect(entry.value);
    }
    final getters = _memberNames(
      '',
      [
        ...keys,
        for (final fields in fragments.interfaces.keys)
          for (final field in fields) field.key,
      ],
      reserved: ['fromJson', 'gqlTypeName', 'rawData', ..._enums.values],
    );
    for (final key in keys) {
      _getters[key] = getters.claim(key);
    }
    _typeNames.reserve(_getters.values);
    for (final entry in definitions) {
      if (entry.value.isNotEmpty) {
        _fragmentNames[entry.value] = _typeNames.claim(
          'Fragment${_capitalized(entry.key)}',
        );
      }
    }
    void nameChildren(List<FieldModel> fields) {
      for (final field in fields) {
        if (!field.composite) continue;
        _fragmentNames[field.children] = _typeNames.claim(
          '${_fragmentNames[fields]}${_capitalized(field.key)}',
        );
        nameChildren(field.children);
      }
    }

    for (final entry in definitions) {
      nameChildren(entry.value);
    }
  }

  Iterable<List<FieldModel>> _interfaces(List<FieldModel> fields) =>
      program.fragments?.interfaces[fields] ?? const [];

  void _writeFragment(String name, List<FieldModel> fields) {
    final parents = _interfaces(fields);
    final overrides = {
      for (final parent in parents)
        for (final field in parent) field.key,
    };
    _output.writeln();
    _output.write('abstract interface class $name()');
    if (parents.isNotEmpty) {
      _output.write(
        ' implements ${parents.map((p) => _fragmentNames[p]).join(', ')}',
      );
    }
    _output.writeln(' {');
    for (final field in fields) {
      final type = _dartType(field.type, _fragmentNames[field.children]);
      if (overrides.contains(field.key)) _output.writeln('  @override');
      _output.writeln('  $type get ${_getters[field.key]};');
    }
    _output.writeln('}');
  }

  void _bindGetters(_Names names, List<FieldModel> fields) {
    for (final parent in _interfaces(fields)) {
      for (final field in parent) {
        final getter = _getters[field.key]!;
        names.bind(field.key, getter);
      }
    }
  }

  void _writeAbstract(String name, FieldModel field, Variants variants) {
    final cases = {
      for (final type in variants.cases.keys)
        type: _typeNames.claim('$name${_capitalized(type)}'),
    };
    final unknown = _typeNames.claim('${name}Unknown');
    final keys = {
      for (final fields in [field.children, ...variants.cases.values])
        for (final part in fields) part.key,
    };
    // A common getter must keep the same spelling in every implementation.
    final names = _memberNames(
      name,
      keys,
      reserved: [
        'fromJson',
        'gqlTypeName',
        'rawData',
        unknown,
        ...cases.values,
        ..._enums.values,
      ],
    );
    _bindGetters(names, field.children);
    for (final fields in variants.cases.values) {
      _bindGetters(names, fields);
    }
    names.claimRemaining();

    final parents = _interfaces(field.children);
    final inherited = {
      for (final parent in parents)
        for (final part in parent) part.key,
    };
    _output.writeln();
    _output.write('sealed class $name');
    if (parents.isNotEmpty) {
      _output.write(
        ' implements ${parents.map((p) => _fragmentNames[p]).join(', ')}',
      );
    }
    _output.writeln(' {');
    _output.writeln('  String get gqlTypeName;');
    for (final part in field.children) {
      if (inherited.contains(part.key)) _output.writeln('  @override');
      _output.writeln('  ${_dartType(part.type)} get ${names[part.key]};');
    }
    _output.writeln();
    _output.writeln('  factory fromJson(Map<String, Object?> data) =>');
    _output.writeln(
      '      switch (fq.ResponseDecoder.typeName(data, ${_nameLiteral(variants.discriminator)})) {',
    );
    for (final entry in cases.entries) {
      _output.writeln(
        '        ${_nameLiteral(entry.key)} => ${entry.value}.fromJson(data),',
      );
    }
    final data = _enums.values.contains('data') ? r'$data' : 'data';
    _output.writeln('        final type => $unknown.fromJson(type, data),');
    _output.writeln('      };');
    _output.writeln('}');
    for (final entry in cases.entries) {
      _writeResult(
        entry.value,
        variants.cases[entry.key]!,
        interfaceName: name,
        concrete: entry.key,
        inherited: parents,
        shared: names,
        overrides: {for (final part in field.children) names[part.key]},
      );
    }
    _output.writeln();
    _writeClass(
      unknown,
      [
        (name: 'gqlTypeName', type: 'String', optional: false),
        (name: 'rawData', type: 'Map<String, Object?>', optional: false),
        for (final part in field.children)
          (name: names[part.key], type: _dartType(part.type), optional: false),
      ],
      interfaceName: name,
      overrides: {
        'gqlTypeName',
        for (final part in field.children) names[part.key],
      },
    );
    _usesRawJson = true;
    _writeDecoder(unknown, field.children, names, data, unknown: true);
    _output.writeln('}');
  }

  void _writeResult(
    String name,
    List<FieldModel> fields, {
    String? interfaceName,
    String? concrete,
    Iterable<List<FieldModel>> inherited = const [],
    _Names? shared,
    Set<String> overrides = const {},
  }) {
    // Abstract variants already share getter spellings. A response alias
    // must not shadow a nested class in the variant's decoder.
    final sharedGetters = shared == null
        ? const <String>{}
        : {for (final field in fields) shared[field.key]};
    final children = {
      for (final field in fields)
        if (field.composite)
          field.key: _typeNames.claim(
            '$name${_capitalized(field.key)}',
            reserved: sharedGetters,
          ),
    };
    final types = {
      for (final field in fields) _namedType(field.type, children[field.key]),
    };
    final names =
        shared ??
        _memberNames(
          name,
          fields.map((field) => field.key),
          reserved: ['fromJson', ...types],
        );
    if (shared == null) {
      _bindGetters(names, fields);
      names.claimRemaining();
    }
    final parents = _interfaces(fields);
    final interfaces = [
      ?interfaceName,
      for (final parent in parents)
        if (!inherited.contains(parent)) _fragmentNames[parent]!,
    ];
    _output.writeln();
    _writeClass(
      name,
      [
        for (final field in fields)
          (
            name: names[field.key],
            type: _dartType(field.type, children[field.key]),
            optional: false,
          ),
      ],
      interfaceName: interfaces.isEmpty ? null : interfaces.join(', '),
      overrides: {
        ...overrides,
        for (final parent in parents)
          for (final field in parent) names[field.key],
      },
    );
    if (concrete != null) {
      _output.writeln('  @override');
      _output.writeln('  String get gqlTypeName => ${_nameLiteral(concrete)};');
      _output.writeln();
    }
    if (fields.isEmpty) {
      _output.writeln('  factory fromJson(Map<String, Object?> data) =>');
      _output.writeln('      const $name();');
    } else {
      final data = types.contains('data') ? r'$data' : 'data';
      _writeDecoder(name, fields, names, data, children: children);
    }
    _output.writeln('}');

    for (final field in fields) {
      final child = children[field.key];
      if (child == null) continue;
      if (field.variants case final variants?) {
        _writeAbstract(child, field, variants);
      } else {
        _writeResult(child, field.children);
      }
    }
  }

  void _writeEnum(String name, List<String> values) {
    final preserve = _unknownEnums == UnknownEnumPolicy.preserve;
    final known = preserve ? _typeNames.claim('${name}Known') : name;
    final unknown = preserve ? _typeNames.claim('${name}Unknown') : null;
    final names = _memberNames(
      name,
      values,
      reserved: [
        ..._enumMembers,
        'index',
        'name',
        if (preserve) ...['isKnown', known, unknown!],
      ],
    );
    for (final value in values) {
      final constant = names.claim(value);
      _nonStandardConstant = _nonStandardConstant || _notLowerCamel(constant);
    }
    _output.writeln();
    if (preserve) {
      _output.writeln('sealed class $name() {');
      _output.writeln('  String get value;');
      _output.writeln('  String toJson();');
      _output.writeln('  bool get isKnown;');
      _output.writeln('  static const values = $known.values;');
      for (final value in values) {
        _output.writeln(
          '  static const ${names[value]} = $known.${names[value]};',
        );
      }
      _enumDecoder(name, values, names, unknown);
      _output.writeln('}');
      _output.writeln();
      _output.writeln(
        'enum $known(@override final String value) implements $name {',
      );
    } else {
      _output.writeln('enum $name(final String value) {');
    }
    for (final value in values) {
      final end = value == values.last ? ';' : ',';
      _output.writeln('  ${names[value]}(${_nameLiteral(value)})$end');
    }
    _output.writeln();
    if (preserve) _output.writeln('  @override');
    _output.writeln('  String toJson() => value;');
    if (preserve) {
      _output.writeln();
      _output.writeln('  @override');
      _output.writeln('  bool get isKnown => true;');
      _output.writeln('}');
      _output.writeln();
      _output.writeln(
        'final class const $unknown._(@override final String value) implements $name {',
      );
      _output.writeln('  @override');
      _output.writeln('  bool get isKnown => false;');
      _output.writeln('  @override');
      _output.writeln('  String toJson() => value;');
      _output.writeln('  @override');
      _output.writeln(
        '  bool operator ==(Object other) => other is $unknown && value == other.value;',
      );
      _output.writeln('  @override');
      _output.writeln('  int get hashCode => value.hashCode;');
    } else {
      _enumDecoder(name, values, names, null);
    }
    _output.writeln('}');
  }

  void _enumDecoder(
    String name,
    List<String> values,
    _Names names,
    String? unknown,
  ) {
    _output.writeln();
    _output.writeln(
      '  static $name fromJson(Object? value) => switch (value) {',
    );
    for (final value in values) {
      _output.writeln('    ${_nameLiteral(value)} => ${names[value]},');
    }
    if (unknown != null) {
      _output.writeln(
        '    String raw when _validEnumName(raw) => $unknown._(raw),',
      );
    }
    _output.writeln(
      "    _ => throw FormatException('Unknown $name value: \$value'),",
    );
    _output.writeln('  };');
  }

  void _writeInput(
    String schemaName,
    List<Parameter> fields, {
    required bool oneOf,
  }) {
    final name = _inputs[schemaName]!;
    final names = _memberNames(
      name,
      fields.map((field) => field.name),
      reserved: [
        ..._inputMembers,
        ...fields.map((field) => _namedType(field.type)),
      ],
    );
    _output.writeln();
    if (oneOf) {
      _writeOneOf(schemaName, fields, names);
      return;
    }
    _writeClass(name, _parameterMembers(fields, names));
    _writeSerialization(_inputSerializer(schemaName), fields, names);
    _output.writeln('}');
  }

  // Materialize the path only on failure. Public toJson calls start with
  // the GraphQL input name, while nested calls inherit their caller's path.
  String _inputSerializer(String schemaName) {
    if (!_encodingTypes.contains(schemaName)) return 'toJson()';
    _output.writeln(
      '  Map<String, Object?> toJson() => _toJson(() => "$schemaName");',
    );
    return r'_toJson(String Function() $path)';
  }

  void _writeOneOf(String schemaName, List<Parameter> fields, _Names names) {
    final name = _inputs[schemaName]!;
    final variants = <String, String>{
      for (final field in fields)
        field.name: _typeNames.claim(
          '$name${_capitalized(field.name)}',
          reserved: _inputMembers,
        ),
    };
    names.reserve(variants.values);
    _output.writeln('sealed class const $name() extends _Model<$name> {');
    final serializer = _inputSerializer(schemaName);
    final bodies = StringBuffer();
    for (final field in fields) {
      final constructor = names.claim(field.name);
      _nonStandardMember = _nonStandardMember || _notLowerCamel(constructor);
      final variant = variants[field.name]!;
      final type = program.inputFieldType(schemaName, field);
      final dart = _dartType(type);
      _output.writeln('  const factory $constructor($dart value) = $variant;');
      final key = _nameLiteral(field.name);
      final encoded = _encode(type, 'value', _inputPath(field.name));
      bodies
        ..writeln()
        ..writeln(
          'final class const $variant(final $dart value) extends $name {',
        )
        ..writeln('  @override')
        ..writeln('  List<Object?> get _values => [$key, value];')
        ..writeln()
        ..writeln('  @override')
        ..writeln('  Map<String, Object?> $serializer => {$key: $encoded};')
        ..writeln('}');
    }
    _output.writeln('  Map<String, Object?> $serializer;');
    _output.writeln('}');
    _output.write(bodies);
  }

  List<_Member> _parameterMembers(List<Parameter> parameters, _Names names) => [
    for (final parameter in parameters)
      (
        name: names.claim(parameter.name),
        type: _dartType(parameter.type),
        optional: _isOptional(parameter),
      ),
  ];

  void _writeClass(
    String name,
    List<_Member> members, {
    String? interfaceName,
    Set<String> overrides = const {},
  }) {
    _output.write('final class const $name(');
    if (members.isNotEmpty) {
      _output.writeln('{');
      for (final member in members) {
        _nonStandardMember = _nonStandardMember || _notLowerCamel(member.name);
        final field = member.optional
            ? 'final fq.Optional<${member.type}> ${member.name} = const fq.Optional.absent()'
            : 'required final ${member.type} ${member.name}';
        final annotation = overrides.contains(member.name) ? '@override ' : '';
        _output.writeln('  $annotation$field,');
      }
      _output.write('}');
    }
    _output.write(') extends _Model<$name>');
    if (interfaceName != null) _output.write(' implements $interfaceName');
    _output.writeln(' {');
    if (members.isNotEmpty) {
      final values = members.map((member) => member.name).join(', ');
      _output.writeln('  @override');
      _output.writeln('  List<Object?> get _values => [$values];');
      _output.writeln();
    }
  }

  void _writeSerialization(
    String declaration,
    List<Parameter> parameters,
    _Names names, {
    String? operation,
  }) {
    if (parameters.isEmpty) {
      _output.writeln('  Map<String, Object?> $declaration => const {};');
      return;
    }
    _output.writeln('  Map<String, Object?> $declaration => {');
    for (final parameter in parameters) {
      final name = names[parameter.name];
      final key = _nameLiteral(parameter.name);
      final path = operation == null
          ? _inputPath(parameter.name)
          : '$operation.\\\$${parameter.name}';
      if (_isOptional(parameter)) {
        final local = name == 'value' ? r'$value' : 'value';
        final pattern = name == 'value'
            ? 'value: final $local'
            : ':final value';
        _output.writeln('    if ($name case fq.Present($pattern))');
        _output.writeln('      $key: ${_encode(parameter.type, local, path)},');
      } else {
        _output.writeln('    $key: ${_encode(parameter.type, name, path)},');
      }
    }
    _output.writeln('  };');
  }

  // Key these checks by GraphQL name. Custom scalars mapped to int or
  // double have their own wire constraints.
  String? _numberCheck(String base) {
    switch (base) {
      case 'Int':
        _usesInt = true;
        return '_checkedInt';
      case 'Float':
        _usesFloat = true;
        return '_checkedFloat';
      default:
        return null;
    }
  }

  String _inputPath(String field) => '\${\$path()}.$field';

  String _encode(TypeNode type, String value, String path, [int depth = 0]) {
    final base = baseType(type);
    final access = type.isNonNull ? '.' : '?.';
    String checked(String call) =>
        type.isNonNull ? call : '$value == null ? null : $call';
    if (_encodingTypes.contains(base)) {
      if (type is ListTypeNode) {
        _usesListEncoder = true;
        final item = _encode(
          type.type,
          'item',
          '$path[\$index$depth]',
          depth + 1,
        );
        return checked('_encodeList($value, (item, index$depth) => $item)');
      }
      if (_scalars[base] case final scalar?) {
        _usesScalarEncoder = true;
        final encode = '${_prefix(scalar.import)}.${scalar.toJsonFunctionName}';
        return checked(
          '_encodeScalar($value, $encode, "$base", () => "$path", '
          'rejectNull: ${type.isNonNull || scalar.rejectNullEncoding}${_validator(scalar)})',
        );
      }
      return '$value${access}_toJson(() => "$path")';
    }

    final check = _numberCheck(base);
    if (check == null &&
        !_inputs.containsKey(base) &&
        !_enums.containsKey(base)) {
      return value;
    }
    if (type is NamedTypeNode && check != null) {
      return checked('$check($value)');
    }
    return switch (type) {
      ListTypeNode(:final type) =>
        '$value${access}map((item) => ${_encode(type, 'item', path)}).toList()',
      NamedTypeNode() when _inputs.containsKey(base) =>
        '$value${access}toJson()',
      NamedTypeNode() => '$value${access}value',
      _ => throw StateError('Unknown GraphQL type'),
    };
  }

  // Named arguments evaluate in source order. Keep the current field in a
  // local variable instead of calling a closure for every successful field.
  // A GraphQL name cannot contain '$', so no getter can shadow this local.
  void _writeDecoder(
    String name,
    List<FieldModel> fields,
    _Names names,
    String data, {
    Map<String, String> children = const {},
    bool unknown = false,
  }) {
    final prefix = unknown ? 'String type, ' : '';
    _output.writeln(
      '  factory fromJson(${prefix}Map<String, Object?> $data) {',
    );
    if (fields.isEmpty) {
      _output.writeln(
        '    return $name(gqlTypeName: type, rawData: _freezeMap($data));',
      );
      _output.writeln('  }');
      return;
    }
    final first = _nameLiteral(fields.first.key);
    final key = fields.length == 1 ? first : r'$key';
    if (unknown) _output.writeln('    final \$raw = _freezeMap($data);');
    if (fields.length > 1) _output.writeln('    var $key = $first;');
    _output.writeln('    try {');
    _output.writeln('      return $name(');
    if (unknown) {
      _output.writeln('        gqlTypeName: type,');
      _output.writeln(r'        rawData: $raw,');
    }
    final scalars = <String>[];
    for (final (index, field) in fields.indexed) {
      final label = _nameLiteral(field.key);
      final readKey = index == 0 ? key : '$key = $label';
      final source = !field.type.isNonNull && !field.conditional
          ? 'fq.ResponseDecoder.requiredField($data, $readKey)'
          : '$data[$readKey]';
      final value = _decode(field.type, source, children[field.key]);
      _output.writeln('        ${names[field.key]}: $value,');
      final type = baseType(field.type);
      if (_scalars.containsKey(type)) scalars.add('$label: "$type"');
    }
    _output.writeln('      );');
    _output.writeln('    } catch (error, stack) {');
    final option = scalars.isEmpty
        ? ''
        : ', scalar: const {${scalars.join(', ')}}[$key]';
    _output.writeln(
      '      fq.ResponseDecoder.fail($data, $key, error, stack$option);',
    );
    _output.writeln('    }');
    _output.writeln('  }');
  }

  String _validator(ScalarMapping scalar) => switch (scalar.wireFormat) {
    null => '',
    ScalarWireFormat.hourMinute =>
      ', validate: ${_prefix('package:fetch_quest/temporal.dart')}.validateTime',
  };

  String _decode(
    TypeNode type,
    String value,
    String? resultName, {
    bool nonNull = false,
  }) {
    final isNonNull = type.isNonNull || nonNull;
    if (type is NamedTypeNode && resultName == null) {
      final base = type.name.value;
      final check = _numberCheck(base);
      if (check != null) {
        if (isNonNull) return '$check($value)';
        _usesNullableDecoder = true;
        return '_decodeNullable($value, $check)';
      }
      final scalar = _scalars[base];
      if (scalar != null && isNonNull) {
        _usesScalarDecoder = true;
        return '_decodeScalar($value, ${_prefix(scalar.import)}.${scalar.fromJsonFunctionName}${_validator(scalar)})';
      }
      if (scalar == null && !_enums.containsKey(base)) {
        final dart = _dartType(type);
        if (dart == 'Object?' || dart == 'Object') {
          _usesRawJson = true;
          return '_freezeJson($value)${type.isNonNull ? '!' : ''}';
        }
        return type.isNonNull ? '$value! as $dart' : '$value as $dart';
      }
    }
    if (!isNonNull) {
      _usesNullableDecoder = true;
      final decode = _decode(type, 'value', resultName, nonNull: true);
      return '_decodeNullable($value, (value) => $decode)';
    }
    if (type is ListTypeNode) {
      final local = _namedType(type, resultName) == 'item' ? r'$item' : 'item';
      final decode = _decode(type.type, local, resultName);
      return 'fq.ResponseDecoder.list($value, ($local) => $decode)';
    }
    return switch (type) {
      NamedTypeNode() when resultName != null =>
        '$resultName.fromJson($value! as Map<String, Object?>)',
      NamedTypeNode(:final name) => '${_enums[name.value]}.fromJson($value)',
      _ => throw StateError('Unknown GraphQL type'),
    };
  }

  String _dartType(TypeNode type, [String? resultName]) {
    final dart = switch (type) {
      ListTypeNode(:final type) => 'List<${_dartType(type, resultName)}>',
      NamedTypeNode() => _namedType(type, resultName),
      _ => throw StateError('Unknown GraphQL type'),
    };
    return type.isNonNull ? dart : '$dart?';
  }

  String _namedType(TypeNode type, [String? resultName]) {
    final base = baseType(type);
    if (_scalars[base] case final scalar?) {
      return '${_prefix(scalar.typeLibrary)}.${scalar.type}';
    }
    return resultName ??
        _enums[base] ??
        _inputs[base] ??
        switch (base) {
          'String' || 'ID' => 'String',
          'Int' => 'int',
          'Float' => 'double',
          'Boolean' => 'bool',
          _ => 'Object',
        };
  }
}

typedef _Member = ({String name, String type, bool optional});

// _Names gives leading underscores a prefix. Public names start with an
// ASCII letter. Dart allows a single uppercase letter as a member name.
bool _startsUppercase(String name) => name.codeUnitAt(0) <= 0x5a; // Z

bool _notUpperCamel(String name) =>
    !_startsUppercase(name) || name.contains('_');

final _wordSeparator = RegExp('_[A-Za-z]');
bool _notLowerCamel(String name) =>
    name.length > 1 &&
    (_startsUppercase(name) ||
        (name.contains('_') && _wordSeparator.hasMatch(name)));

int _compareImports(String left, String right) {
  int section(String uri) => uri.startsWith('dart:')
      ? 0
      : uri.startsWith('package:')
      ? 1
      : 2;
  final order = section(left).compareTo(section(right));
  return order == 0 ? left.compareTo(right) : order;
}

bool _isOptional(Parameter parameter) =>
    !parameter.type.isNonNull || parameter.defaultValue != null;

String _capitalized(String name) => name[0].toUpperCase() + name.substring(1);

// A parsed GraphQL name contains only ASCII letters, digits and underscores.
// Documents still need full string escaping, including Dart interpolation.
String _nameLiteral(String name) => '"$name"';

String _literal(String value) =>
    jsonEncode(value)
        .replaceAll(r'$', r'\$')
        .replaceAll('\u2028', r'\u2028')
        .replaceAll('\u2029', r'\u2029');

_Names _memberNames(
  String owner,
  Iterable<String> originals, {
  required Iterable<String> reserved,
}) => _Names(
  originals: originals,
  reserved: [
    owner,
    'hashCode',
    'noSuchMethod',
    'runtimeType',
    'toString',
    ...reserved,
  ],
);

final class _Names {
  _Names({
    required Iterable<String> originals,
    Iterable<String> reserved = const [],
  }) : _originals = originals.toSet(),
       _used = reserved.toSet();

  final Set<String> _originals;
  final Set<String> _used;
  final _assigned = <String, String>{};

  Iterable<String> get spellings => _assigned.values;

  // Separate GraphQL namespaces can claim the same name more than once.
  // _assigned holds only the latest spelling, while _used keeps all of them.
  bool isUsed(String spelling) => _used.contains(spelling);

  String operator [](String name) => _assigned[name]!;

  void reserve(Iterable<String> names) => _used.addAll(names);

  void bind(String name, String spelling) {
    _assigned[name] = spelling;
    _used.add(spelling);
  }

  void claimRemaining() {
    for (final name in _originals) {
      if (!_assigned.containsKey(name)) claim(name);
    }
  }

  String claim(String name, {Set<String> reserved = const {}}) {
    final base = name.startsWith('_') ? 'gql$name' : name;
    var candidate = base;
    var suffix = 2;
    // Keep Dart's reserved names shared across all generated classes.
    while (_reserved.contains(candidate) ||
        _used.contains(candidate) ||
        reserved.contains(candidate) ||
        (candidate != name && _originals.contains(candidate))) {
      candidate = '$base${suffix++}';
    }
    bind(name, candidate);
    return candidate;
  }
}

const _operationMembers = {'document', 'operationName', 'variables', 'decode'};
const _enumMembers = {'fromJson', 'toJson', 'value', 'values'};
const _inputMembers = {'toJson'};

const _reserved = {
  // Dart keywords and built-in identifiers.
  'abstract', 'as', 'assert', 'async', 'augment', 'await', 'base', 'break',
  'case', 'catch', 'class', 'const', 'continue', 'covariant', 'default',
  'deferred', 'do', 'dynamic', 'else', 'enum', 'export', 'extends',
  'extension', 'external', 'factory', 'false', 'final', 'finally', 'for',
  'Function', 'get', 'hide', 'if', 'implements', 'import', 'in', 'interface',
  'is', 'late', 'library', 'mixin', 'new', 'null', 'of', 'on', 'operator',
  'part', 'required', 'rethrow', 'return', 'sealed', 'set', 'show', 'static',
  'super', 'switch', 'sync', 'this', 'throw', 'true', 'try', 'type', 'typedef',
  'var', 'void', 'when', 'while', 'with', 'yield',
  // Imports and Dart core identifiers referenced by generated code.
  'bool', 'double', 'int', 'num', 'Enum', 'FormatException', 'List', 'Map',
  'Never', 'Null', 'Object', 'String', 'fq', 'override',
};
