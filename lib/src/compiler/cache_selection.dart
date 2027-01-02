part of 'compiler.dart';

/// A concrete nested object reached through a response path. This includes
/// union members and types without any eligible or configured ID.
///
/// [CacheKeyUsage] records for a given `type` and `path` identify its keys.
/// `path` starts with the operation name and preserves aliases.
typedef CacheObject = ({
  String operation,
  String kind,
  String path,
  String type,
});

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

/// A nested object with an unconfigured custom scalar `id` that the response
/// does not guarantee. Check whether the store can use this `scalar` as a
/// key before opting in. Automatic key selection skips these IDs.
///
/// The response path, one-based source position and conflict flag follow
/// [CacheSelectionRisk]. Only names and positions are retained.
typedef CacheKeyAdvice = ({
  String operation,
  String path,
  String type,
  String field,
  String scalar,
  String file,
  int line,
  int column,
  bool conflict,
});

/// One key declaration per response path, concrete object type and field.
///
/// `kind` is query, mutation or subscription. The response `path` follows
/// [CacheSelectionRisk]. A `default` policy uses an ID, Int or String `id`.
/// A `configured` field comes from an explicit key list. A `candidate` is
/// an unconfigured custom scalar `id`. An empty list marks either kind of
/// eligible `id` as `disabled`. A key can already be present in the response.
/// An additional `shared` row identifies a deprecated interface ID selected
/// directly through an interface, including one added by the generator.
///
/// Positions are one-based and point to the schema field name. When
/// `convertedSdl` is true, `file` names the introspection snapshot and the
/// position refers to the converted SDL. Deprecation reasons are omitted.
typedef CacheKeyUsage = ({
  String operation,
  String kind,
  String path,
  String type,
  String field,
  String scalar,
  String policy,
  bool deprecated,
  String file,
  int line,
  int column,
  bool convertedSdl,
});

/// Whether the wire response guarantees a key at this [CacheKeyUsage] path.
///
/// `missing` includes conflicts and advisory custom IDs. A `conflict` means
/// another field or incompatible arguments occupy the required response name.
/// A missing interface ID counts for each concrete object that needs it.
/// Automatically added keys, disabled IDs and shared declaration rows have
/// both flags clear.
typedef CacheKeyCoverage = ({CacheKeyUsage usage, bool missing, bool conflict});

/// How an audited response path obtains its cache key.
enum CacheKeyOrigin {
  /// Supplied by the source or a fragment.
  selected,

  /// At least one occurrence required an automatic selection.
  inserted,

  /// At least one occurrence still lacks a guaranteed selection.
  missing,

  /// The policy explicitly opts out of using this ID.
  disabled,
}

const _typeNameField = FieldDefinitionNode(
  name: NameNode(value: '__typename'),
  type: NamedTypeNode(name: NameNode(value: 'String'), isNonNull: true),
);

