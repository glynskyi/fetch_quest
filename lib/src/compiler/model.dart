import 'package:gql/ast.dart';

/// The validated subset needed by the Dart emitter. Keys are GraphQL names.
final class Program {
  const Program(this.operations, this.enums, this.inputs);

  final List<OperationModel> operations;
  final Map<String, List<String>> enums;
  final Map<String, List<Parameter>> inputs;
}

typedef Parameter = ({String name, TypeNode type, bool hasDefault});

final class OperationModel {
  const OperationModel(this.name, this.document, this.variables, this.fields);

  final String name;
  final String document;
  final List<Parameter> variables;
  final List<FieldModel> fields;
}

final class FieldModel {
  const FieldModel(this.key, this.type, this.children);

  final String key;
  final TypeNode type;
  final List<FieldModel> children;
}

String baseType(TypeNode type) => switch (type) {
  ListTypeNode(:final type) => baseType(type),
  NamedTypeNode(:final name) => name.value,
  _ => throw StateError('Unknown GraphQL type'),
};
