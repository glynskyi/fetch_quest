part of 'inspection.dart';

/// Impact on existing callers of a selected GraphQL operation.
enum OutputSeverity {
  /// An existing decoder, selection or typed caller can stop working.
  breaking,

  /// The existing decoder can still read the new shape.
  warning,
}

/// A change to a previously selected response path. No response data is stored.
final class OutputChange {
  const OutputChange._(
    this.path,
    this.code,
    this.severity,
    this.before,
    this.after, {
    this.addedMembers = const [],
    this.removedMembers = const [],
  });

  /// Response keys with aliases, e.g. `shelf.items<Book>.title`.
  final String path;

  /// `fieldRemoved`, `typeChanged`, `nullabilityChanged`, `conditionalChanged`,
  /// `enumValuesChanged` or `possibleTypesChanged`.
  final String code;

  /// Whether this change requires caller review.
  final OutputSeverity severity;

  /// GraphQL type before the change, including list and non-null wrappers.
  final String before;

  /// Current GraphQL type, or null if the field is gone.
  final String? after;

  /// New enum values or concrete type names in alphabetical order.
  final List<String> addedMembers;

  /// Removed enum values or concrete type names in alphabetical order.
  final List<String> removedMembers;
}

int _outputOrder(OutputChange a, OutputChange b) {
  final path = a.path.compareTo(b.path);
  return path == 0 ? a.code.compareTo(b.code) : path;
}

String _path(String parent, String key) =>
    parent.isEmpty ? key : '$parent.$key';

OutputChange _removed(String path, SelectedField field) => OutputChange._(
  path,
  'fieldRemoved',
  OutputSeverity.breaking,
  printNode(field.declaration.type),
  null,
);

// Walk the compiler's projections. Merged selections appear once and disjoint
// aliases on different implementations cannot match each other accidentally.
void _compareSelections(
  ProjectInspection before,
  ProjectInspection after,
  List<FieldModel> previous,
  List<FieldModel> current,
  String parent,
  List<String>? defaults,
  List<OutputChange>? outputs,
) {
  final byKey = {for (final field in current) field.key: field};
  for (final old in previous) {
    final path = _path(parent, old.key);
    final next = byKey[old.key];
    final a = before._selections[old]!;
    if (next == null) {
      outputs?.add(_removed(path, a));
      continue;
    }
    final b = after._selections[next]!;
    if (defaults != null &&
        a.owner == b.owner &&
        a.declaration.name.value == b.declaration.name.value) {
      _compareArguments(path, a, b, defaults);
    }
    if (outputs != null) {
      _compareOutput(path, before, after, old, next, a, b, outputs);
    }
    if (old.variants case final variants?) {
      for (final entry in variants.cases.entries) {
        final fields = next.variants?.cases[entry.key];
        if (fields != null) {
          _compareSelections(
            before,
            after,
            entry.value,
            fields,
            '$path<${entry.key}>',
            defaults,
            outputs,
          );
        }
      }
    } else if (old.children.isNotEmpty &&
        next.variants == null &&
        next.composite) {
      _compareSelections(
        before,
        after,
        old.children,
        next.children,
        path,
        defaults,
        outputs,
      );
    }
  }
}

void _compareArguments(
  String path,
  SelectedField a,
  SelectedField b,
  List<String> changes,
) {
  if (a.arguments.isEmpty && b.arguments.isEmpty) return;
  // A literal, explicit null or variable binding is not an omitted argument.
  final bound = {
    for (final arg in a.bindings) arg.name.value,
    for (final arg in b.bindings) arg.name.value,
  };
  Map<String, ValueNode> omitted(SelectedField field) => {
    for (final arg in field.arguments)
      if (!bound.contains(arg.name.value) && arg.defaultValue != null)
        arg.name.value: arg.defaultValue!,
  };
  final left = omitted(a);
  final right = omitted(b);
  for (final name in {...left.keys, ...right.keys}) {
    final value = right[name];
    if (value == null || !sameInputValue(left[name], value)) {
      changes.add('$path($name:)');
    }
  }
}

