import 'package:gql/ast.dart';
import 'package:gql/language.dart';

import '../validation_failure.dart';
import 'diagnostics.dart';
import 'model.dart';
import 'schema_extensions.dart';

const _builtins = {'String', 'ID', 'Int', 'Float', 'Boolean'};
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

String _exportHint(String name) => _introspectionTypes.contains(name)
    ? ' Export SDL without built-in introspection types or use a saved '
          'introspection JSON file with a .json extension.'
    : '';

/// Shared by all uses of a field or input object. Keep required arguments
/// in declaration order so missing-argument diagnostics stay deterministic.
typedef InputDefinitions = ({
  Map<String, InputValueDefinitionNode> byName,
  List<String> requiredNames,
});

/// Where a schema or operation can use a directive and which arguments it takes.
typedef DirectiveRules = ({
  InputDefinitions arguments,
  List<DirectiveLocation> locations,
  bool repeatable,
});

const DirectiveRules _condition = (
  arguments: (
    byName: {
      'if': InputValueDefinitionNode(
        name: NameNode(value: 'if'),
        type: NamedTypeNode(name: NameNode(value: 'Boolean'), isNonNull: true),
      ),
    },
    requiredNames: ['if'],
  ),
  locations: [
    DirectiveLocation.field,
    DirectiveLocation.fragmentSpread,
    DirectiveLocation.inlineFragment,
  ],
  repeatable: false,
);

final class Schema {
  Schema(DocumentNode document, {this.allowDeprecatedImplementations = false}) {
    SchemaDefinitionNode? definition;
    final extensions = <String, List<TypeExtensionNode>>{};
    final schemaDirectives = <DirectiveNode>[];
    final extraRoots = <OperationTypeDefinitionNode>[];
    for (final node in document.definitions) {
      switch (node) {
        case SchemaDefinitionNode():
          schemaDirectives.addAll(node.directives);
          if (definition != null) {
            fail(
              'Duplicate schema definition.',
              at: node.operationTypes.firstOrNull?.type.name,
            );
          }
          definition = node;
        case SchemaExtensionNode():
          schemaDirectives.addAll(node.directives);
          extraRoots.addAll(node.operationTypes);
        case TypeExtensionNode(:final name):
          (extensions[name.value] ??= []).add(node);
        case TypeDefinitionNode(:final name):
          _checkName(name, type: true);
          if (types.containsKey(name.value)) {
            fail('Duplicate type "${name.value}".', at: name);
          }
          if (_builtins.contains(name.value) &&
              node is! ScalarTypeDefinitionNode) {
            fail('Cannot redefine built-in scalar "${name.value}".', at: name);
          }
          types[name.value] = node;
        case DirectiveDefinitionNode():
          _checkName(node.name);
          _directiveNodes.add(node);
        default:
          fail('Expected type definitions in the schema.');
      }
    }
    for (final MapEntry(key: name, value: additions) in extensions.entries) {
      types[name] = mergeExtensions(types[name], additions);
    }
    // Schema definitions and extensions share a single directive location.
    _indexDirectives(document, schemaDirectives);
    _indexRoots(definition, extraRoots);
    for (final node in types.values) {
      _index(node);
    }
    final definitions = indexByName(
      _directiveNodes,
      (d) => d.name,
      'directive',
    );
    for (final node in definitions.values) {
      final name = node.name.value;
      if (name == 'oneOf' &&
          (node.args.isNotEmpty ||
              node.repeatable ||
              node.locations.length != 1 ||
              node.locations.single != DirectiveLocation.inputObject)) {
        fail('Expected directive @oneOf on INPUT_OBJECT.', at: node.name);
      }
      final rules = (
        arguments: _parameters(node.args, '@$name'),
        locations: node.locations,
        repeatable: node.repeatable,
      );
      // Some servers print @skip and @include too. Keep the specified rules.
      directives.putIfAbsent(name, () => rules);
    }
    if (annotations.isNotEmpty) _checkDirectiveCycles(definitions);
    for (final name in _interfaces.keys) {
      for (final interface in _interfaces[name]!.values) {
        _checkImplementation(name, interface.name);
      }
    }
    final checked = <String>{};
    final checkedDefaults = <String>{};
    for (final name in inputs.keys) {
      _checkRequiredCycle(name, {}, checked);
      _checkDefaultCycles(
        name,
        const ObjectValueNode(fields: []),
        {},
        checkedDefaults,
      );
    }
  }

