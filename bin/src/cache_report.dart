part of 'validation.dart';

/// A conflict is one of the missing paths, not an additional path.
final class _OperationCounts {
  int count = 0;
  int missing = 0;
  int conflicts = 0;
  int disabled = 0;
  int inserted = 0;
  int selected = 0;
  bool origins = false;

  void add(CacheKeyCoverage item) {
    count++;
    if (item.missing) missing++;
    if (item.conflict) conflicts++;
  }

  String get description {
    final paths = count == 1 ? '1 path' : '$count paths';
    final blocked = conflicts == 1 ? '1 conflict' : '$conflicts conflicts';
    final sources = origins
        ? ', $selected selected, $inserted inserted, $disabled disabled'
        : '';
    return '$paths, $missing missing, $blocked$sources';
  }
}

/// One entry per schema field, independent of how many paths or
/// operations select the object. Only --cache-operations needs the full list.
final class _KeySummary(this.info) {
  final CacheKeyUsage info;
  final operations = <(String, String), _OperationCounts>{};

  bool get deprecatedKey =>
      info.deprecated &&
      (info.policy == 'configured' ||
          info.policy == 'default' ||
          info.policy == 'shared');

  String get location {
    final file = _safeFile(info.file) ?? 'schema';
    final suffix = info.convertedSdl ? ' (converted SDL)' : '';
    return '$file$suffix:${info.line}:${info.column}';
  }

  Map<String, Object> get metadata => {
    'scalar': info.scalar,
    'deprecated': info.deprecated,
    'schema': {
      'file': ?_safeFile(info.file),
      'line': info.line,
      'column': info.column,
      if (info.convertedSdl) 'convertedSdl': true,
    },
  };

  Map<String, Object> get definition => {
    'type': info.type,
    'field': info.field,
    'policy': info.policy,
    ...metadata,
  };

  Map<String, Object> toJson() => {
    ...definition,
    'operations': [
      for (final MapEntry(key: (name, kind), value: counts)
          in operations.entries)
        {
          'operation': name,
          'kind': kind,
          'count': counts.count,
          'missingCount': counts.missing,
          'conflictCount': counts.conflicts,
          if (counts.origins) ...{
            'selectedCount': counts.selected,
            'insertedCount': counts.inserted,
            'disabledCount': counts.disabled,
          },
        },
    ],
  };

  String get description {
    final names = operations.entries.map((entry) {
      final (name, kind) = entry.key;
      return '$kind $name (${entry.value.description})';
    });
    final warning = info.deprecated ? ', deprecated' : '';
    return '${info.type}.${info.field} (${info.scalar}, ${info.policy}$warning) '
        'at $location: ${names.join(', ')}.';
  }
}

final class _CacheReport(ArgResults command, this._warn) {
  static _CacheReport? from(ArgResults command, void Function(String) warn) =>
      const [
        'audit-cache',
        'group-cache',
        'cache-operations',
        'cache-origins',
        'fail-on-disabled-cache-key',
        'fail-on-cache-risk',
        'fail-on-cache-advice',
        'fail-on-deprecated-cache-key',
      ].any(command.flag)
      ? _CacheReport(command, warn)
      : null;

  final void Function(String) _warn;
  final bool _json = command.flag('json');
  final bool _group = command.flag('group-cache');
  final bool _origins =
      command.flag('cache-origins') ||
      command.flag('fail-on-disabled-cache-key');
  final bool _listOperations = command.flag('cache-operations');
  bool get _operations => _origins || _listOperations;
  final bool _strictDisabled = command.flag('fail-on-disabled-cache-key');
  final Set<String> _allowed = command
      .multiOption('allow-disabled-cache-key')
      .toSet();
  var _disabled = 0;
  final _unreviewed = <String>{};
  final bool _strict = command.flag('fail-on-cache-risk');
  final bool _strictAdvice = command.flag('fail-on-cache-advice');
  final bool _strictDeprecated = command.flag('fail-on-deprecated-cache-key');
  final _keys = <(String, String), _KeySummary>{};
  final _findings = <CacheSelectionRisk>[];
  final _advice = <CacheKeyAdvice>[];
  final _groups = <(String, String), _CacheGroup>{};
  final _adviceGroups = <(String, String), _CacheGroup>{};
  var _riskCount = 0;
  var _adviceCount = 0;

