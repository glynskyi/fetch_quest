import 'package:gql/ast.dart';

import 'diagnostics.dart';

/// Merge in declaration order, keeping the original names (and source spans)
/// so the same duplicate and reference checks apply to every member.
TypeDefinitionNode mergeExtensions(
  TypeDefinitionNode? base,
  List<TypeExtensionNode> extensions,
) {
  if (base == null) {
    final name = extensions.first.name;
    fail('Cannot extend unknown type "${name.value}".', at: name);
  }
  Iterable<T> additions<T extends TypeExtensionNode>(String kind) sync* {
    for (final extension in extensions) {
      if (extension is! T) {
        fail(
          'Invalid extension for $kind "${base.name.value}".',
          at: extension.name,
        );
      }
      yield extension;
    }
  }

  List<DirectiveNode> directives(Iterable<TypeExtensionNode> extra) => [
    ...base.directives,
    for (final e in extra) ...e.directives,
  ];
  switch (base) {
    case ObjectTypeDefinitionNode():
      final extra = additions<ObjectTypeExtensionNode>('object');
      return ObjectTypeDefinitionNode(
        name: base.name,
        description: base.description,
        directives: directives(extra),
        interfaces: [
          ...base.interfaces,
          for (final e in extra) ...e.interfaces,
        ],
        fields: [...base.fields, for (final e in extra) ...e.fields],
      );
    case InterfaceTypeDefinitionNode():
      final extra = additions<InterfaceTypeExtensionNode>('interface');
      return InterfaceTypeDefinitionNode(
        name: base.name,
        description: base.description,
        directives: directives(extra),
        interfaces: [
          ...base.interfaces,
          for (final e in extra) ...e.interfaces,
        ],
        fields: [...base.fields, for (final e in extra) ...e.fields],
      );
    case InputObjectTypeDefinitionNode():
      final extra = additions<InputObjectTypeExtensionNode>('input');
      for (final extension in extra) {
        for (final directive in extension.directives) {
          if (directive.name.value == 'oneOf') {
            fail(
              'Declare a OneOf input with @oneOf on the original definition '
              'of "${base.name.value}", never on an extension.',
              at: directive.name,
            );
          }
        }
      }
      return InputObjectTypeDefinitionNode(
        name: base.name,
        description: base.description,
        directives: directives(extra),
        fields: [...base.fields, for (final e in extra) ...e.fields],
      );
    case EnumTypeDefinitionNode():
      final extra = additions<EnumTypeExtensionNode>('enum');
      return EnumTypeDefinitionNode(
        name: base.name,
        description: base.description,
        directives: directives(extra),
        values: [...base.values, for (final e in extra) ...e.values],
      );
    case UnionTypeDefinitionNode():
      final extra = additions<UnionTypeExtensionNode>('union');
      return UnionTypeDefinitionNode(
        name: base.name,
        description: base.description,
        directives: directives(extra),
        types: [...base.types, for (final e in extra) ...e.types],
      );
    case ScalarTypeDefinitionNode():
      final extra = additions<ScalarTypeExtensionNode>('scalar');
      return ScalarTypeDefinitionNode(
        name: base.name,
        description: base.description,
        directives: directives(extra),
      );
    default:
      fail('Unsupported type extension.', at: extensions.first.name);
  }
}
