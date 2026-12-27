import 'dart:collection';

import 'package:gql/ast.dart';

import 'model.dart';
import 'scalars.dart';

/// A nullable scalar position whose mapping permits an encoder to return null.
///
/// `scalar` is the GraphQL type name. `path` starts with the operation and
/// variable name, uses GraphQL field names and marks list elements with `[]`.
/// The audit checks the mapping policy without executing application codecs.
typedef ScalarEncodingRisk = ({String scalar, String path});

/// Visits each input definition once per variable. Breadth-first traversal
/// gives a shortest example path even for shared and recursive definitions.
void auditScalarInputs(
  Program program,
  Map<String, ScalarMapping> scalars,
  void Function(ScalarEncodingRisk) report,
) {
  final unchecked = {
    for (final entry in scalars.entries)
      if (!entry.value.rejectNullEncoding) entry.key,
  };
  if (unchecked.isEmpty) return;

  for (final operation in program.operations) {
    for (final variable in operation.variables) {
      final visited = <String>{};
      final pending = Queue<({String input, String path})>();

      void visit(TypeNode type, String path) {
        while (type is ListTypeNode) {
          type = type.type;
          path += '[]';
        }
        final name = baseType(type);
        if (program.inputs.containsKey(name)) {
          if (visited.add(name)) pending.add((input: name, path: path));
        } else if (!type.isNonNull && unchecked.contains(name)) {
          report((scalar: name, path: path));
        }
      }

      visit(variable.type, '${operation.name}.\$${variable.name}');
      while (pending.isNotEmpty) {
        final (:input, :path) = pending.removeFirst();
        for (final field in program.inputs[input]!) {
          visit(program.inputFieldType(input, field), '$path.${field.name}');
        }
      }
    }
  }
}
