import 'package:gql/ast.dart';

import 'diagnostics.dart';
import 'model.dart';

const _builtins = {'String', 'ID', 'Int', 'Float', 'Boolean'};

final class Schema {
  Schema(DocumentNode document) {
    SchemaDefinitionNode? definition;
    for (final node in document.definitions) {
      switch (node) {
        case SchemaDefinitionNode():
          if (definition != null) fail('Duplicate schema definition.');
          definition = node;
          for (final entry in node.operationTypes) {
            if (roots.containsKey(entry.operation)) {
              fail(
                'Duplicate ${entry.operation.name} root.',
                at: entry.type.name,
              );
            }
            roots[entry.operation] = entry.type.name.value;
          }
        case TypeDefinitionNode(:final name):
          if (types.containsKey(name.value)) {
            fail('Duplicate type "${name.value}".', at: name);
          }
          if (_builtins.contains(name.value) &&
              node is! ScalarTypeDefinitionNode) {
            fail('Cannot redefine built-in scalar "${name.value}".', at: name);
          }
          types[name.value] = node;
        case DirectiveDefinitionNode():
          // SDL metadata is not used to compute response shapes.
          continue;
        case TypeSystemExtensionNode():
          fail('Schema extensions are unsupported. Supply merged SDL.');
        default:
          fail('Expected type definitions in the schema.');
      }
    }
    if (definition == null) {
      roots[OperationType.query] = 'Query';
      if (types.containsKey('Mutation')) {
        roots[OperationType.mutation] = 'Mutation';
      }
      if (types.containsKey('Subscription')) {
        roots[OperationType.subscription] = 'Subscription';
      }
    }
    if (!roots.containsKey(OperationType.query)) fail('Missing query root.');
    for (final entry in roots.entries) {
      if (types[entry.value] is! ObjectTypeDefinitionNode) {
        fail(
          'Expected object type "${entry.value}" for the ${entry.key.name} root.',
        );
      }
    }
    for (final node in types.values) {
      _index(node);
    }
    final checked = <String>{};
    for (final name in inputs.keys) {
      _checkRequiredCycle(name, {}, checked);
    }
  }

  final roots = <OperationType, String>{};
  final types = <String, TypeDefinitionNode>{};
  final fields = <String, Map<String, FieldDefinitionNode>>{};
  final inputs = <String, Map<String, InputValueDefinitionNode>>{};
  final enums = <String, List<String>>{};
  final defaults = <InputValueDefinitionNode>[];

  bool isScalar(String name) =>
      _builtins.contains(name) || types[name] is ScalarTypeDefinitionNode;

  void checkInput(TypeNode type, NameNode at) {
    final name = baseType(type);
    final definition = types[name];
    if (!isScalar(name) &&
        definition is! EnumTypeDefinitionNode &&
        definition is! InputObjectTypeDefinitionNode) {
      fail('Unknown or invalid input type "$name".', at: at);
    }
  }

  Map<String, InputValueDefinitionNode> _parameters(
    List<InputValueDefinitionNode> parameters,
    String context,
  ) {
    for (final parameter in parameters) {
      checkInput(parameter.type, parameter.name);
      if (parameter.defaultValue != null) defaults.add(parameter);
    }
    return indexByName(parameters, (p) => p.name, 'input in $context');
  }

  void _index(TypeDefinitionNode node) {
    final name = node.name.value;
    switch (node) {
      case ObjectTypeDefinitionNode(:final fields, :final interfaces) ||
          InterfaceTypeDefinitionNode(:final fields, :final interfaces):
        for (final interface in interfaces) {
          if (types[interface.name.value] is! InterfaceTypeDefinitionNode) {
            fail(
              'Unknown or invalid interface "${interface.name.value}" on $name.',
              at: interface.name,
            );
          }
        }
        if (fields.isEmpty) fail('Type "$name" has no fields.', at: node.name);
        this.fields[name] = indexByName(
          fields,
          (f) => f.name,
          'field on $name',
        );
        for (final field in fields) {
          final type = baseType(field.type);
          if (!isScalar(type) &&
              (!types.containsKey(type) ||
                  types[type] is InputObjectTypeDefinitionNode)) {
            fail(
              'Unknown or invalid output type "$type" on $name.',
              at: field.name,
            );
          }
          _parameters(field.args, '$name.${field.name.value}');
        }
      case InputObjectTypeDefinitionNode(:final fields):
        if (fields.isEmpty) fail('Input "$name" has no fields.', at: node.name);
        if (node.directives.any((d) => d.name.value == 'oneOf')) {
          fail('OneOf inputs are unsupported.', at: node.name);
        }
        inputs[name] = _parameters(fields, name);
      case EnumTypeDefinitionNode(:final values):
        if (values.isEmpty) fail('Enum "$name" has no values.', at: node.name);
        enums[name] = indexByName(
          values,
          (v) => v.name,
          'enum value on $name',
        ).keys.toList();
        for (final value in values) {
          if (const {'true', 'false', 'null'}.contains(value.name.value)) {
            fail('Reserved enum value on $name.', at: value.name);
          }
        }
      case UnionTypeDefinitionNode(types: final members):
        for (final member in members) {
          if (types[member.name.value] is! ObjectTypeDefinitionNode) {
            fail('Invalid union member on $name.', at: member.name);
          }
        }
    }
  }

  // A nullable field or a list breaks an otherwise unconstructable input cycle.
  void _checkRequiredCycle(String name, Set<String> path, Set<String> checked) {
    if (checked.contains(name)) return;
    if (!path.add(name)) {
      fail('Required input cycle: ${path.join(' -> ')} -> $name.');
    }
    for (final field in inputs[name]!.values) {
      if (field.type case NamedTypeNode(isNonNull: true, name: final child)) {
        if (inputs.containsKey(child.value)) {
          _checkRequiredCycle(child.value, path, checked);
        }
      }
    }
    path.remove(name);
    checked.add(name);
  }
}
