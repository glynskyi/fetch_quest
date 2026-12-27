import 'package:gql/ast.dart';
import 'package:gql/language.dart';

import 'diagnostics.dart';
import 'model.dart';
import 'schema.dart';

/// Checks arguments and input object fields with GraphQL's input coercion
/// rules. A location default relaxes only the outermost variable constraint.
final class Values {
  Values(this.schema, [this.variables = const {}]);

  final Schema schema;
  final Map<String, VariableDefinitionNode> variables;
  final used = <String>{};

  void arguments(
    InputDefinitions definitions,
    Iterable<({NameNode name, ValueNode value})> values,
    NameNode at, {
    String? defaultPath,
  }) {
    final seen = <String>{};
    for (final (:name, :value) in values) {
      if (!seen.add(name.value)) {
        fail('Duplicate argument or input field "${name.value}".', at: name);
      }
      final def = definitions.byName[name.value];
      if (def == null) {
        fail(
          'Unknown argument or input field "${name.value}" on ${at.value}.',
          at: name,
        );
      }
      check(
        value,
        def.type,
        name,
        hasDefault: def.defaultValue != null,
        defaultPath: defaultPath == null ? null : '$defaultPath.${name.value}',
      );
    }
    if (seen.length == definitions.byName.length) return;
    for (final name in definitions.requiredNames) {
      if (!seen.contains(name)) {
        fail(
          'Missing required argument or input field "$name" on ${at.value}.',
          at: at,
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
          );
        }
        fail(
          'Expected ${printNode(expected)} for ${at.value}, got null.',
          at: at,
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
        fail('Expected input object $name.', at: at);
      }
      if (schema.oneOfInputs.contains(name)) {
        if (value.fields.length != 1) {
          fail(
            'OneOf input "$name" requires exactly one field, '
            'got ${value.fields.length}.',
            span: value.span,
            at: at,
          );
        }
        final field = value.fields.single;
        final key = '$name.${field.name.value}';
        if (field.value is NullValueNode) {
          fail('OneOf field "$key" must be non-null.', at: field.name);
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
      // Custom scalar coercion is server-defined. Require a variable for
      // structured values so nested variable references are never skipped.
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
        );
      }
      fail(
        'Invalid value for ${at.value}, expected ${printNode(expected)}.',
        at: at,
      );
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