  String get status {
    if (_strict && _riskCount > 0) return 'cacheRisk';
    if (_strictAdvice && _adviceCount > 0) return 'cacheAdvice';
    if (_strictDeprecated && _keys.values.any((key) => key.deprecatedKey)) {
      return 'deprecatedCacheKey';
    }
    if (_strictDisabled && _unreviewed.isNotEmpty) return 'disabledCacheKey';
    return 'valid';
  }

  String get summary {
    final review = _adviceCount == 0
        ? ''
        : ', ${_count(_adviceCount, 'custom ID')} to review';
    final deprecated = _keys.values.where((key) => key.deprecatedKey).length;
    final legacy = deprecated == 0
        ? ''
        : ', ${_count(deprecated, 'deprecated key')}';
    return 'Cache audit: ${_count(_riskCount, 'risk')}$review$legacy.';
  }

  static String _count(int value, String noun) =>
      '$value $noun${value == 1 ? '' : 's'}';

  void usage(CacheKeyUsage item) {
    if (item.policy == 'candidate' || item.deprecated) {
      _keys[(item.type, item.field)] ??= _KeySummary(item);
    }
  }

  void origin(CacheKeyCoverage item, CacheKeyOrigin origin) {
    final usage = item.usage;
    coverage(item);
    final counts = _keys[(usage.type, usage.field)]!
        .operations[(usage.operation, usage.kind)]!;
    counts.origins = true;
    switch (origin) {
      case CacheKeyOrigin.selected:
        counts.selected++;
      case CacheKeyOrigin.inserted:
        counts.inserted++;
      case CacheKeyOrigin.missing:
        break;
      case CacheKeyOrigin.disabled:
        counts.disabled++;
        _disabled++;
        if (!_allowed.contains(usage.type)) _unreviewed.add(usage.type);
    }
  }

  void coverage(CacheKeyCoverage item) {
    final usage = item.usage;
    final key = _keys[(usage.type, usage.field)] ??= _KeySummary(usage);
    final operation = (usage.operation, usage.kind);
    (key.operations[operation] ??= _OperationCounts()).add(item);
  }

  void advice(CacheKeyAdvice item) {
    _adviceCount++;
    final id = (item.type, item.field);
    final key = _keys[id]!;
    if (_group) {
      (_adviceGroups[id] ??= _CacheGroup(key)).add(_selection(item));
    } else if (_json) {
      _advice.add(item);
    } else {
      _warn('${_location(_selection(item))} ${_review(key, item.conflict)}');
    }
  }

  void risk(CacheSelectionRisk item) {
    _riskCount++;
    if (_group) {
      (_groups[(item.type, item.field)] ??= _CacheGroup()).add(item);
    } else if (_json) {
      _findings.add(item);
    } else {
      final hint = item.conflict
          ? 'Rename the conflicting alias or remove incompatible arguments.'
          : 'Select ${item.field} unconditionally or enable add_cache_keys.';
      _warn(
        '${_location(item)} (${item.type}) needs ${item.field} for caching. $hint',
      );
    }
  }

  void printWarnings() {
    if (_strictDisabled) {
      for (final type in _unreviewed) {
        _warn('$type.id is disabled and is outside the reviewed cache policy.');
      }
    }
    for (final key in _keys.values) {
      if (_operations) _warn(key.description);
      if (key.deprecatedKey) {
        _warn(
          '${key.location}: ${key.info.type}.${key.info.field} is a deprecated cache key. Review the store policy.',
        );
      }
    }
    for (final group in _groups.values.followedBy(_adviceGroups.values)) {
      final item = group.examples.first;
      final conflicts = group.conflicts == 0
          ? ''
          : ', ${_count(group.conflicts, 'conflict')}';
      final label = group.key == null ? 'missing' : 'needs review';
      final hint = switch (group.key) {
        final key? => _review(key, group.conflicts > 0),
        null when group.conflicts > 0 =>
          'Resolve conflicting selections before adding keys.',
        null =>
          'Select ${item.field} unconditionally or enable add_cache_keys.',
      };
      _warn(
        '${item.type}.${item.field} $label at ${_count(group.count, 'path')}$conflicts. $hint '
        'Examples: ${group.examples.map(_location).join(', ')}.',
      );
    }
  }

