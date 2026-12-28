import 'dart:convert';
import 'dart:io';

// Pipe "validate --group-scalars --json" here with Bash pipefail enabled.
Future<void> main() async {
  try {
    final report = await stdin.transform(utf8.decoder).join();
    stdout.encoding = utf8;
    scalarAnnotations(report).forEach(stdout.writeln);
  } on FormatException {
    // Parser diagnostics may contain the input, including workflow commands.
    stderr.writeln('Expected a complete version 1 grouped scalar audit.');
    exitCode = 1;
  }
}

/// Validate the entire report before writing the first workflow command.
List<String> scalarAnnotations(String report) {
  final data = jsonDecode(report);
  if (data
      case {
        'version': int version,
        'status': String status,
        'summary': {
          'operationCount': int operations,
          'fragmentCount': int fragments,
          'documentCount': int documents,
        },
        'metadataWarnings': List<Object?> warnings,
        'scalarAudit': Map<String, Object?> audit,
      }
      when version == 1 &&
          (status == 'valid' || status == 'scalarRisk') &&
          operations >= 0 &&
          fragments >= 0 &&
          documents >= 0 &&
          warnings.every((warning) => warning is String) &&
          !data.containsKey('error') &&
          !audit.containsKey('findings')) {
    return _annotations(audit, strict: status == 'scalarRisk');
  }
  throw const FormatException();
}

List<String> _annotations(Map<String, Object?> audit, {required bool strict}) {
  if (audit
      case {
        'mappingFile': String? file,
        'riskCount': int total,
        'groups': List<Object?> groups,
      }
      when total >= 0 && (!strict || total > 0)) {
    if (file != null && !_safeLabel(file)) throw const FormatException();
    final severity = strict ? 'error' : 'warning';
    final annotations = <String>[];
    final scalars = <String>{};
    final paths = <String>{};
    var remaining = total;
    for (final group in groups) {
      if (group
          case {
            'scalar': String scalar,
            'count': int count,
            'suggestion': {'rejectNullEncoding': true},
            'examples': List<Object?> examples,
          }
          when _name.hasMatch(scalar) &&
              scalars.add(scalar) &&
              count > 0 &&
              count <= remaining &&
              examples.length == (count < 3 ? count : 3)) {
        final location = _location(group, file);
        final samples = examples.map((example) => _path(example, paths));
        final positions = count == 1 ? '1 position' : '$count positions';
        annotations.add(
          '::$severity$location::$scalar accepts a null encoder result at '
          '$positions (e.g. ${samples.join(', ')}). '
          'Consider rejectNullEncoding: true.',
        );
        remaining -= count;
      } else {
        throw const FormatException();
      }
    }
    if (remaining == 0) return annotations;
  }
  throw const FormatException();
}

// Exclude workflow delimiters, percent escapes, controls and path traversal.
final _label = RegExp(r'^[\p{L}\p{M}\p{N} ./_+-]+$', unicode: true);

bool _safeLabel(String file) =>
    _label.hasMatch(file) &&
    file
        .split('/')
        .every(
          (part) =>
              part.isNotEmpty &&
              part == part.trim() &&
              part != '.' &&
              part != '..',
        );

String _location(Map<Object?, Object?> group, String? file) {
  if (group.containsKey('file') && group['file'] != file) {
    throw const FormatException();
  }
  final target = file == null ? '' : ' file=$file';
  // Older version 1 reports only identify the mapping file.
  if (!group.containsKey('line') && !group.containsKey('column')) return target;
  if (group case {'line': int line, 'column': int column}
      when line > 0 && column > 0) {
    return file == null ? '' : '$target,line=$line,col=$column';
  }
  throw const FormatException();
}

final _name = RegExp(r'^[_a-zA-Z]\w*$');
final _input = RegExp(
  r'^([_a-zA-Z]\w*)\.\$([_a-zA-Z]\w*)(?:\[\]|\.[_a-zA-Z]\w*)*$',
);

String _path(Object? example, Set<String> seen) {
  if (example case {
    'operation': String operation,
    'variable': String variable,
    'path': String path,
  }) {
    final match = _input.firstMatch(path);
    if (match != null &&
        match[1] == operation &&
        match[2] == variable &&
        seen.add(path)) {
      return path;
    }
  }
  throw const FormatException();
}