  final bool allowDeprecatedImplementations;
  final roots = <OperationType, String>{};
  final types = <String, TypeDefinitionNode>{};
  final fields = <String, Map<String, FieldDefinitionNode>>{};
  final inputs = <String, InputDefinitions>{};
  final oneOfInputs = <String>{};
  final enums = <String, List<String>>{};
  final defaults = <({InputValueDefinitionNode field, String path})>[];
  final annotations = <(List<DirectiveNode>, DirectiveLocation)>[];
  final directives = <String, DirectiveRules>{
    'include': _condition,
    'skip': _condition,
  };

  final _arguments = Map<FieldDefinitionNode, InputDefinitions>.identity();
  final _directiveNodes = <DirectiveDefinitionNode>[];
  final _interfaces = <String, Map<String, NamedTypeNode>>{};
  final _possibleTypes = <String, Set<String>>{};
  final _sortedTypes = <String, List<String>>{};

  InputDefinitions argumentsOf(FieldDefinitionNode field) =>
      _arguments[field] ?? const (byName: {}, requiredNames: []);

  /// Concrete runtime objects that can appear in a selection on [name].
  Set<String> possibleTypes(String name) => _possibleTypes[name] ?? const {};

  List<String> sortedPossibleTypes(String name) =>
      _sortedTypes[name] ??= (possibleTypes(name).toList()..sort());

  void _indexRoots(
    SchemaDefinitionNode? definition,
    List<OperationTypeDefinitionNode> extraRoots,
  ) {
    if (definition == null) {
      const conventional = {
        OperationType.query: 'Query',
        OperationType.mutation: 'Mutation',
        OperationType.subscription: 'Subscription',
      };
      for (final entry in conventional.entries) {
        final type = types[entry.value];
        if (type != null) _addRoot(entry.key, type.name);
      }
    }
    for (final entry in [...?definition?.operationTypes, ...extraRoots]) {
      _addRoot(entry.operation, entry.type.name);
    }
    if (!roots.containsKey(OperationType.query)) {
      fail(
        'Missing query root.',
        at:
            definition?.operationTypes.firstOrNull?.type.name ??
            types.values.firstOrNull?.name,
      );
    }
  }

  void _addRoot(OperationType operation, NameNode name) {
    if (roots.containsKey(operation)) {
      fail('Duplicate ${operation.name} root.', at: name);
    }
    if (types[name.value] is! ObjectTypeDefinitionNode) {
      fail(
        'Expected object type "${name.value}" for the ${operation.name} root.',
        at: name,
      );
    }
    if (roots.containsValue(name.value)) {
      fail(
        'Root type "${name.value}" is already used by another operation.',
        at: name,
      );
    }
    roots[operation] = name.value;
  }

  void _checkName(NameNode name, {bool type = false}) {
    if (name.value.startsWith('__')) {
      final hint = type ? _exportHint(name.value) : '';
      fail('Reserved introspection name "${name.value}".$hint', at: name);
    }
  }

