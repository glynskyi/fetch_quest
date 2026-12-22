import 'dart:convert';

import 'package:gql/ast.dart';
import 'package:gql/language.dart';

/// Prints only the requested operation and its reachable fragment closure.
/// Key by selection identity because distinct scopes can contain identical ASTs.
final class WireDocument {
  final _abstractSelections = Set<SelectionSetNode>.identity();
  final _aliases = <String>{};

  void alias(String name) => _aliases.add(name);

  // A user could alias a different field to __typename. Pick a wire key that
  // is unambiguous throughout this operation and its shared fragments.
  late final String discriminator = _chooseKey();
  String _chooseKey() {
    var name = '__typename';
    for (var index = 0; _aliases.contains(name); index++) {
      name = '_fqType$index';
    }
    return name;
  }

  void selectType(SelectionSetNode set) => _abstractSelections.add(set);

  String print(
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

  String _selection(SelectionSetNode set) {
    final selectType =
        _abstractSelections.contains(set) &&
        !set.selections.whereType<FieldNode>().any(
          (f) =>
              f.name.value == '__typename' &&
              f.alias == null &&
              f.directives.isEmpty &&
              discriminator == '__typename',
        );
    final fields = [
      if (selectType)
        discriminator == '__typename'
            ? '__typename'
            : '$discriminator: __typename',
      ...set.selections.map(_field),
    ];
    return '{ ${fields.join(' ')} }';
  }

  String _field(SelectionNode node) {
    switch (node) {
      case FragmentSpreadNode():
        return '...${node.name.value}${_directives(node.directives)}';
      case InlineFragmentNode():
        final type = node.typeCondition?.on.name.value;
        return '...${type == null ? '' : ' on $type'}${_directives(node.directives)} ${_selection(node.selectionSet)}';
      case FieldNode():
        final alias = node.alias;
        final result = StringBuffer();
        if (alias != null) result.write('${alias.value}: ');
        result.write(node.name.value);
        result.write(_arguments(node.arguments));
        result.write(_directives(node.directives));
        if (node.selectionSet case final child?) {
          result.write(' ${_selection(child)}');
        }
        return result.toString();
      default:
        throw StateError('Unknown selection');
    }
  }
}

String _directives(List<DirectiveNode> directives) =>
    directives.map((d) => ' @${d.name.value}${_arguments(d.arguments)}').join();

String _arguments(List<ArgumentNode> args) => args.isEmpty
    ? ''
    : '(${args.map((a) => '${a.name.value}: ${_value(a.value)}').join(', ')})';

// The parser has already decoded escapes and dedented block strings.
String _value(ValueNode node) => switch (node) {
  StringValueNode(:final value) => jsonEncode(value),
  ListValueNode(:final values) => '[${values.map(_value).join(', ')}]',
  ObjectValueNode(:final fields) =>
    '{${fields.map((f) => '${f.name.value}: ${_value(f.value)}').join(', ')}}',
  _ => printNode(node),
};
