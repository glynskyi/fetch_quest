import 'package:gql/ast.dart';
import 'package:gql/language.dart';

import '../validation_failure.dart';
import 'diagnostics.dart';
import 'model.dart';
import 'schema.dart';

String _sdlName(DirectiveLocation location) => switch (location) {
  DirectiveLocation.enumDefinition => 'ENUM',
  _ =>
    location.name
        .replaceAllMapped(RegExp('[A-Z]'), (match) => '_${match[0]}')
        .toUpperCase(),
};

Never _invalid(
  String message,
  NameNode at,
  String? defaultPath, {
  ValueNode? value,
}) => fail(
  message,
  span: value?.span,
  at: at,
  code: defaultPath == null
      ? ValidationCode.graphqlValidation
      : ValidationCode.invalidDefault,
  owner: defaultPath,
);

/// Checks arguments and input object fields with GraphQL's input coercion
/// rules. A location default relaxes only the outermost variable constraint.
final class Values {
  Values(this.schema, this.variables) : _schemaConstants = false;

  Values.schema(this.schema) : variables = const {}, _schemaConstants = true;
  final bool _schemaConstants;

  final Schema schema;
  final Map<String, VariableDefinitionNode> variables;
  final used = <String>{};

  void directives(List<DirectiveNode> directives, DirectiveLocation location) {
    if (directives.isEmpty) return;
    final seen = <String>{};
    for (final directive in directives) {
      final name = directive.name.value;
      // Servers can declare these, but the client reads a single response.
      if (!_schemaConstants && (name == 'defer' || name == 'stream')) {
        fail(
          'Incremental delivery with @$name is unsupported.',
          at: directive.name,
        );
      }
      final rules = schema.directives[name];
      if (rules == null) {
        fail(
          'Unknown directive @$name. Declare it in the schema.',
          at: directive.name,
        );
      }
      if (!rules.locations.contains(location)) {
        fail(
          'Invalid location ${_sdlName(location)} for @$name, '
          'expected ${rules.locations.map(_sdlName).join(' | ')}.',
          at: directive.name,
        );
      }
      if (!seen.add(name) && !rules.repeatable) {
        fail('Duplicate directive @$name.', at: directive.name);
      }
      arguments(
        rules.arguments,
        directive.arguments.map((a) => (name: a.name, value: a.value)),
        directive.name,
      );
    }
  }

  void arguments(
    InputDefinitions definitions,
    Iterable<({NameNode name, ValueNode value})> values,
    NameNode at, {
    String? defaultPath,
  }) {
    final seen = <String>{};
    for (final (:name, :value) in values) {
      final def = definitions.byName[name.value];
      if (def == null) {
        _invalid(
          'Unknown argument or input field "${name.value}" on ${at.value}.',
          name,
          defaultPath,
        );
      }
      final path = defaultPath == null ? null : '$defaultPath.${name.value}';
      if (!seen.add(name.value)) {
        _invalid(
          'Duplicate argument or input field "${name.value}".',
          name,
          path,
        );
      }
      check(
        value,
        def.type,
        name,
        hasDefault: def.defaultValue != null,
        defaultPath: path,
      );
    }
    if (seen.length == definitions.byName.length) return;
    for (final name in definitions.requiredNames) {
      if (!seen.contains(name)) {
        _invalid(
          'Missing required argument or input field "$name" on ${at.value}.',
          at,
          defaultPath == null ? null : '$defaultPath.$name',
        );
      }
    }
  }