void _compareOutput(
  String path,
  ProjectInspection before,
  ProjectInspection after,
  FieldModel old,
  FieldModel next,
  SelectedField a,
  SelectedField b,
  List<OutputChange> changes,
) {
  var left = a.declaration.type;
  var right = b.declaration.type;
  final oldName = baseType(left);
  final newName = baseType(right);
  final oldEnum = before._program.enums[oldName];
  final newEnum = after._program.enums[newName];

  void report(
    String code,
    bool breaking, {
    List<String> added = const [],
    List<String> removed = const [],
  }) {
    changes.add(
      OutputChange._(
        path,
        code,
        breaking ? OutputSeverity.breaking : OutputSeverity.warning,
        printNode(a.declaration.type),
        printNode(b.declaration.type),
        addedMembers: List.unmodifiable(added),
        removedMembers: List.unmodifiable(removed),
      ),
    );
  }

  var loosened = false;
  var tightened = false;
  while (true) {
    if (left.isNonNull && !right.isNonNull) loosened = true;
    if (!left.isNonNull && right.isNonNull) tightened = true;
    if (left is! ListTypeNode || right is! ListTypeNode) break;
    left = left.type;
    right = right.type;
  }
  if (left is ListTypeNode ||
      right is ListTypeNode ||
      oldName != newName ||
      old.composite != next.composite ||
      (old.variants == null) != (next.variants == null) ||
      (oldEnum == null) != (newEnum == null)) {
    report('typeChanged', true);
    return;
  }
  if (loosened || tightened) report('nullabilityChanged', loosened);
  if (old.conditional != next.conditional) {
    report('conditionalChanged', next.conditional);
  }
  final oldMembers = oldEnum ?? old.variants?.cases.keys;
  final newMembers = newEnum ?? next.variants?.cases.keys;
  if (oldMembers == null || newMembers == null) return;
  final oldSet = oldMembers.toSet();
  final newSet = newMembers.toSet();
  final added = newSet.difference(oldSet).toList()..sort();
  final removed = oldSet.difference(newSet).toList()..sort();
  if (added.isEmpty && removed.isEmpty) return;
  report(
    oldEnum == null ? 'possibleTypesChanged' : 'enumValuesChanged',
    removed.isNotEmpty || (oldEnum != null && before._rejectUnknownEnums),
    added: added,
    removed: removed,
  );
}

// A deleted declaration may prevent the candidate operations from compiling.
// Report only proven removals against the old selections, never a partial
// successful comparison or a guessed diff from a malformed operation.
List<({String operation, OutputChange output})> removedSchemaFields(
  ProjectInspection previous,
  String schema,
  String schemaName, {
  required bool allowDeprecatedImplementations,
}) {
  final source = loadSchema(schema, schemaName, null);
  final current = Schema(
    parseSource(source.text, schemaName, convertedSdl: source.convertedSdl),
    allowDeprecatedImplementations: allowDeprecatedImplementations,
  );
  final result = <({String operation, OutputChange output})>[];
  void visit(String operation, List<FieldModel> fields, String parent) {
    for (final field in fields) {
      final path = _path(parent, field.key);
      final selected = previous._selections[field]!;
      final name = selected.declaration.name.value;
      if (name != '__typename' &&
          current.fields[selected.owner]?[name] == null) {
        result.add((operation: operation, output: _removed(path, selected)));
        continue;
      }
      if (field.variants case final variants?) {
        for (final entry in variants.cases.entries) {
          visit(operation, entry.value, '$path<${entry.key}>');
        }
      } else {
        visit(operation, field.children, path);
      }
    }
  }

  for (final operation in previous._operations.values) {
    visit(operation.name, operation.fields, '');
  }
  return result..sort((a, b) {
    final op = a.operation.compareTo(b.operation);
    return op == 0 ? _outputOrder(a.output, b.output) : op;
  });
}
