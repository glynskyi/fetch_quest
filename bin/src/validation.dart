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
      _strict = command.flag('fail-on-scalar-risk'),
      _requested = command.flag('audit-scalars');

  final void Function(String) _warn;
  final bool json;
  List<String> inputPaths = const [];
  final bool _group;
  final bool _strict;
  final bool _requested;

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

  void Function(ScalarEncodingRisk)? get onScalarRisk =>
      _audit ? _record : null;

  void _record(ScalarEncodingRisk risk) {
    _risks++;
    if (_group) {
      (_groups[risk.scalar] ??= _Group()).add(risk.path);
    } else if (json) {
      _findings.add(risk);
    } else {
      _warn(
        '${risk.path} accepts a null result from the ${risk.scalar} encoder. '
        'Consider rejectNullEncoding: true for ${risk.scalar}.',
      );
    }
  }

  void finish(
    ValidationSummary summary,
    String? mappingFile,
    ScalarLocation locate,
  ) {
    final failed = _strict && _risks > 0;
    if (failed) exitCode = 1;
    if (json) {
      _writeJson(
        failed ? 'scalarRisk' : 'valid',
        summary: summary,
        mappingFile: _safeFile(mappingFile),
        locate: locate,
      );
      return;
    }
    String count(int value, String noun) =>
        '$value $noun${value == 1 ? '' : 's'}';
    for (final MapEntry(key: scalar, value: group) in _groups.entries) {
      _warn(
        '$scalar accepts a null encoder result at '
        '${count(group.count, 'position')} (e.g. ${group.paths.join(', ')}). '
        'Consider rejectNullEncoding: true for $scalar in $mappingFile.',
      );
    }
    stdout.writeln(
      'Validated ${count(summary.operationCount, 'operation')} and '
      '${count(summary.fragmentCount, 'fragment')} in '
      '${count(summary.documentCount, 'file')}.',
    );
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
    String? mappingFile,
    ScalarLocation? locate,
    ValidationFailure? error,
  }) {
    Map<String, Object> mapping(String scalar) {
      final location = locate?.call(scalar);
      return {
        'scalar': scalar,
        'file': ?mappingFile,
        'line': ?location?.line,
        'column': ?location?.column,
      };
    }

    // JSON consumers must get UTF-8 even on a legacy Windows code page.
    stdout.encoding = utf8;
    stdout.writeln(
      jsonEncode({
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
        'scalarAudit': !_audit || summary == null
            ? null
            : {
                'mappingFile': mappingFile,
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
                  'findings': [
                    for (final risk in _findings)
                      {...mapping(risk.scalar), ..._position(risk.path)},
                  ],
              },
      }),
    );
  }
}

// Allow ordinary filenames, including international letters and spaces.
// Exclude control characters, URL parameters and credential-like strings.
final _fileLabel = RegExp(r'^[\p{L}\p{M}\p{N} ./_+-]+$', unicode: true);

String? _safeFile(String? path) {
  if (path == null || path.isEmpty) return null;
  final normalized = p.posix.normalize(path.replaceAll('\\', '/'));
  final file =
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