  // Built-ins affect the type index (notably @oneOf). Defer custom arguments
  // until all type and directive definitions have been indexed.
  void _indexDirectives(
    Node target,
    List<DirectiveNode> directives, {
    bool inputField = false,
  }) {
    if (directives.isEmpty) return;
    final seen = <String>{};
    List<DirectiveNode>? custom;
    for (final directive in directives) {
      final name = directive.name;
      final String? argument;
      switch (name.value) {
        case 'deprecated':
          if (target is! FieldDefinitionNode &&
              target is! InputValueDefinitionNode &&
              target is! EnumValueDefinitionNode) {
            fail(
              '@deprecated applies only to fields, arguments and enum values.',
              at: name,
            );
          }
          argument = 'reason';
        case 'specifiedBy':
          if (target is! ScalarTypeDefinitionNode ||
              _builtins.contains(target.name.value)) {
            fail('@specifiedBy requires a custom scalar.', at: name);
          }
          argument = 'url';
        case 'skip' || 'include':
          fail('@${name.value} cannot be used in a schema.', at: name);
        case 'oneOf':
          if (target is! InputObjectTypeDefinitionNode) {
            fail('@oneOf requires an input object.', at: name);
          }
          oneOfInputs.add(target.name.value);
          argument = null;
        default:
          (custom ??= []).add(directive);
          continue;
      }
      if (!seen.add(name.value)) {
        fail('Duplicate directive @${name.value}.', at: name);
      }
      final args = directive.arguments;
      if (argument == null) {
        if (args.isNotEmpty) fail('@oneOf takes no arguments.', at: name);
        continue;
      }
      if (name.value == 'deprecated' && args.isEmpty) continue;
      if (args.length != 1 ||
          args.single.name.value != argument ||
          args.single.value is! StringValueNode) {
        fail('Expected @${name.value}($argument: String!).', at: name);
      }
    }
    if (custom == null) return;
    final location = switch (target) {
      DocumentNode() => DirectiveLocation.schema,
      ScalarTypeDefinitionNode() => DirectiveLocation.scalar,
      ObjectTypeDefinitionNode() => DirectiveLocation.object,
      InterfaceTypeDefinitionNode() => DirectiveLocation.interface,
      UnionTypeDefinitionNode() => DirectiveLocation.union,
      EnumTypeDefinitionNode() => DirectiveLocation.enumDefinition,
      InputObjectTypeDefinitionNode() => DirectiveLocation.inputObject,
      FieldDefinitionNode() => DirectiveLocation.fieldDefinition,
      EnumValueDefinitionNode() => DirectiveLocation.enumValue,
      InputValueDefinitionNode() =>
        inputField
            ? DirectiveLocation.inputFieldDefinition
            : DirectiveLocation.argumentDefinition,
      _ => throw StateError(
        'Unexpected directive target ${target.runtimeType}',
      ),
    };
    annotations.add((custom, location));
  }

  // A directive cannot annotate its own arguments, directly or through
  // other directives or reachable input types. An ordinary recursive input
  // graph is legal here, so traverse each input type only once per directive.
  void _checkDirectiveCycles(Map<String, DirectiveDefinitionNode> definitions) {
    final checked = <String>{};
    final active = <String>{};

    void visit(DirectiveDefinitionNode definition) {
      final name = definition.name.value;
      if (checked.contains(name)) return;
      active.add(name);

      void follow(List<DirectiveNode> uses) {
        for (final use in uses) {
          final next = definitions[use.name.value];
          if (next == null) continue;
          if (active.contains(next.name.value)) {
            fail(
              'Directive cycle: @${active.join(' -> @')} -> @${next.name.value}.',
              at: use.name,
            );
          }
          visit(next);
        }
      }

      final seen = <String>{};
      final pending = [...definition.args];
      while (pending.isNotEmpty) {
        final arg = pending.removeLast();
        follow(arg.directives);
        final type = baseType(arg.type);
        if (!seen.add(type)) continue;
        final node = types[type];
        if (node == null) continue;
        follow(node.directives);
        switch (node) {
          case InputObjectTypeDefinitionNode(:final fields):
            pending.addAll(fields);
          case EnumTypeDefinitionNode(:final values):
            for (final value in values) {
              follow(value.directives);
            }
        }
      }
      active.remove(name);
      checked.add(name);
    }

    for (final definition in definitions.values) {
      visit(definition);
    }
  }

