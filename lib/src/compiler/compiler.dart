import 'package:gql/ast.dart';

import 'diagnostics.dart';
import 'document.dart';
import 'model.dart';
import 'schema.dart';
import 'values.dart';

Program compile(
  String sdl,
  String schemaName,
  Map<String, String> documents, {
  bool includeDocuments = true,
}) {
  final schema = Schema(parseSource(sdl, schemaName));
  final defaults = Values(schema);
  for (final field in schema.defaults) {
    defaults.check(field.defaultValue!, field.type, field.name);
  }

  final operations = <OperationDefinitionNode>[];
  final fragments = <FragmentDefinitionNode>[];
  for (final path in documents.keys.toList()..sort()) {
    for (final node in parseSource(documents[path]!, path).definitions) {
      switch (node) {
        case OperationDefinitionNode():
          if (node.name == null) {
            fail('Expected a named operation.', path: path);
          }
          operations.add(node);
        case FragmentDefinitionNode():
          _noDirectives(node.directives);
          fragments.add(node);
        default:
          fail('Expected an operation or fragment definition.', path: path);
      }
    }
  }
  if (operations.isEmpty) fail('Expected at least one named operation.');
  final named = indexByName(operations, (op) => op.name!, 'operation');
  final fragmentMap = indexByName(fragments, (f) => f.name, 'fragment');
  final reachable = _Reachable(schema);
  final usedFragments = <String>{};
  final results = <OperationModel>[];
  for (final op in named.values) {
    final compiler = _OperationCompiler(schema, fragmentMap, reachable);
    results.add(compiler.build(op, includeDocuments));
    usedFragments.addAll(compiler.fragments.keys);
  }
  for (final fragment in fragments) {
    if (!usedFragments.contains(fragment.name.value)) {
      fail('Unused fragment "${fragment.name.value}".', at: fragment.name);
    }
  }
  return Program(results, reachable.enums, reachable.inputs);
}

void _noDirectives(List<DirectiveNode> directives) {
  if (directives.isNotEmpty) {
    final name = directives.first.name;
    fail('Executable directive @${name.value} is unsupported.', at: name);
  }
}

/// Select only input definitions and enum types needed by these operations.
final class _Reachable {
  _Reachable(this.schema);
  final Schema schema;
  final enums = <String, List<String>>{};
  final inputs = <String, List<Parameter>>{};

  void add(TypeNode type) {
    final name = baseType(type);
    if (schema.enums[name] case final values?) enums[name] = values;
    final fields = schema.inputs[name];
    if (fields == null || inputs.containsKey(name)) return;
    inputs[name] = [
      for (final field in fields.values)
        (
          name: field.name.value,
          type: field.type,
          hasDefault: field.defaultValue != null,
        ),
    ];
    for (final field in fields.values) {
      add(field.type);
    }
  }
}

final class _OperationCompiler {
  _OperationCompiler(this.schema, this.allFragments, this.reachable);

  final Schema schema;
  final Map<String, FragmentDefinitionNode> allFragments;
  final _Reachable reachable;
  final fragments = <String, FragmentDefinitionNode>{};
  final _visiting = <String>{};
  late final Values values;
  int _selectionCount = 0;

  OperationModel build(OperationDefinitionNode op, bool includeDocument) {
    if (op.type == OperationType.subscription) {
      fail('Subscriptions are unsupported.', at: op.name);
    }
    final root = schema.roots[op.type];
    if (root == null) fail('Missing ${op.type.name} root.', at: op.name);
    _noDirectives(op.directives);
    final variables = indexByName(
      op.variableDefinitions,
      (v) => v.variable.name,
      'variable',
    );
    values = Values(schema, variables);
    final parameters = <Parameter>[];
    for (final entry in variables.entries) {
      final variable = entry.value;
      _noDirectives(variable.directives);
      schema.checkInput(variable.type, variable.variable.name);
      reachable.add(variable.type);
      final defaultValue = variable.defaultValue?.value;
      if (defaultValue != null) {
        values.check(defaultValue, variable.type, variable.variable.name);
      }
      parameters.add((
        name: entry.key,
        type: variable.type,
        hasDefault: defaultValue != null,
      ));
    }
    _dependencies(op.selectionSet, 0);
    final fields = _fields(root, [op.selectionSet], 0);
    for (final entry in variables.entries) {
      if (!values.used.contains(entry.key)) {
        fail(
          'Unused variable "\$${entry.key}".',
          at: entry.value.variable.name,
        );
      }
    }
    return OperationModel(
      op.name!.value,
      includeDocument ? wireDocument(op, fragments.values) : '',
      parameters,
      fields,
    );
  }

