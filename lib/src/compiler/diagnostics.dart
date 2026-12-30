import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:source_span/source_span.dart';

import '../validation_failure.dart';

({String file, int line, int column, bool convertedSdl}) sourcePosition(
  NameNode name,
) {
  final start = name.span!.start;
  final source = start.file as _Source;
  return (
    file: source.path,
    line: start.line + 1,
    column: start.column + 1,
    convertedSdl: source.convertedSdl,
  );
}

DocumentNode parseSource(
  String source,
  String path, {
  bool convertedSdl = false,
}) {
  Never syntax(String message, [SourceSpan? span]) => fail(
    message,
    code: ValidationCode.graphqlSyntax,
    span: span,
    path: path,
    convertedSdl: convertedSdl,
  );
  try {
    return parse(_Source(source, path, convertedSdl));
  } on SourceSpanException catch (error) {
    syntax(error.message, error.span);
  } on RangeError {
    // The gql lexer can construct an out-of-bounds diagnostic span for a
    // truncated Unicode escape at EOF.
    syntax('Invalid or truncated GraphQL source.');
  } on FormatException catch (error) {
    syntax(error.message);
  }
}

/// Rewrites the string literals that gql 1.0.1 decodes incorrectly. The scanner
/// still reads the original characters, so errors keep their position.
final class _Source extends SourceFile {
  _Source(this._text, this.path, this.convertedSdl)
    : super.fromString(_text, url: Uri.file(path));

  final String _text;
  final String path;
  final bool convertedSdl;

  @override
  String getText(int start, [int? end]) {
    final text = _text.substring(start, end);
    if (text.length < 2 || !text.startsWith('"')) return text;
    if (text.startsWith('"""')) return _blockString(text);
    // The parser would decode the "u0041" after an escaped backslash too.
    return text.replaceAll(r'\\', r'\u005C');
  }
}

final _newline = RegExp(r'\r\n|[\n\r]');
final _indentation = RegExp(r'[ \t]*');

// The parser strips the common indent from the opening line as well. Move that
// line down and indent it like the others, which does not change the value.
String _blockString(String literal) {
  final lines = literal.substring(3, literal.length - 3).split(_newline);
  int leading(String line) => _indentation.matchAsPrefix(line)!.end;
  if (leading(lines.first) == lines.first.length) return literal;
  int? indent;
  for (final line in lines.skip(1)) {
    final width = leading(line);
    if (width < line.length && (indent == null || width < indent)) {
      indent = width;
    }
  }
  if (indent == null || indent == 0) return literal;
  return '"""\n${' ' * indent}${literal.substring(3)}';
}

Never fail(
  String message, {
  NameNode? at,
  SourceSpan? span,
  SourceLocation? location,
  String? path,
  bool convertedSdl = false,
  ValidationCode code = ValidationCode.graphqlValidation,
  String? owner,
  String? scalar,
}) {
  location ??= (span ?? at?.span)?.start;
  if (location case FileLocation(file: _Source source)) {
    path = source.path;
    convertedSdl = source.convertedSdl;
  }
  final label = convertedSdl ? '$path (converted SDL)' : path;
  final prefix = location != null
      ? '${label ?? 'GraphQL'}:${location.line + 1}:${location.column + 1}: '
      : label == null
      ? ''
      : '$label: ';
  throw ValidationFailure(
    '$prefix$message',
    code,
    file: path,
    location: location,
    convertedSdl: convertedSdl,
    owner: owner,
    scalar: scalar,
  );
}

Map<String, T> indexByName<T>(
  Iterable<T> items,
  NameNode Function(T) key,
  String description,
) {
  final result = <String, T>{};
  for (final item in items) {
    final name = key(item);
    if (result.containsKey(name.value)) {
      fail('Duplicate $description "${name.value}".', at: name);
    }
    result[name.value] = item;
  }
  return result;
}
