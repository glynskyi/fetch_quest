import 'dart:convert';
import 'dart:io';

// Pipe "validate --json --audit-scalars" here. Only emit a complete baseline.
Future<void> main() async {
  try {
    final report = await stdin.transform(utf8.decoder).join();
    scalarBaseline(report).forEach(stdout.writeln);
  } on FormatException {
    // A JSON parser error can include the original input.
    stderr.writeln('Expected a valid version 1 detailed scalar audit.');
    exitCode = 1;
  }
}

final _name = RegExp(r'^[_a-zA-Z]\w*$');
final _path = RegExp(
  r'^([_a-zA-Z]\w*)\.\$([_a-zA-Z]\w*)(?:\[\]|\.[_a-zA-Z]\w*)*$',
);

/// Sort by operation-qualified path and scalar for a line-by-line diff.
List<String> scalarBaseline(String report) {
  if (jsonDecode(report)
      case {
        'version': final int version,
        'status': 'valid',
        'scalarAudit': {
          'riskCount': final int count,
          'findings': final List<Object?> findings,
        },
      }
      when version == 1 && count == findings.length) {
    final rows = findings.map(_row).toSet();
    if (rows.length == count) return rows.toList()..sort();
  }
  throw const FormatException();
}

String _row(Object? finding) {
  if (finding case {
    'operation': final String operation,
    'variable': final String variable,
    'path': final String path,
    'scalar': final String scalar,
  }) {
    final match = _path.firstMatch(path);
    if (match != null &&
        match[1] == operation &&
        match[2] == variable &&
        _name.hasMatch(scalar)) {
      return '$path $scalar';
    }
  }
  throw const FormatException();
}
