part of 'inspection.dart';

/// An issue in a GraphQL data map. Paths use response aliases and zero-based
/// list indices. Codes are `missingField`, `unexpectedNull`, `expectedList`,
/// `expectedObject` and `invalidTypeName`.
typedef FixtureIssue = ({String path, String code});

final class _FixtureCheck {
  final issues = <FixtureIssue>[];

  void object(
    List<FieldModel> fields,
    Map<String, Object?> data,
    String parent, {
    String? checkedKey,
  }) {
    for (final field in fields) {
      final key = field.key;
      if (key == checkedKey) continue;
      final path = parent.isEmpty ? key : '$parent.$key';
      if (!data.containsKey(key)) {
        if (!field.conditional) issues.add((path: path, code: 'missingField'));
        continue;
      }
      _value(field, field.type, data[key], path);
    }
  }

  void _value(FieldModel field, TypeNode type, Object? value, String path) {
    if (value == null) {
      if (type.isNonNull) issues.add((path: path, code: 'unexpectedNull'));
      return;
    }
    if (type is ListTypeNode) {
      if (value is! List) {
        issues.add((path: path, code: 'expectedList'));
        return;
      }
      for (final (index, item) in value.indexed) {
        _value(field, type.type, item, '$path[$index]');
      }
      return;
    }
    if (!field.composite) return;
    if (value is! Map<String, Object?>) {
      issues.add((path: path, code: 'expectedObject'));
      return;
    }
    final variants = field.variants;
    if (variants == null) {
      object(field.children, value, path);
      return;
    }
    final key = variants.discriminator;
    final name = value[key];
    if (name is! String) {
      issues.add((
        path: '$path.$key',
        code: value.containsKey(key) ? 'invalidTypeName' : 'missingField',
      ));
    }
    // A missing discriminator does not identify a branch. Check the same
    // common fields as the generated fallback for a future implementation.
    object(
      name is String ? variants.cases[name] ?? field.children : field.children,
      value,
      path,
      checkedKey: key,
    );
  }
}