  void check(
    ValueNode value,
    TypeNode expected,
    NameNode at, {
    bool hasDefault = false,
    String? defaultPath,
  }) {
    if (value is VariableNode) {
      final name = value.name.value;
      final variable = variables[name];
      if (variable == null) {
        fail('Undefined variable "\$$name".', at: value.name);
      }
      final defaultValue = variable.defaultValue?.value;
      if (!_compatible(
        variable.type,
        expected,
        allowNullable:
            hasDefault ||
            (defaultValue != null && defaultValue is! NullValueNode),
      )) {
        fail(
          'Variable "\$$name" of type ${printNode(variable.type)} '
          'cannot be used where ${printNode(expected)} is expected.',
          at: value.name,
        );
      }
      used.add(name);
      return;
    }
    if (value is NullValueNode) {
      if (expected.isNonNull) {
        if (defaultPath != null &&
            schema.enums.containsKey(baseType(expected))) {
          fail(
            'Invalid default for $defaultPath. Expected ${printNode(expected)}, got null.',
            span: value.span,
            at: at,
            code: ValidationCode.invalidEnumDefault,
            owner: defaultPath,
          );
        }
        _invalid(
          'Expected ${printNode(expected)} for ${at.value}, got null.',
          at,
          defaultPath,
          value: value,
        );
      }
      return;
    }
    if (expected is ListTypeNode) {
      // GraphQL also coerces a single literal into a one-item list.
      if (value is ListValueNode) {
        for (final (index, item) in value.values.indexed) {
          check(
            item,
            expected.type,
            at,
            defaultPath: defaultPath == null ? null : '$defaultPath[$index]',
          );
        }
      } else {
        check(value, expected.type, at, defaultPath: defaultPath);
      }
      return;
    }
    final name = baseType(expected);
    if (schema.inputs[name] case final fields?) {
      if (value is! ObjectValueNode) {
        _invalid('Expected input object $name.', at, defaultPath, value: value);
      }
      if (schema.oneOfInputs.contains(name)) {
        if (value.fields.length != 1) {
          _invalid(
            'OneOf input "$name" requires exactly one field, '
            'got ${value.fields.length}.',
            at,
            defaultPath,
            value: value,
          );
        }
        final field = value.fields.single;
        final key = '$name.${field.name.value}';
        if (field.value is NullValueNode) {
          _invalid(
            'OneOf field "$key" must be non-null.',
            field.name,
            defaultPath != null && fields.byName.containsKey(field.name.value)
                ? '$defaultPath.${field.name.value}'
                : defaultPath,
            value: field.value,
          );
        }
        // A variable default cannot make a nullable variable safe here.
        // Only a direct member is constrained, never a nullable list item.
        if (field.value case VariableNode(name: final variable)) {
          if (variables[variable.value]?.type.isNonNull == false) {
            fail(
              'Variable "\$${variable.value}" for OneOf field "$key" '
              'must have a non-null type.',
              at: variable,
            );
          }
        }
      }
      arguments(
        fields,
        value.fields.map((f) => (name: f.name, value: f.value)),
        at,
        defaultPath: defaultPath,
      );
      return;
    }
    // SDL is parsed in constant mode. A server-defined scalar may accept
    // an object there, for example a federation import alias.
    if (_schemaConstants && schema.isCustomScalar(name)) {
      _checkScalarConstant(value, defaultPath);
      return;
    }
    final valid = switch (name) {
      'Int' => value is IntValueNode && _validInt(value.value),
      'ID' => value is IntValueNode || value is StringValueNode,
      'Boolean' => value is BooleanValueNode,
      'String' => value is StringValueNode,
      'Float' => switch (value) {
        IntValueNode(:final value) || FloatValueNode(:final value) =>
          double.tryParse(value)?.isFinite ?? false,
        _ => false,
      },
      _ when schema.enums.containsKey(name) =>
        value is EnumValueNode &&
            schema.enums[name]!.contains(value.name.value),
      // Require variables for structured scalar inputs in operations so
      // nested variable references are never silently skipped.
      _ => value is! ObjectValueNode && value is! ListValueNode,
    };
    if (!valid) {
      if (schema.enums[name] case final members? when defaultPath != null) {
        // Only repeat a quoted value if it is a member of this enum. Other
        // strings can be large or contain sensitive data from a snapshot.
        final hint = switch (value) {
          StringValueNode(value: final text) when members.contains(text) =>
            '"$text" is a string. Use $text without quotes.',
          _ => 'Use an unquoted member of $name, for example ${members.first}.',
        };
        fail(
          'Invalid default for $defaultPath. Expected enum ${printNode(expected)}. $hint',
          span: value.span,
          at: at,
          code: ValidationCode.invalidEnumDefault,
          owner: defaultPath,
        );
      }
      _invalid(
        'Invalid value for ${at.value}, expected ${printNode(expected)}.',
        at,
        defaultPath,
        value: value,
      );
    }
  }

  void _checkScalarConstant(ValueNode value, String? defaultPath) {
    switch (value) {
      case ObjectValueNode(:final fields):
        final seen = <String>{};
        for (final field in fields) {
          if (!seen.add(field.name.value)) {
            _invalid(
              'Duplicate input field "${field.name.value}".',
              field.name,
              defaultPath,
            );
          }
          _checkScalarConstant(field.value, defaultPath);
        }
      case ListValueNode(:final values):
        for (final item in values) {
          _checkScalarConstant(item, defaultPath);
        }
    }
  }

  bool _validInt(String value) {
    final n = int.tryParse(value);
    return n != null && n >= -2147483648 && n <= 2147483647;
  }

  bool _compatible(
    TypeNode actual,
    TypeNode expected, {
    bool allowNullable = false,
  }) {
    if (expected.isNonNull && !actual.isNonNull && !allowNullable) return false;
    return switch ((actual, expected)) {
      (ListTypeNode(type: final a), ListTypeNode(type: final b)) => _compatible(
        a,
        b,
      ),
      (NamedTypeNode(name: final a), NamedTypeNode(name: final b)) =>
        a.value == b.value,
      _ => false,
    };
  }
}
