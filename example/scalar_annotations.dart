import 'dart:convert';
import 'dart:io';
import 'dart:math' show max;

// Pipe "validate --group-scalars --json" here with Bash pipefail enabled.
// Or pass grouped JSON files as arguments to combine several manifests.
Future<void> main(List<String> args) async {
  try {
    final commands = args.isEmpty
        ? scalarAnnotations(await stdin.transform(utf8.decoder).join())
        : _commands(args.map((path) => File(path).readAsStringSync()));
    stdout.encoding = utf8;
    commands.forEach(stdout.writeln);
  } on IOException {
    // File errors can include sensitive paths or workflow commands.
    stderr.writeln('Could not read a grouped scalar audit.');
    exitCode = 1;
  } on FormatException {
    // Parser diagnostics may contain the input, including workflow commands.
    stderr.writeln('Expected a complete version 1 grouped scalar audit.');
    exitCode = 1;
  }
}

/// Validate the entire report before writing the first workflow command.
List<String> scalarAnnotations(String report) => _commands([report]);

List<String> _commands(Iterable<String> reports) {
  final ordered = <_Annotation>[];
  final located = <(String, String), _Annotation>{};
  for (final report in reports) {
    for (final annotation in _parse(report)) {
      if (annotation.location.mergeable) {
        final key = (annotation.location.text, annotation.scalar);
        final previous = located[key];
        if (previous != null) {
          previous.merge(annotation);
          continue;
        }
        located[key] = annotation;
      }
      ordered.add(annotation);
    }
  }
  return [for (final annotation in ordered) annotation.command];
}

typedef _Location = ({String text, bool mergeable});

final class _Annotation(
  final String scalar,
  final _Location location,
  var bool strict,
  var int count,
  final Set<String> paths,
) {
  bool lowerBound = false;

  void merge(_Annotation other) {
    strict |= other.strict;
    // Groups only sample three paths. Unseen positions might overlap.
    lowerBound |= count > paths.length || other.count > other.paths.length;
    paths.addAll(other.paths);
    count = max(paths.length, max(count, other.count));
  }

  String get command {
    final severity = strict ? 'error' : 'warning';
    final positions = count == 1 ? '1 position' : '$count positions';
    final qualifier = lowerBound ? 'at least' : 'at';
    return '::$severity${location.text}::$scalar accepts a null encoder result '
        '$qualifier $positions (e.g. ${paths.take(3).join(', ')}). '
        'Consider rejectNullEncoding: true.';
  }
}

List<_Annotation> _parse(String report) {
  final data = jsonDecode(report);
  if (data
      case {
        'version': final int version,
        'status': final String status,
        'summary': {
          'operationCount': final int operations,
          'fragmentCount': final int fragments,
          'documentCount': final int documents,
        },
        'metadataWarnings': final List<Object?> warnings,
        'scalarAudit': final Map<String, Object?> audit,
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

List<_Annotation> _annotations(
  Map<String, Object?> audit, {
  required bool strict,
}) {
  if (audit
      case {
        'mappingFile': final String? file,
        'riskCount': final int total,
        'groups': final List<Object?> groups,
      }
      when total >= 0 && (!strict || total > 0)) {
    if (file != null && !_safeLabel(file)) throw const FormatException();
    // Older reports and shortened absolute paths can share a bare filename.
    final relative = audit.containsKey('mappingFileIsRelative')
        ? audit['mappingFileIsRelative']
        : file?.contains('/') ?? false;
    if (relative is! bool || (relative && file == null)) {
      throw const FormatException();
    }
    final annotations = <_Annotation>[];
    final scalars = <String>{};
    final paths = <String>{};
    var remaining = total;
    for (final group in groups) {
      if (group
          case {
            'scalar': final String scalar,
            'count': final int count,
            'suggestion': {'rejectNullEncoding': true},
            'examples': final List<Object?> examples,
          }
          when _name.hasMatch(scalar) &&
              scalars.add(scalar) &&
              count > 0 &&
              count <= remaining &&
              examples.length == (count < 3 ? count : 3)) {
        final location = _location(group, file, relative: relative);
        final samples = examples
            .map((example) => _path(example, paths))
            .toSet();
        annotations.add(_Annotation(scalar, location, strict, count, samples));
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

_Location _location(
  Map<Object?, Object?> group,
  String? file, {
  required bool relative,
}) {
  if (group.containsKey('file') && group['file'] != file) {
    throw const FormatException();
  }
  final target = file == null ? '' : ' file=$file';
  // Older version 1 reports only identify the mapping file.
  if (!group.containsKey('line') && !group.containsKey('column')) {
    return (text: target, mergeable: false);
  }
  if (group case {'line': final int line, 'column': final int column}
      when line > 0 && column > 0) {
    return file == null
        ? (text: '', mergeable: false)
        : (text: '$target,line=$line,col=$column', mergeable: relative);
  }
  throw const FormatException();
}

final _name = RegExp(r'^[_a-zA-Z]\w*$');
final _input = RegExp(
  r'^([_a-zA-Z]\w*)\.\$([_a-zA-Z]\w*)(?:\[\]|\.[_a-zA-Z]\w*)*$',
);

String _path(Object? example, Set<String> seen) {
  if (example case {
    'operation': final String operation,
    'variable': final String variable,
    'path': final String path,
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