  bool isScalar(String name) =>
      _builtins.contains(name) || types[name] is ScalarTypeDefinitionNode;

  bool isCustomScalar(String name) =>
      !_builtins.contains(name) && types[name] is ScalarTypeDefinitionNode;

  void checkInput(TypeNode type, NameNode at) {
    final name = baseType(type);
    final definition = types[name];
    if (!isScalar(name) &&
        definition is! EnumTypeDefinitionNode &&
        definition is! InputObjectTypeDefinitionNode) {
      fail(
        'Unknown or invalid input type "$name".${_exportHint(name)}',
        at: at,
      );
    }
  }

  InputDefinitions _parameters(
    List<InputValueDefinitionNode> parameters,
    String context, {
    bool inputObject = false,
  }) {
    final requiredNames = <String>[];
    for (final parameter in parameters) {
      _checkName(parameter.name);
      _indexDirectives(
        parameter,
        parameter.directives,
        inputField: inputObject,
      );
      checkInput(parameter.type, parameter.name);
      if (parameter.defaultValue != null) {
        final name = parameter.name.value;
        defaults.add((
          field: parameter,
          path: inputObject ? '$context.$name' : '$context($name:)',
        ));
      } else if (parameter.type.isNonNull) {
        if (isDeprecated(parameter.directives)) {
          fail(
            'Required input "${parameter.name.value}" in $context cannot be deprecated.',
            at: parameter.name,
          );
        }
        requiredNames.add(parameter.name.value);
      }
    }
    return (
      byName: indexByName(parameters, (p) => p.name, 'input in $context'),
      requiredNames: requiredNames,
    );
  }

  void _index(TypeDefinitionNode node) {
    final name = node.name.value;
    _indexDirectives(node, node.directives);
    switch (node) {
      case ObjectTypeDefinitionNode(:final fields, :final interfaces) ||
          InterfaceTypeDefinitionNode(:final fields, :final interfaces):
        if (node is ObjectTypeDefinitionNode) _possibleTypes[name] = {name};
        _interfaces[name] = indexByName(
          interfaces,
          (i) => i.name,
          'interface on $name',
        );
        for (final interface in interfaces) {
          if (types[interface.name.value] is! InterfaceTypeDefinitionNode) {
            fail(
              'Unknown or invalid interface "${interface.name.value}" on $name.',
              at: interface.name,
            );
          }
          if (node is ObjectTypeDefinitionNode) {
            (_possibleTypes[interface.name.value] ??= {}).add(name);
          }
        }
        if (fields.isEmpty) _empty(node, 'Type', 'fields');
        this.fields[name] = indexByName(
          fields,
          (f) => f.name,
          'field on $name',
        );
        for (final field in fields) {
          _checkName(field.name);
          _indexDirectives(field, field.directives);
          final type = baseType(field.type);
          if (!isScalar(type) &&
              (!types.containsKey(type) ||
                  types[type] is InputObjectTypeDefinitionNode)) {
            fail(
              'Unknown or invalid output type "$type" on $name.${_exportHint(type)}',
              at: field.name,
            );
          }
          if (field.args.isNotEmpty) {
            _arguments[field] = _parameters(
              field.args,
              '$name.${field.name.value}',
            );
          }
        }
      case InputObjectTypeDefinitionNode(:final fields):
        if (fields.isEmpty) _empty(node, 'Input', 'fields');
        if (oneOfInputs.contains(name)) {
          for (final field in fields) {
            if (field.type.isNonNull || field.defaultValue != null) {
              fail(
                'OneOf field "$name.${field.name.value}" must be nullable '
                'and must not have a default value.',
                at: field.name,
                code: field.defaultValue == null
                    ? ValidationCode.graphqlValidation
                    : ValidationCode.invalidDefault,
                owner: '$name.${field.name.value}',
              );
            }
          }
        }
        inputs[name] = _parameters(fields, name, inputObject: true);
      case EnumTypeDefinitionNode(:final values):
        if (values.isEmpty) _empty(node, 'Enum', 'values');
        enums[name] = indexByName(
          values,
          (v) => v.name,
          'enum value on $name',
        ).keys.toList();
        for (final value in values) {
          _checkName(value.name);
          _indexDirectives(value, value.directives);
          if (const {'true', 'false', 'null'}.contains(value.name.value)) {
            fail('Reserved enum value on $name.', at: value.name);
          }
        }
      case UnionTypeDefinitionNode(types: final members):
        if (members.isEmpty) _empty(node, 'Union', 'members');
        final possible = _possibleTypes[name] = {};
        for (final member in members) {
          if (types[member.name.value] is! ObjectTypeDefinitionNode) {
            fail(
              'Invalid union member "${member.name.value}" on $name. Expected an object.',
              at: member.name,
            );
          }
          if (!possible.add(member.name.value)) {
            fail(
              'Duplicate union member "${member.name.value}" on $name.',
              at: member.name,
            );
          }
        }
    }
  }