  // Check cycles independently from response-key grouping. A spread below a
  // field can still recurse into an ancestor fragment.
  void _dependencies(SelectionSetNode set, int depth) {
    if (depth > 128) fail('Selection or fragment nesting exceeds 128.');
    if (set.selections.isEmpty) fail('Empty selection set.');
    for (final node in set.selections) {
      switch (node) {
        case FieldNode():
          _noDirectives(node.directives);
          if (node.selectionSet case final child?) {
            _dependencies(child, depth + 1);
          }
        case InlineFragmentNode():
          _noDirectives(node.directives);
          _dependencies(node.selectionSet, depth + 1);
        case FragmentSpreadNode():
          _noDirectives(node.directives);
          final name = node.name.value;
          final fragment = allFragments[name];
          if (fragment == null) {
            fail('Unknown fragment "$name".', at: node.name);
          }
          if (_visiting.contains(name)) {
            fail(
              'Fragment cycle: ${_visiting.join(' -> ')} -> $name.',
              at: node.name,
            );
          }
          if (fragments.containsKey(name)) continue;
          fragments[name] = fragment;
          _visiting.add(name);
          _dependencies(fragment.selectionSet, depth + 1);
          _visiting.remove(name);
      }
    }
  }

  List<FieldModel> _fields(
    String parent,
    List<SelectionSetNode> sets,
    int depth,
  ) {
    if (depth > 128) fail('Selection nesting exceeds 128.');
    final grouped = <String, List<FieldNode>>{};
    final expanded = <String>{};
    void collect(SelectionSetNode set, int level) {
      if (level > 128) fail('Fragment nesting exceeds 128.');
      for (final node in set.selections) {
        if (++_selectionCount > 100000) {
          fail('Operation exceeds 100000 expanded selections.');
        }
        switch (node) {
          case FieldNode():
            final key = (node.alias ?? node.name).value;
            (grouped[key] ??= []).add(node);
          case FragmentSpreadNode():
            if (!expanded.add(node.name.value)) continue;
            final fragment = fragments[node.name.value]!;
            _checkCondition(parent, fragment.typeCondition);
            collect(fragment.selectionSet, level + 1);
          case InlineFragmentNode():
            _checkCondition(parent, node.typeCondition);
            collect(node.selectionSet, level + 1);
        }
      }
    }

    for (final set in sets) {
      collect(set, 0);
    }
    return [
      for (final entry in grouped.entries)
        _field(parent, entry.key, entry.value, depth),
    ];
  }

  void _checkCondition(String parent, TypeConditionNode? condition) {
    final type = condition?.on.name;
    if (type != null && type.value != parent) {
      fail(
        'Cannot spread fragment on "${type.value}" in "$parent". '
        'Only matching object types are supported.',
        at: type,
      );
    }
  }

  FieldModel _field(
    String parent,
    String key,
    List<FieldNode> occurrences,
    int depth,
  ) {
    final first = occurrences.first;
    final name = first.name.value;
    final definition = name == '__typename'
        ? const FieldDefinitionNode(
            name: NameNode(value: '__typename'),
            type: NamedTypeNode(
              name: NameNode(value: 'String'),
              isNonNull: true,
            ),
          )
        : schema.fields[parent]?[name];
    if (definition == null) {
      fail('Unknown field "$parent.$name".', at: first.name);
    }
    final type = baseType(definition.type);
    if (schema.types[type] is InterfaceTypeDefinitionNode ||
        schema.types[type] is UnionTypeDefinitionNode) {
      fail('Abstract type "$type" is unsupported.', at: first.name);
    }
    final composite = schema.fields.containsKey(type);
    final children = <SelectionSetNode>[];
    for (final field in occurrences) {
      if (!identical(field, first) &&
          (field.name.value != name || !_sameArguments(first, field))) {
        fail(
          'Conflicting fields for response key "$key". Use distinct aliases.',
          at: field.name,
        );
      }
      values.arguments(
        definition.args,
        field.arguments.map((a) => (name: a.name, value: a.value)),
        field.name,
      );
      if (composite && field.selectionSet == null) {
        fail('Field "$parent.$name" requires a selection set.', at: field.name);
      }
      if (!composite && field.selectionSet != null) {
        fail(
          'Leaf field "$parent.$name" cannot have a selection set.',
          at: field.name,
        );
      }
      if (field.selectionSet case final child?) children.add(child);
    }
    reachable.add(definition.type);
    return FieldModel(
      key,
      definition.type,
      composite ? _fields(type, children, depth + 1) : const [],
    );
  }

  bool _sameArguments(FieldNode a, FieldNode b) {
    if (a.arguments.length != b.arguments.length) return false;
    final arguments = {
      for (final arg in a.arguments) arg.name.value: arg.value,
    };
    return b.arguments.every(
      (arg) => _sameValue(arguments[arg.name.value], arg.value),
    );
  }

  // GraphQL input objects are unordered, including objects inside lists.
  // List element order and variable identity still affect field merging.
  bool _sameValue(ValueNode? left, ValueNode right) {
    if (left is ObjectValueNode && right is ObjectValueNode) {
      if (left.fields.length != right.fields.length) return false;
      final fields = {
        for (final field in left.fields) field.name.value: field.value,
      };
      return right.fields.every(
        (field) => _sameValue(fields[field.name.value], field.value),
      );
    }
    if (left is ListValueNode && right is ListValueNode) {
      if (left.values.length != right.values.length) return false;
      for (final (index, item) in left.values.indexed) {
        if (!_sameValue(item, right.values[index])) return false;
      }
      return true;
    }
    if (left is StringValueNode && right is StringValueNode) {
      return left.value == right.value;
    }
    return left == right;
  }
}
