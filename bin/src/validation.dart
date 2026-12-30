import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:fetch_quest/generator.dart';
import 'package:fetch_quest/src/validation_failure.dart';
import 'package:path/path.dart' as p;

typedef ScalarLocation = ({int line, int column})? Function(String name);

/// Collects only the diagnostics needed by the selected output format.
final class ValidationReport {
  ValidationReport(ArgResults command, this._warn)
    : json = command.flag('json'),
      _group = command.flag('group-scalars'),
      _auditCache =
          command.flag('audit-cache') || command.flag('fail-on-cache-risk'),
      _strictCache = command.flag('fail-on-cache-risk'),
      _strict = command.flag('fail-on-scalar-risk'),
      _requested = command.flag('audit-scalars');

  final void Function(String) _warn;
  final bool json;
  List<String> inputPaths = const [];
  final bool _group;
  final bool _strict;
  final bool _requested;
  final bool _auditCache;
  final bool _strictCache;
  final _cacheFindings = <CacheSelectionRisk>[];
  var _cacheRisks = 0;

  void Function(CacheSelectionRisk)? get onCacheRisk =>
      _auditCache ? _recordCache : null;

  void _recordCache(CacheSelectionRisk risk) {
    _cacheRisks++;
    if (json) {
      _cacheFindings.add(risk);
      return;
    }
    final file = _safeFile(risk.file) ?? 'document';
    final advice = risk.conflict
        ? 'Rename the conflicting alias before selecting ${risk.field}.'
        : 'Select ${risk.field} unconditionally or enable add_cache_keys.';
    _warn(
      '$file:${risk.line}:${risk.column}: ${risk.path} (${risk.type}) needs ${risk.field} for caching. $advice',
    );
  }

  bool get _audit => _requested || _strict || _group;

  final _warnings = <String>[];
  final _groups = <String, _Group>{};
  final _findings = <ScalarEncodingRisk>[];
  var _risks = 0;

  void warning(String message) {
    if (json) {
      _warnings.add(message);
    } else {
      _warn(message);
    }
  }

  String? _mappingFile;
  bool _relativeBasename = false;
  late final ScalarLocation _locate;

  // Detailed text warnings are emitted as each risk is discovered.
  void Function(ScalarEncodingRisk)? audit(
    String? mappingFile,
    ScalarLocation locate,
  ) {
    if (!_audit) return null;
    final label = _safeFile(mappingFile);
    _mappingFile = label;
    // A shortened absolute path can have the same label as a root-level file.
    _relativeBasename =
        label != null &&
        !label.contains('/') &&
        mappingFile != null &&
        !p.windows.isAbsolute(mappingFile) &&
        p.normalize(mappingFile) == label;
    _locate = locate;
    return _record;
  }

  String _prefixFor(String scalar) {
    final location = _locate(scalar);
    final file = _mappingFile ?? 'scalar mapping';
    return location == null
        ? '$file: '
        : '$file:${location.line}:${location.column}: ';
  }

  void _record(ScalarEncodingRisk risk) {
    _risks++;
    if (_group) {
      (_groups[risk.scalar] ??= _Group()).add(risk.path);
    } else if (json) {
      _findings.add(risk);
    } else {
      _warn(
        '${_prefixFor(risk.scalar)}${risk.path} accepts a null result from the ${risk.scalar} encoder. '
        'Consider rejectNullEncoding: true for ${risk.scalar}.',
      );
    }
  }

  void finish(ValidationSummary summary) {
    final status = switch ((
      _strict && _risks > 0,
      _strictCache && _cacheRisks > 0,
    )) {
      (true, _) => 'scalarRisk',
      (false, true) => 'cacheRisk',
      (false, false) => 'valid',
    };
    if (status != 'valid') exitCode = 1;
    if (json) {
      _writeJson(status, summary: summary);
      return;
    }
    String count(int value, String noun) =>
        '$value $noun${value == 1 ? '' : 's'}';
    for (final MapEntry(key: scalar, value: group) in _groups.entries) {
      _warn(
        '${_prefixFor(scalar)}$scalar accepts a null encoder result at '
        '${count(group.count, 'position')} (e.g. ${group.paths.join(', ')}). '
        'Consider rejectNullEncoding: true for $scalar.',
      );
    }
    stdout.writeln(
      'Validated ${count(summary.operationCount, 'operation')} and '
      '${count(summary.fragmentCount, 'fragment')} in '
      '${count(summary.documentCount, 'file')}.',
    );
    if (_auditCache) {
      stdout.writeln('Cache audit: ${count(_cacheRisks, 'risk')}.');
    }
    if (_audit) stdout.writeln('Scalar audit: ${count(_risks, 'risk')}.');
  }

