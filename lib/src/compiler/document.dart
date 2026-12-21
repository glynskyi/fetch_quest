import 'dart:convert';

import 'package:gql/ast.dart';
import 'package:gql/language.dart';

/// Serializes a validated operation with just its reachable fragments.
/// Use GraphQL-compatible JSON escaping for all strings, including block
/// strings. The parser has already decoded escapes and dedented block strings.
String wireDocument(
  OperationDefinitionNode op,
  Iterable<FragmentDefinitionNode> fragments,
) {
  final variables = op.variableDefinitions
      .map((variable) {
        final value = variable.defaultValue?.value;
        final suffix = value == null ? '' : ' = ${_value(value)}';
        return '\$${variable.variable.name.value}: ${printNode(variable.type)}$suffix';
      })
      .join(', ');
  final out = StringBuffer('${op.type.name} ${op.name!.value}');
  if (variables.isNotEmpty) out.write('($variables)');
  out.write(' ${_selection(op.selectionSet)}');
  for (final fragment in fragments) {
    out.write(
      '\nfragment ${fragment.name.value} on ${fragment.typeCondition.on.name.value} '
      '${_selection(fragment.selectionSet)}',
    );
  }
  return out.toString();
}

String _selection(SelectionSetNode set) =>
    '{ ${set.selections.map(_field).join(' ')} }';

String _field(SelectionNode node) {
  switch (node) {
    case FragmentSpreadNode():
      return '...${node.name.value}';
    case InlineFragmentNode():
      final type = node.typeCondition?.on.name.value;
      return '...${type == null ? '' : ' on $type'} ${_selection(node.selectionSet)}';
    case FieldNode():
      final alias = node.alias;
      final result = StringBuffer();
      if (alias != null) result.write('${alias.value}: ');
      result.write(node.name.value);
      if (node.arguments.isNotEmpty) {
        result.write(
          '(${node.arguments.map((a) => '${a.name.value}: ${_value(a.value)}').join(', ')})',
        );
      }
      if (node.selectionSet case final child?) {
        result.write(' ${_selection(child)}');
      }
      return result.toString();
    default:
      throw StateError('Unknown selection');
  }
}

String _value(ValueNode node) => switch (node) {
  StringValueNode(:final value) => jsonEncode(value),
  ListValueNode(:final values) => '[${values.map(_value).join(', ')}]',
  ObjectValueNode(:final fields) =>
    '{${fields.map((f) => '${f.name.value}: ${_value(f.value)}').join(', ')}}',
  _ => printNode(node),
};
