import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/config.dart';
import 'package:fetch_quest/generator.dart';

/// Compare only manifests that feed one store. Match concrete types, even
/// across different local snapshots. Never write generated files or print
/// operation arguments, paths on disk or codec values.
Future<int> checkCache(
  List<String> manifests,
  Future<FetchQuestProject> Function(String) load, {
  required bool json,
  required List<String> expectedTypes,
}) async {
  final byType = SplayTreeMap<String, List<_Selection>>();
  for (final (index, manifest) in manifests.indexed) {
    final number = index + 1;
    try {
      final project = await load(manifest);
      final objects = <(String, String), _Selection>{};
      final missingTypeNames = <String>{};
      project.validate(
        onCacheObject: (object) {
          objects[(object.path, object.type)] = _Selection(number, object);
        },
        onCacheKeyOrigin: (coverage, origin) {
          final usage = coverage.usage;
          // A deprecated shared interface declaration is advice, not a
          // second identity for the concrete response object.
          if (usage.policy == 'shared') return;
          final row = objects[(usage.path, usage.type)]!;
          if (origin == CacheKeyOrigin.disabled) {
            row.disabled = true;
            return;
          }
          row.fields[usage.field] = usage.scalar;
          if (coverage.missing) row.missing.add(usage.field);
          if (coverage.conflict) row.conflicts.add(usage.field);
        },
        onCacheRisk: (risk) {
          if (risk.field == '__typename') missingTypeNames.add(risk.path);
        },
      );
      for (final row in objects.values) {
        if (row.fields.isNotEmpty &&
            missingTypeNames.contains(row.object.path)) {
          row.missing.add('__typename');
        }
        (byType[row.object.type] ??= []).add(row);
      }
    } on Object catch (error) {
      if (error is! FormatException && error is! FileSystemException) rethrow;
      if (json) {
        stdout.writeln(
          jsonEncode({
            'version': 1,
            'ok': false,
            'error': 'invalidManifest',
            'manifest': number,
          }),
        );
      } else {
        stderr.writeln(
          'Cannot check cache keys. Run fetch_quest validate --config '
          'on manifest #$number for details.',
        );
      }
      return 2;
    }
  }

  final issues = <Map<String, Object>>[];
  final compared = <String>[];
  for (final MapEntry(key: type, value: rows) in byType.entries) {
    if (!rows.any((s) => s.reader) || !rows.any((s) => !s.reader)) continue;
    // Unkeyed on both sides means embedded. A selected and an automatically
    // inserted key are equivalent. Sort composite keys by field name.
    if (!rows.any((s) => s.fields.isNotEmpty)) continue;
    compared.add(type);
    final keys = rows.first.signature;
    final different = rows.any((s) => s.signature != keys);
    final incomplete = rows.any((s) => s.missing.isNotEmpty);
    if (!different && !incomplete) continue;
    rows.sort((a, b) {
      final order = a.manifest.compareTo(b.manifest);
      return order != 0 ? order : a.object.path.compareTo(b.object.path);
    });
    issues.add({
      'type': type,
      'differentKeys': different,
      'incomplete': incomplete,
      'selections': [for (final row in rows) row.toJson()],
    });
    if (!json) {
      stderr.writeln(
        '$type has ${[if (different) 'different cache keys', if (incomplete) 'incomplete selections'].join(' and ')}.',
      );
      for (final row in rows) {
        stderr.writeln(
          '  #${row.manifest} ${row.object.kind} ${row.object.path} '
          '${row.signature}${row.missing.isEmpty ? '' : ' missing ${row.missing.join(', ')}'}',
        );
      }
    }
  }
  final missing = expectedTypes.toSet().difference(compared.toSet()).toList()
    ..sort();
  final reasons = {
    for (final type in missing) type: _missingReason(byType[type]),
  };
  final ok = issues.isEmpty && missing.isEmpty;
  if (json) {
    stdout.writeln(
      jsonEncode({
        'version': 1,
        'ok': ok,
        'comparedTypes': compared.length,
        'comparedTypeNames': compared,
        'missingExpectedTypes': missing,
        if (missing.isNotEmpty)
          'missingReasons': {
            for (final entry in reasons.entries) entry.key: entry.value.name,
          },
        'issues': issues,
      }),
    );
  } else {
    for (final name in missing) {
      stderr.writeln(
        'Expected shared cache type $name was not compared. '
        '${reasons[name]!.hint}',
      );
    }
    stdout.writeln(
      'Compared ${compared.length} shared keyed types. '
      '${issues.length} inconsistent. Queries are readers. '
      'Mutations and subscriptions are writers.',
    );
  }
  return ok ? 0 : 1;
}

enum _Reason {
  notSelected('Check the concrete type name and operation selections.'),
  readerOnly('Add a mutation or subscription selecting this type.'),
  writerOnly('Add a query selecting this type.'),
  disabled('Cache keys are explicitly disabled for this type.'),
  unkeyed('Configure a cache key for this type in both readers and writers.');

  const _Reason(this.hint);
  final String hint;
}

_Reason _missingReason(List<_Selection>? rows) {
  if (rows == null) return _Reason.notSelected;
  if (rows.every((row) => row.disabled)) return _Reason.disabled;
  if (rows.every((row) => row.reader)) return _Reason.readerOnly;
  if (rows.every((row) => !row.reader)) return _Reason.writerOnly;
  return _Reason.unkeyed;
}

final class _Selection(this.manifest, this.object) {
  final int manifest;
  final CacheObject object;
  final fields = SplayTreeMap<String, String>();
  final missing = SplayTreeSet<String>();
  final conflicts = SplayTreeSet<String>();
  bool disabled = false;

  bool get reader => object.kind == 'query';
  String get signature => fields.isNotEmpty
      ? fields.toString()
      : disabled
      ? 'disabled'
      : 'unkeyed';

  Map<String, Object> toJson() => {
    'manifest': manifest,
    'kind': object.kind,
    'operation': object.operation,
    'path': object.path,
    'fields': fields,
    'disabled': disabled,
    'missing': missing.toList(),
    'conflicts': conflicts.toList(),
  };
}