  void writeFailure(ValidationFailure error) {
    // Introspection warnings carry the schema filename as a prefix.
    // Use the same safe label on failures without exposing a raw path.
    for (var i = 0; i < _warnings.length; i++) {
      for (final path in inputPaths) {
        if (!_warnings[i].startsWith('$path: ')) continue;
        final label = _safeFile(path) ?? 'schema';
        _warnings[i] = _warnings[i].replaceFirst('$path: ', '$label: ');
        break;
      }
    }
    _writeJson(
      error.code == ValidationCode.inputError ? 'inputError' : 'invalid',
      error: error,
    );
  }

  void _writeJson(
    String status, {
    ValidationSummary? summary,
    ValidationFailure? error,
  }) {
    Map<String, Object> mapping(String scalar) {
      final location = _locate(scalar);
      return {
        'scalar': scalar,
        'file': ?_mappingFile,
        'line': ?location?.line,
        'column': ?location?.column,
      };
    }

    // Keep the compact records until validation succeeds. Convert each one
    // on demand, without building a second list or a report-sized String.
    Object encodeRisk(Object? value) {
      if (value is CacheSelectionRisk) {
        return {
          'operation': value.operation,
          'path': value.path,
          'type': value.type,
          'field': value.field,
          'conflict': value.conflict,
          'file': ?_safeFile(value.file),
          'line': value.line,
          'column': value.column,
        };
      }
      final risk = value as ScalarEncodingRisk;
      return {...mapping(risk.scalar), ..._position(risk.path)};
    }

    final encoder = JsonUtf8Encoder(null, encodeRisk, 64 * 1024);
    encoder.startChunkedConversion(_JsonLine()).add({
      'version': 1,
      'status': status,
      if (error != null)
        'error': {
          'code': error.code.name,
          'file': ?_safeFile(error.file),
          'line': ?error.line,
          'column': ?error.column,
          if (error.convertedSdl) 'convertedSdl': true,
          'owner': ?error.owner,
          'scalar': ?error.scalar,
        },
      'summary': summary == null
          ? null
          : {
              'operationCount': summary.operationCount,
              'fragmentCount': summary.fragmentCount,
              'documentCount': summary.documentCount,
            },
      'metadataWarnings': _warnings,
      if (_auditCache)
        'cacheAudit': summary == null
            ? null
            : {'riskCount': _cacheRisks, 'findings': _cacheFindings},
      'scalarAudit': !_audit || summary == null
          ? null
          : {
              'mappingFile': _mappingFile,
              if (_group && _relativeBasename) 'mappingFileIsRelative': true,
              'riskCount': _risks,
              if (_group)
                'groups': [
                  for (final entry in _groups.entries)
                    {
                      ...mapping(entry.key),
                      'count': entry.value.count,
                      'examples': entry.value.paths.map(_position).toList(),
                      'suggestion': {'rejectNullEncoding': true},
                    },
                ]
              else
                'findings': _findings,
            },
    });
  }
}

// JsonUtf8Encoder closes its sink after one object. Terminate the line
// without closing stdout or relying on the platform's text encoding.
final class _JsonLine implements Sink<List<int>> {
  @override
  void add(List<int> bytes) => stdout.add(bytes);

  @override
  void close() => stdout.add(const [0x0a]);
}

// Allow ordinary filenames, including international letters and spaces.
// Exclude control characters, URL parameters and credential-like strings.
final _fileLabel = RegExp(r'^[\p{L}\p{M}\p{N} ./_+-]+$', unicode: true);
final _driveRelative = RegExp(r'^[a-zA-Z]:(?![/\\])');

String? _safeFile(String? path) {
  // A drive-relative path depends on the working directory of that drive.
  if (path == null || path.isEmpty || _driveRelative.hasMatch(path)) {
    return null;
  }
  // POSIX normalization can collapse a Windows drive followed by "..".
  final normalized = p.posix.normalize(path.replaceAll('\\', '/'));
  final file =
      // On POSIX a literal backslash can name a different file from a slash.
      (!Platform.isWindows && path.contains('\\')) ||
          p.windows.isAbsolute(path) ||
          p.windows.isAbsolute(normalized) ||
          p.posix.isAbsolute(normalized) ||
          normalized.startsWith('../')
      ? p.posix.basename(normalized)
      : normalized;
  if (file == '/' ||
      file == '.' ||
      file == '..' ||
      !_fileLabel.hasMatch(file)) {
    return null;
  }
  return file;
}

// The audit path always starts with the GraphQL identifiers Operation.$variable.
// Extract just this prefix, excluding list markers and input field names.
final _prefix = RegExp(r'^(\w+)\.\$(\w+)');

Map<String, String> _position(String path) {
  final names = _prefix.firstMatch(path)!;
  return {'operation': names[1]!, 'variable': names[2]!, 'path': path};
}

final class _Group {
  var count = 0;
  final paths = <String>[];

  void add(String path) {
    count++;
    if (paths.length < 3) paths.add(path);
  }
}
