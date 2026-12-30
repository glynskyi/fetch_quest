part of 'compiler.dart';

/// A key that is not guaranteed in a wire response.
///
/// `path` starts with the operation and follows response names, including
/// aliases. Positions are one-based and point to the operation, containing
/// field or conflicting selection. No arguments or variable values are kept.
/// A conflict means another selection occupies the required response name.
typedef CacheSelectionRisk = ({
  String operation,
  String path,
  String type,
  String field,
  String file,
  int line,
  int column,
  bool conflict,
});

const _typeNameField = FieldDefinitionNode(
  name: NameNode(value: '__typename'),
  type: NamedTypeNode(name: NameNode(value: 'String'), isNonNull: true),
);

final class _CachePolicy {
  _CachePolicy(this.schema, this.overrides, this.add) {
    for (final MapEntry(key: type, value: fields) in overrides.entries) {
      if (!scalarName.hasMatch(type) ||
          schema.types[type] is! ObjectTypeDefinitionNode) {
        fail(
          'Expected a concrete object type for cache_keys'
          '${scalarName.hasMatch(type) ? ' "$type"' : ''}.',
          code: ValidationCode.invalidConfig,
        );
      }
      final seen = <String>{};
      for (final key in fields) {
        if (!seen.add(key) || !_eligible(type, key)) {
          fail(
            'Expected distinct scalar fields without required arguments '
            'for cache_keys on "$type"'
            '${scalarName.hasMatch(key) ? ' (invalid field "$key")' : ''}.',
            code: ValidationCode.invalidConfig,
          );
        }
        // A custom key must never be reused as an abstract discriminator.
        if (key.startsWith('_fqType')) reserved.add(key);
      }
    }
  }

  final Schema schema;
  final Map<String, List<String>> overrides;
  final bool add;
  final reserved = <String>{};
  final risks = <(String, String, String), CacheSelectionRisk>{};
  int _expandedLength = 0;

  // A single alias can be repeated in every descendant's path. Likewise,
  // a configured key or a type name may be printed at many selection sites.
  void chargeText(int length) {
    _expandedLength += length;
    if (_expandedLength > 16 * 1024 * 1024) {
      fail('Expanded cache names and paths exceed 16,777,216 characters.');
    }
  }

  bool _eligible(String type, String key) {
    final field = schema.fields[type]?[key];
    return field != null &&
        field.type is NamedTypeNode &&
        schema.isScalar(baseType(field.type)) &&
        schema.argumentsOf(field).requiredNames.isEmpty;
  }

  List<String> keys(String type) {
    if (overrides[type] case final fields?) return fields;
    if (_eligible(type, 'id') &&
        const {
          'ID',
          'Int',
          'String',
        }.contains(baseType(schema.fields[type]!['id']!.type))) {
      return const ['id'];
    }
    return const [];
  }
}

extension on _OperationCompiler {
  String _cachePath(String parent, String key) {
    cache!.chargeText(parent.length + 1 + key.length);
    return '$parent.$key';
  }

  // A small operation can expand into many configured keys on many variants.
  // Limit this work separately from the projection and merge budgets.
  void _chargeCache(int count) {
    _cacheCost += count;
    if (_cacheCost > 1000000) {
      fail('Operation exceeds 1000000 expanded cache selections.');
    }
  }

  void _checkCache(
    String type,
    String path,
    NameNode at,
    _Group grouped,
    List<_Source> sources, {
    bool root = false,
  }) {
    final policy = cache!;
    // If any parent occurrence is unconditional, augment just that one.
    // Otherwise each occurrence may be the only one present at runtime.
    final target = sources.where((s) => !s.conditional).firstOrNull;
    if (target == null) {
      for (final source in sources) {
        final one = (set: source.set, owner: source.owner, conditional: false);
        _checkCache(type, path, at, _collect(type, [one]), [one]);
      }
      return;
    }

    void requireKey(String owner, String key) {
      final fields = grouped.fields[key] ?? const <_Occurrence>[];
      _chargeCache(1 + fields.length);
      NameNode? conflict;
      var present = false;
      for (final field in fields) {
        final applies = field.applies;
        if (applies != null && !_abstract(owner) && !applies.contains(owner)) {
          continue;
        }
        final node = field.node;
        if (node.name.value != key || node.arguments.isNotEmpty) {
          conflict = node.alias ?? node.name;
          break;
        }
        if (node.alias == null &&
            !field.conditional &&
            (applies == null || applies.contains(owner))) {
          present = true;
        }
      }
      if (present && conflict == null) return;
      if (!policy.add) {
        final id = (path, owner, key);
        if (policy.risks[id]?.conflict == true) return;
        final position = sourcePosition(conflict ?? at);
        policy.chargeText(
          _operation.length +
              path.length +
              owner.length +
              key.length +
              position.file.length,
        );
        policy.risks[id] = (
          operation: _operation,
          path: path,
          type: owner,
          field: key,
          file: position.file,
          line: position.line,
          column: position.column,
          conflict: conflict != null,
        );
        return;
      }
      if (conflict != null) {
        fail(
          'Conflicting response key "$key" at "$path". '
          'Use a distinct alias to add cache keys.',
          at: conflict,
        );
      }
      policy.chargeText(key.length);
      final field = FieldNode(
        name: NameNode(value: key, span: at.span),
      );
      _definitions[field] = key == '__typename'
          ? _typeNameField
          : schema.fields[owner]![key]!;
      if (owner == target.owner || key == '__typename') {
        wire.add(target.set, field);
      } else {
        policy.chargeText(owner.length);
        final condition = TypeConditionNode(
          on: NamedTypeNode(name: NameNode(value: owner)),
        );
        if (_abstract(owner) ||
            !schema.possibleTypes(target.owner).contains(owner)) {
          _scope(target.owner, condition, spread: at);
        }
        wire.add(
          target.set,
          InlineFragmentNode(
            typeCondition: condition,
            selectionSet: SelectionSetNode(selections: [field]),
          ),
        );
      }
    }

    if (!sources.any((s) => !s.conditional && wire.selectsTypeName(s.set))) {
      requireKey(type, '__typename');
    }
    if (root) return;

    final members = schema.sortedPossibleTypes(type);
    _chargeCache(members.length);
    // Select a shared interface id directly when no implementation has
    // opted out and no fragment already provides it for a subset of members.
    final commonId =
        _abstract(type) &&
        policy.keys(type).isNotEmpty &&
        !grouped.fields.containsKey('id') &&
        members.every((member) => policy.keys(member).contains('id'));
    if (commonId) requireKey(type, 'id');
    for (final member in members) {
      for (final key in policy.keys(member)) {
        if (commonId && key == 'id') continue;
        requireKey(member, key);
      }
    }
  }
}
