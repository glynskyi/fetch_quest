import 'dart:convert';

import 'package:gql/ast.dart';
import 'package:gql/language.dart';

/// Prints only the requested operation and its reachable fragment closure.
/// Key by selection identity because distinct scopes can contain identical ASTs.
final class WireDocument {
  final _abstractSelections = Set<SelectionSetNode>.identity();
  final _aliases = <String>{};

  void alias(String name) => _aliases.add(name);

  // A user can alias another field to __typename or select it conditionally.
  // Pick an unambiguous key across the operation and its shared fragments.
  late final String discriminator = _chooseKey();
  String _chooseKey() {
    var name = '__typename';
    for (var index = 0; _aliases.contains(name); index++) {
      name = '_fqType$index';
    }
    return name;
  }

  void selectType(SelectionSetNode set) => _abstractSelections.add(set);

  bool selectsTypeName(SelectionSetNode set) =>
      _abstractSelections.contains(set) && discriminator == '__typename';

  // Keep the original AST intact for response models and fragment contracts.
  // The merge checker and printer must see exactly the same extra selections.
  final _extra = Map<SelectionSetNode, Set<SelectionNode>>.identity();

  void add(SelectionSetNode set, SelectionNode node) =>
      (_extra[set] ??= {}).add(node);

  List<SelectionNode> selections(SelectionSetNode set) {
    final extra = _extra[set];
    return extra == null ? set.selections : [...extra, ...set.selections];
  }

  String print(
    OperationDefinitionNode op,
    Iterable<FragmentDefinitionNode> fragments,
  ) {
    final variables = op.variableDefinitions
        .map((variable) {
          final value = variable.defaultValue?.value;
          final suffix = value == null ? '' : ' = ${printValue(value)}';
          return '\$${variable.variable.name.value}: ${printNode(variable.type)}'
              '$suffix${_directives(variable.directives)}';
        })
        .join(', ');
    final out = StringBuffer('${op.type.name} ${op.name!.value}');
    if (variables.isNotEmpty) out.write('($variables)');
    out.write(_directives(op.directives));
    _selection(out, op.selectionSet);
    for (final fragment in fragments) {
      out.write(
        '\nfragment ${fragment.name.value} on ${fragment.typeCondition.on.name.value}'
        '${_directives(fragment.directives)}',
      );
      _selection(out, fragment.selectionSet);
    }
    return out.toString();
  }

  void _selection(StringBuffer out, SelectionSetNode set) {
    final selectType =
        _abstractSelections.contains(set) &&
        !set.selections.whereType<FieldNode>().any(
          (f) =>
              f.name.value == '__typename' &&
              f.alias == null &&
              f.directives.isEmpty &&
              discriminator == '__typename',
        );
    out.write(' { ');
    if (selectType) {
      if (discriminator != '__typename') out.write('$discriminator: ');
      out.write('__typename ');
    }
    for (final node in selections(set)) {
      switch (node) {
        case FragmentSpreadNode():
          out.write('...${node.name.value}');
          out.write(_directives(node.directives));
        case InlineFragmentNode():
          out.write('...');
          if (node.typeCondition case final type?) {
            out.write(' on ${type.on.name.value}');
          }
          out.write(_directives(node.directives));
          _selection(out, node.selectionSet);
        case FieldNode():
          if (node.alias case final alias?) out.write('${alias.value}: ');
          out.write(node.name.value);
          if (node.arguments.isNotEmpty) out.write(_arguments(node.arguments));
          out.write(_directives(node.directives));
          if (node.selectionSet case final child?) _selection(out, child);
        default:
          throw StateError('Unknown selection');
      }
      out.write(' ');
    }
    out.write('}');
  }
}

String _directives(List<DirectiveNode> directives) => [
  for (final directive in directives)
    ' @${directive.name.value}${_arguments(directive.arguments)}',
].join();

String _arguments(List<ArgumentNode> args) => args.isEmpty
    ? ''
    : '(${args.map((a) => '${a.name.value}: ${printValue(a.value)}').join(', ')})';

/// Formats an operation argument or schema default.
/// The parser has already decoded escapes and dedented block strings.
String printValue(ValueNode node) => switch (node) {
  StringValueNode(:final value) => jsonEncode(value),
  ListValueNode(:final values) => '[${values.map(printValue).join(', ')}]',
  ObjectValueNode(:final fields) =>
    '{${fields.map((f) => '${f.name.value}: ${printValue(f.value)}').join(', ')}}',
  _ => printNode(node),
};