  // Only scan for references on failure. Include later declarations and
  // extensions, even when indexing stopped before reaching their fields.
  Never _empty(TypeDefinitionNode node, String kind, String members) {
    final name = node.name.value;
    final references = <String>[
      for (final root in roots.entries)
        if (root.value == name) '${root.key.name} root',
    ];
    void arguments(String owner, List<InputValueDefinitionNode> args) {
      for (final arg in args) {
        if (baseType(arg.type) == name) {
          references.add('$owner(${arg.name.value}:)');
        }
      }
    }

    for (final type in types.values) {
      final owner = type.name.value;
      switch (type) {
        case ObjectTypeDefinitionNode(:final fields, :final interfaces) ||
            InterfaceTypeDefinitionNode(:final fields, :final interfaces):
          if (interfaces.any((i) => i.name.value == name)) {
            references.add(owner);
          }
          for (final field in fields) {
            final key = '$owner.${field.name.value}';
            if (baseType(field.type) == name) references.add(key);
            arguments(key, field.args);
          }
        case InputObjectTypeDefinitionNode(:final fields):
          for (final field in fields) {
            if (baseType(field.type) == name) {
              references.add('$owner.${field.name.value}');
            }
          }
        case UnionTypeDefinitionNode(types: final members):
          if (members.any((m) => m.name.value == name)) references.add(owner);
      }
    }
    for (final directive in _directiveNodes) {
      arguments('@${directive.name.value}', directive.args);
    }
    final usage = references.isEmpty
        ? ''
        : ' Referenced by ${references.join(', ')}.';
    fail(
      '$kind "$name" has no $members.$usage '
      'Check the upstream schema or snapshot for missing $members.',
      at: node.name,
    );
  }

  bool isDeprecated(List<DirectiveNode> directives) =>
      directives.any((directive) => directive.name.value == 'deprecated');