  Object encode(Object? value) => switch (value) {
    CacheSelectionRisk risk => _detail(risk),
    CacheKeyAdvice item => {
      ..._detail(_selection(item)),
      ..._keys[(item.type, item.field)]!.metadata,
    },
    _CacheGroup group => group.toJson(),
    _KeySummary key => key.toJson(),
    _ => throw StateError('Unexpected cache report item'),
  };

  Map<String, Object> toJson() {
    final deprecated = _keys.values.where((key) => key.deprecatedKey);
    return {
      'riskCount': _riskCount,
      if (_group) 'groups': _groups.values.toList() else 'findings': _findings,
      if (_adviceCount > 0 || _group || _operations || _strictAdvice) ...{
        'adviceCount': _adviceCount,
        if (_group)
          'adviceGroups': _adviceGroups.values.toList()
        else
          'advice': _advice,
      },
      if (deprecated.isNotEmpty)
        'deprecatedKeys': [for (final key in deprecated) key.definition],
      if (_origins) 'disabledCount': _disabled,
      if (_strictDisabled) 'unreviewedTypes': _unreviewed.toList()..sort(),
      if (_operations) 'keys': _keys.values.toList(),
    };
  }
}

CacheSelectionRisk _selection(CacheKeyAdvice item) => (
  type: item.type,
  field: item.field,
  operation: item.operation,
  path: item.path,
  file: item.file,
  line: item.line,
  column: item.column,
  conflict: item.conflict,
);

String _location(CacheSelectionRisk risk) =>
    '${_safeFile(risk.file) ?? 'document'}:${risk.line}:${risk.column}: ${risk.path}';

String _review(_KeySummary keyInfo, bool conflict) {
  final info = keyInfo.info;
  final type = info.type;
  if (info.deprecated) {
    return '$type.id is deprecated at ${keyInfo.location} (scalar ${info.scalar}). '
        '${conflict ? 'Resolve the conflicting selection first. ' : ''}'
        'Review its replacement before configuring cache_keys.';
  }
  // A GraphQL name can be a YAML boolean or null.
  final key = switch (type.toLowerCase()) {
    'true' || 'false' || 'null' => '"$type"',
    _ => type,
  };
  return '$type.id uses the custom scalar ${info.scalar} at ${keyInfo.location}. '
      '${conflict ? 'Resolve the conflicting selection first. ' : ''}'
      'If the store uses this ID, set cache_keys: {$key: [id]}. '
      'Use $key: [] to opt out.';
}

Map<String, Object> _detail(CacheSelectionRisk risk) => {
  'operation': risk.operation,
  'path': risk.path,
  'type': risk.type,
  'field': risk.field,
  'conflict': risk.conflict,
  'file': ?_safeFile(risk.file),
  'line': risk.line,
  'column': risk.column,
};

final class _CacheGroup([this.key]) {
  final _KeySummary? key;
  int count = 0;
  int conflicts = 0;
  final examples = <CacheSelectionRisk>[];

  void add(CacheSelectionRisk risk) {
    count++;
    if (risk.conflict) conflicts++;
    if (examples.length < 3) {
      examples.add(risk);
    } else if (risk.conflict && conflicts == 1) {
      // A late conflict can prevent automatic insertion. Keep its location.
      examples.last = risk;
    }
  }

  Map<String, Object> toJson() => {
    'type': examples.first.type,
    'field': examples.first.field,
    if (key case final k?) ...k.metadata,
    'count': count,
    'conflictCount': conflicts,
    'examples': examples,
  };
}
