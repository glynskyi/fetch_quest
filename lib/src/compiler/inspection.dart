import 'package:gql/ast.dart';
import 'package:gql/language.dart' show printNode;

import 'compiler.dart';
import 'model.dart';
import 'scalars.dart';
import 'source.dart';

part 'fixture.dart';

ProjectInspection inspectProject({
  required String schema,
  required String schemaName,
  required Map<String, String> documents,
  required Map<String, ScalarMapping> scalars,
  required bool addCacheKeys,
  required Map<String, List<String>> cacheKeys,
  required bool allowDeprecatedImplementations,
  void Function(String)? onWarning,
}) {
  final source = loadSchema(schema, schemaName, onWarning);
  validateMappings(scalars);
  return ProjectInspection._(
    compile(
      source.text,
      schemaName,
      documents,
      convertedSdl: source.convertedSdl,
      scalars: scalars,
      addCacheKeys: addCacheKeys,
      cacheKeys: cacheKeys,
      allowDeprecatedImplementations: allowDeprecatedImplementations,
    ),
  );
}

/// A variable or input field's declared GraphQL type and omission rules.
typedef InputDefinition = ({String type, bool required, bool hasDefault});

/// A change at a variable (`$id`) or input field (`Filter.id`).
/// A null side means the declaration is absent on that side.
typedef InputChange = ({
  String path,
  InputDefinition? before,
  InputDefinition? after,
});

/// A difference between two operations matched by GraphQL name.
final class OperationChange {
  OperationChange._(
    this.operation,
    this.beforeKind,
    this.afterKind,
    this.documentChanged,
    List<InputChange> inputs,
    List<String> types,
  ) : inputs = List.unmodifiable(inputs),
      changedInputTypes = List.unmodifiable(types);

  /// The GraphQL operation name.
  final String operation;

  /// Previous query, mutation or subscription kind. Null for additions.
  final String? beforeKind;

  /// Current kind. Null for removals.
  final String? afterKind;

  /// Whether the generated wire document differs, including reachable fragments.
  final bool documentChanged;

  /// Changes in variables and reachable input fields, sorted by path.
  final List<InputChange> inputs;

  /// Reachable types whose kind, OneOf status or enum membership changed.
  final List<String> changedInputTypes;

  /// Whether an existing caller needs review. This includes optional changes.
  bool get requiresReview =>
      beforeKind != null &&
      (beforeKind != afterKind ||
          inputs.isNotEmpty ||
          changedInputTypes.isNotEmpty);
}

/// Validated operation models for offline checks. Does not run scalar codecs.
final class ProjectInspection {
  ProjectInspection._(this._program)
    : _operations = {for (final op in _program.operations) op.name: op};

  final Program _program;
  final Map<String, OperationModel> _operations;

  /// The operation names available to [checkFixture].
  Iterable<String> get operations => _operations.keys;

  /// Checks the inner GraphQL [data] map against the generated decoder's fields.
  ///
  /// Collects missing keys, unexpected nulls and malformed containers. Skips
  /// absent conditional fields. Scalar values and extra keys are not checked.
  /// Throws [ArgumentError] if [operation] does not belong to this project.
  List<FixtureIssue> checkFixture(String operation, Map<String, Object?> data) {
    final model = _operations[operation];
    if (model == null) throw ArgumentError('Unknown GraphQL operation.');
    final check = _FixtureCheck();
    check.object(model.fields, data, '');
    return check.issues;
  }

  /// Compares the project's operations with [previous], in operation name order.
  ///
  /// Input checks use declarations, including the presence of defaults, not
  /// their literal values. The comparison excludes Dart mappings and output
  /// schema changes that leave the wire document unchanged.
  List<OperationChange> changesFrom(ProjectInspection previous) {
    final names = {...previous.operations, ...operations}.toList()..sort();
    final result = <OperationChange>[];
    for (final name in names) {
      final old = previous._operations[name];
      final next = _operations[name];
      final changed = old?.document != next?.document;
      final inputs = <InputChange>[];
      final types = <String>[];
      if (old != null && next != null) {
        final before = _Signature(previous._program, old);
        final after = _Signature(_program, next);
        final paths = {...before.fields.keys, ...after.fields.keys}.toList()
          ..sort();
        for (final path in paths) {
          final a = before.fields[path];
          final b = after.fields[path];
          if (a != b) inputs.add((path: path, before: a, after: b));
        }
        // Switching a field from T to U already changes its declaration.
        // Compare the meaning of T only when it is reachable on both sides.
        for (final entry in before.types.entries) {
          final current = after.types[entry.key];
          if (current != null && current != entry.value) types.add(entry.key);
        }
        types.sort();
      }
      if (changed || inputs.isNotEmpty || types.isNotEmpty) {
        result.add(
          OperationChange._(
            name,
            old?.kind.name,
            next?.kind.name,
            changed,
            inputs,
            types,
          ),
        );
      }
    }
    return result;
  }
}

// Follow only this operation's inputs. A type is expanded once, including
// when several variables use it or it references itself through a list.
final class _Signature {
  _Signature(Program program, OperationModel operation) {
    void visit(String path, Parameter field) {
      fields[path] = (
        type: printNode(field.type),
        required: field.type.isNonNull && !field.hasDefault,
        hasDefault: field.hasDefault,
      );
      final name = baseType(field.type);
      if (types.containsKey(name)) return;
      if (program.inputs[name] case final members?) {
        types[name] = program.oneOfInputs.contains(name) ? 'oneOf' : 'input';
        for (final member in members) {
          visit('$name.${member.name}', member);
        }
      } else if (program.enums[name] case final values?) {
        // GraphQL names cannot contain a comma. Member order has no meaning.
        types[name] = 'enum:${(values.toList()..sort()).join(',')}';
      } else {
        types[name] = 'scalar';
      }
    }

    for (final variable in operation.variables) {
      visit('\$${variable.name}', variable);
    }
  }

  final fields = <String, InputDefinition>{};
  final types = <String, String>{};
}
