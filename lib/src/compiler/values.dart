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
    Iterable<InputValueDefinitionNode> definitions,
    Iterable<({NameNode name, ValueNode value})> values,
    NameNode at,
  ) {
    final remaining = {for (final def in definitions) def.name.value: def};
    final seen = <String>{};
    for (final (:name, :value) in values) {
      if (!seen.add(name.value)) {
        fail('Duplicate argument or input field "${name.value}".', at: name);
      }
      final def = remaining.remove(name.value);
      if (def == null) {
        fail(
          'Unknown argument or input field "${name.value}" on ${at.value}.',
          at: name,
        );
      }
      check(value, def.type, name, hasDefault: def.defaultValue != null);
    }
    for (final def in remaining.values) {
      if (def.type.isNonNull && def.defaultValue == null) {
        fail(
          'Missing required argument or input field "${def.name.value}" on ${at.value}.',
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
        for (final item in value.values) {
          check(item, expected.type, at);
        }
      } else {
        check(value, expected.type, at);
      }
      return;
    }
    final name = baseType(expected);
    if (schema.inputs[name] case final fields?) {
      if (value is! ObjectValueNode) {
        fail('Expected input object $name.', at: at);
      }
      arguments(
        fields.values,
        value.fields.map((f) => (name: f.name, value: f.value)),
        at,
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
