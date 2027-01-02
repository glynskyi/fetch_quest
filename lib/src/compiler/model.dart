import 'package:gql/ast.dart';

/// The validated subset needed by the Dart emitter. Keys are GraphQL names.
final class Program {
  const Program(
    this.operations,
    this.enums,
    this.inputs, {
    this.fragments,
    this.oneOfInputs = const {},
  });

  final FragmentContracts? fragments;
  final List<OperationModel> operations;
  final Map<String, List<String>> enums;
  final Map<String, List<Parameter>> inputs;
  final Set<String> oneOfInputs;

  // Selecting a OneOf member strengthens only the outer type. A selected
  // list retains the declared nullability of its elements at every depth.
  TypeNode inputFieldType(String owner, Parameter field) {
    if (!oneOfInputs.contains(owner)) return field.type;
    return switch (field.type) {
      NamedTypeNode(:final name) => NamedTypeNode(name: name, isNonNull: true),
      ListTypeNode(:final type) => ListTypeNode(type: type, isNonNull: true),
      _ => throw StateError('Unknown GraphQL type'),
    };
  }
}

/// Each projection owns a distinct field list, including projections with no
/// fields. The same selection may have different contracts on different types.
final class FragmentContracts {
  final definitions = <String, List<FieldModel>>{};
  final interfaces = Map<List<FieldModel>, Set<List<FieldModel>>>.identity();
}

typedef Parameter = ({String name, TypeNode type, ValueNode? defaultValue});

final class OperationModel {
  const OperationModel(
    this.name,
    this.document,
    this.variables,
    this.fields, {
    this.kind = OperationType.query,
  });

  final String name;
  final String document;
  final List<Parameter> variables;
  final List<FieldModel> fields;
  final OperationType kind;
}

final class FieldModel {
  const FieldModel(
    this.key,
    this.type,
    this.children, {
    this.variants,
    this.conditional = false,
    this._composite = false,
  });

  final String key;
  final TypeNode type;
  final List<FieldModel> children;
  final Variants? variants;

  // A nullable value is still required on the wire unless directives can
  // suppress every occurrence of this response key in the projection.
  final bool conditional;

  final bool _composite;
  bool get composite => _composite || variants != null || children.isNotEmpty;
}

/// A selection on an abstract field, grouped by the concrete wire typename.
/// The discriminator is selected unconditionally, even under aliases.
final class const Variants(
  final String discriminator,
  final Map<String, List<FieldModel>> cases,
);

String baseType(TypeNode type) => switch (type) {
  ListTypeNode(:final type) => baseType(type),
  NamedTypeNode(:final name) => name.value,
  _ => throw StateError('Unknown GraphQL type'),
};