  // All types must be indexed first. Return types may narrow to a union
  // member or an interface implementation declared later in the document.
  void _checkImplementation(String name, NameNode interface) {
    final parent = interface.value;
    if (name == parent || _interfaces[parent]!.containsKey(name)) {
      fail('Interface cycle involving "$name" and "$parent".', at: interface);
    }
    for (final ancestor in _interfaces[parent]!.keys) {
      if (!_interfaces[name]!.containsKey(ancestor)) {
        fail(
          '"$name" must also implement "$ancestor" because it implements "$parent".',
          at: interface,
        );
      }
    }
    for (final required in fields[parent]!.values) {
      final key = required.name.value;
      final field = fields[name]![key];
      if (field == null) {
        fail('"$name" must implement field "$parent.$key".', at: interface);
      }
      if (!_isSubtype(field.type, required.type)) {
        fail(
          'Invalid return type for "$name.$key". '
          'Expected a subtype of ${printNode(required.type)} from "$parent.$key", '
          'got ${printNode(field.type)}.',
          at: field.name,
        );
      }
      if (!allowDeprecatedImplementations &&
          isDeprecated(field.directives) &&
          !isDeprecated(required.directives)) {
        fail(
          'Cannot deprecate "$name.$key" while "$parent.$key" is active. '
          'Deprecate the interface field too. For a third-party schema, '
          'use --allow-deprecated-implementations with --schema, or set '
          'allow_deprecated_implementations: true in the manifest '
          '(allowDeprecatedImplementations: true in Dart).',
          at: field.name,
        );
      }
      final arguments = argumentsOf(field);
      for (final arg in required.args) {
        final actual = arguments.byName[arg.name.value];
        if (actual?.type != arg.type) {
          fail(
            '"$name.$key" must accept "${arg.name.value}" '
            'of type ${printNode(arg.type)} from "$parent.$key".',
            at: actual?.name ?? field.name,
          );
        }
      }
      final declared = argumentsOf(required).byName;
      for (final argument in arguments.requiredNames) {
        if (!declared.containsKey(argument)) {
          fail(
            '"$name.$key" adds required argument "$argument" to "$parent.$key".',
            at: arguments.byName[argument]!.name,
          );
        }
      }
    }
  }

  bool _isSubtype(TypeNode actual, TypeNode expected) {
    if (expected.isNonNull && !actual.isNonNull) return false;
    return switch ((actual, expected)) {
      (ListTypeNode(type: final a), ListTypeNode(type: final b)) => _isSubtype(
        a,
        b,
      ),
      (NamedTypeNode(name: final a), NamedTypeNode(name: final b)) =>
        a.value == b.value ||
            possibleTypes(b.value).contains(a.value) ||
            (_interfaces[a.value]?.containsKey(b.value) ?? false),
      _ => false,
    };
  }

  // Track only defaults we actually apply. An explicit value (including
  // null) overrides the default and may terminate a recursive chain.
  void _checkDefaultCycles(
    String name,
    ValueNode value,
    Set<String> path,
    Set<String> checked,
  ) {
    if (value is ListValueNode) {
      for (final item in value.values) {
        _checkDefaultCycles(name, item, path, checked);
      }
    } else if (value is ObjectValueNode) {
      final supplied = {
        for (final field in value.fields) field.name.value: field.value,
      };
      for (final field in inputs[name]!.byName.values) {
        final child = baseType(field.type);
        if (!inputs.containsKey(child)) continue;
        final key = field.name.value;
        if (supplied[key] case final nested?) {
          _checkDefaultCycles(child, nested, path, checked);
        } else if (field.defaultValue case final fallback?) {
          final id = '$name.$key';
          if (checked.contains(id)) continue;
          if (!path.add(id)) {
            fail(
              'Input default cycle: ${path.join(' -> ')} -> $id.',
              at: field.name,
              code: ValidationCode.invalidDefault,
              owner: id,
            );
          }
          _checkDefaultCycles(child, fallback, path, checked);
          path.remove(id);
          checked.add(id);
        }
      }
    }
  }

  // A nullable field or a list breaks an otherwise unconstructable input cycle.
  void _checkRequiredCycle(String name, Set<String> path, Set<String> checked) {
    if (checked.contains(name)) return;
    path.add(name);
    for (final field in inputs[name]!.byName.values) {
      if (field.type case NamedTypeNode(isNonNull: true, name: final child)) {
        if (path.contains(child.value)) {
          fail(
            'Required input cycle: ${path.join(' -> ')} -> ${child.value}.',
            at: child,
          );
        }
        if (inputs.containsKey(child.value)) {
          _checkRequiredCycle(child.value, path, checked);
        }
      }
    }
    path.remove(name);
    checked.add(name);
  }
}
