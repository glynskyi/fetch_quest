import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:source_span/source_span.dart';

DocumentNode parseSource(String source, String path) {
  try {
    return parseString(source, url: Uri.file(path));
  } on SourceSpanException catch (error) {
    fail(error.message, span: error.span, path: path);
  } on RangeError {
    // The gql lexer can construct an out-of-bounds diagnostic span for a
    // truncated Unicode escape at EOF.
    fail('Invalid or truncated GraphQL source.', path: path);
  } on FormatException catch (error) {
    fail(error.message, path: path);
  }
}

Never fail(String message, {NameNode? at, SourceSpan? span, String? path}) {
  final location = (span ?? at?.span)?.start;
  if (location != null) {
    final file = location.sourceUrl?.toFilePath() ?? path;
    throw FormatException(
      '${file ?? 'GraphQL'}:${location.line + 1}:${location.column + 1}: $message',
    );
  }
  throw FormatException(path == null ? message : '$path: $message');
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