final class _CachePolicy {
  _CachePolicy(
    this.schema,
    this.overrides, {
    required this.add,
    required this.checkKeys,
    required this.advise,
    required this.trackObjects,
    required this.trackUsage,
    required this.trackCoverage,
    required this.trackOrigin,
  }) {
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
        if (!seen.add(key) || _keyScalar(type, key) == null) {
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
  final bool checkKeys;
  final bool advise;
  final bool trackObjects;
  final objects = <CacheObject>{};
  final bool trackUsage;
  final bool trackCoverage;
  final bool trackOrigin;
  final inserted = <(String, String, String)>{};
  final reserved = <String>{};
  final risks = <(String, String, String), CacheSelectionRisk>{};
  final advice = <(String, String, String), CacheKeyAdvice>{};
  final coverage = <(String, String, String), CacheKeyCoverage>{};

  // One definition can be reached from thousands of response paths. Keep
  // schema metadata and directive scans proportional to declarations.
  final declarations =
      Map<
        FieldDefinitionNode,
        ({
          bool deprecated,
          String file,
          int line,
          int column,
          bool convertedSdl,
        })
      >.identity();
  int _expandedLength = 0;

  // A shared interface risk applies to all its members. Merged paths can
  // reach a declaration repeatedly, so keep the strongest finding.
  void recordMissing(String path, String owner, String key, bool conflict) {
    for (final member in schema.possibleTypes(owner)) {
      final id = (path, member, key);
      final row = coverage[id]!;
      if (row.conflict || (row.missing && !conflict)) continue;
      coverage[id] = (usage: row.usage, missing: true, conflict: conflict);
    }
  }

  // A single alias can be repeated in every descendant's path. Likewise,
  // a configured key or a type name may be printed at many selection sites.
  void chargeText(int length) {
    _expandedLength += length;
    if (_expandedLength > 16 * 1024 * 1024) {
      fail('Expanded cache names and paths exceed 16,777,216 characters.');
    }
  }

  String? _keyScalar(String type, String key) {
    final field = schema.fields[type]?[key];
    if (field == null ||
        field.type is! NamedTypeNode ||
        schema.argumentsOf(field).requiredNames.isNotEmpty) {
      return null;
    }
    final name = baseType(field.type);
    return schema.isScalar(name) ? name : null;
  }

  // Classify the declaration before applying a configured key or opt-out.
  ({String scalar, bool custom})? _id(String type) {
    final scalar = _keyScalar(type, 'id');
    if (scalar == null) return null;
    if (const {'ID', 'Int', 'String'}.contains(scalar)) {
      return (scalar: scalar, custom: false);
    }
    if (schema.isCustomScalar(scalar)) {
      return (scalar: scalar, custom: true);
    }
    return null;
  }

  List<String> keys(String type) {
    if (overrides[type] case final fields?) return fields;
    return _id(type)?.custom == false ? const ['id'] : const [];
  }

  String? customId(String type) {
    if (overrides.containsKey(type)) return null;
    final id = _id(type);
    return id != null && id.custom ? id.scalar : null;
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

  void _recordKeyUsage(String type, String path, {bool shared = false}) {
    final cache = this.cache!;
    void record(String key, String scalar, String policy) {
      final id = (path, type, key);
      if (cache.coverage.containsKey(id)) return;
      final field = schema.fields[type]![key]!;
      final declaration = cache.declarations.putIfAbsent(field, () {
        final position = sourcePosition(field.name);
        cache.chargeText(
          type.length +
              key.length +
              scalar.length +
              policy.length +
              position.file.length,
        );
        return (
          deprecated: schema.isDeprecated(field.directives),
          file: position.file,
          line: position.line,
          column: position.column,
          convertedSdl: position.convertedSdl,
        );
      });
      if (shared && !declaration.deprecated) return;
      cache.chargeText(_operation.length + _kind.length + path.length);
      final usage = (
        operation: _operation,
        kind: _kind,
        path: path,
        type: type,
        field: key,
        scalar: scalar,
        policy: policy,
        deprecated: declaration.deprecated,
        file: declaration.file,
        line: declaration.line,
        column: declaration.column,
        convertedSdl: declaration.convertedSdl,
      );
      cache.coverage[id] = (usage: usage, missing: false, conflict: false);
    }

    final fields = cache.overrides[type];
    if (fields != null && fields.isNotEmpty) {
      _chargeCache(fields.length);
      for (final key in fields) {
        record(key, cache._keyScalar(type, key)!, 'configured');
      }
      return;
    }
    if (cache._id(type) case final id?) {
      final policy = id.custom ? 'candidate' : 'default';
      record(
        'id',
        id.scalar,
        shared
            ? 'shared'
            : fields == null
            ? policy
            : 'disabled',
      );
    }
  }

  void _checkCache(
    String type,
    String path,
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
        final one = (
          set: source.set,
          owner: source.owner,
          conditional: false,
          at: source.at,
        );
        _checkCache(type, path, _collect(type, [one]), [one]);
      }
      return;
    }

    void checkKey(String owner, String key, {String? suggestedScalar}) {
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
      if (suggestedScalar != null || !policy.add) {
        if (policy.trackCoverage && key != '__typename') {
          policy.recordMissing(path, owner, key, conflict != null);
        }
        // Coverage alone needs no diagnostic text or source positions.
        final report = suggestedScalar != null
            ? policy.advise
            : policy.checkKeys;
        if (!report) return;
        final id = (path, owner, key);
        if (policy.risks[id]?.conflict == true ||
            policy.advice[id]?.conflict == true) {
          return;
        }
        final position = sourcePosition(conflict ?? target.at);
        policy.chargeText(
          _operation.length +
              path.length +
              owner.length +
              key.length +
              (suggestedScalar?.length ?? 0) +
              position.file.length,
        );
        if (suggestedScalar != null) {
          policy.advice[id] = (
            operation: _operation,
            path: path,
            type: owner,
            field: key,
            scalar: suggestedScalar,
            file: position.file,
            line: position.line,
            column: position.column,
            conflict: conflict != null,
          );
          return;
        }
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
      if (policy.trackOrigin && key != '__typename') {
        // A shared interface selection supplies each concrete reader.
        for (final member in schema.possibleTypes(owner)) {
          policy.inserted.add((path, member, key));
        }
        if (_abstract(owner)) policy.inserted.add((path, owner, key));
      }
      policy.chargeText(key.length);
      final field = FieldNode(
        name: NameNode(value: key, span: target.at.span),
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
          _scope(target.owner, condition, spread: target.at);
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

    if (policy.checkKeys &&
        !sources.any((s) => !s.conditional && wire.selectsTypeName(s.set))) {
      checkKey(type, '__typename');
    }
    if (root) return;

    final members = schema.sortedPossibleTypes(type);
    _chargeCache(members.length);
    if (policy.trackObjects) {
      for (final member in members) {
        if (policy.objects.add((
          operation: _operation,
          kind: _kind,
          path: path,
          type: member,
        ))) {
          policy.chargeText(
            _operation.length + _kind.length + path.length + member.length,
          );
        }
      }
    }
    if (policy.trackUsage) {
      for (final member in members) {
        _recordKeyUsage(member, path);
      }
    }
    if (policy.advise || policy.trackCoverage) {
      for (final member in members) {
        if (policy.customId(member) case final scalar?) {
          checkKey(member, 'id', suggestedScalar: scalar);
        }
      }
    }
    // Interface fields can be deprecated independently of their concrete
    // implementations. Include the declaration used by an explicit selection.
    if (policy.trackUsage) {
      for (final field in grouped.fields['id'] ?? const <_Occurrence>[]) {
        if (field.node.name.value == 'id' &&
            field.node.alias == null &&
            field.node.arguments.isEmpty &&
            _abstract(field.owner)) {
          _recordKeyUsage(field.owner, path, shared: true);
        }
      }
    }
    if (!policy.checkKeys && !policy.trackCoverage) return;
    // Select a shared interface id directly when no implementation has
    // opted out and no fragment already provides it for a subset of members.
    final commonId =
        _abstract(type) &&
        policy.keys(type).isNotEmpty &&
        !grouped.fields.containsKey('id') &&
        members.every((member) => policy.keys(member).contains('id'));
    if (commonId) {
      if (policy.trackUsage && policy.add) {
        _recordKeyUsage(type, path, shared: true);
      }
      checkKey(type, 'id');
    }
    for (final member in members) {
      for (final key in policy.keys(member)) {
        if (commonId && key == 'id') continue;
        checkKey(member, key);
      }
    }
  }
}
