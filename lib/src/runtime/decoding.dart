import '../time_issue.dart';

/// A generated decoder could not read part of a GraphQL response.
///
/// In a client call this is the cause of the protocol exception. The message
/// uses the operation's response keys and indices. It never prints a response
/// value or a user-supplied codec message.
final class ResponseDecodingException extends FormatException {
  ResponseDecodingException._(
    List<Object> segments, {
    this.missing = false,
    this.scalar,
    this.cause,
  }) : path = List.unmodifiable(segments),
       super(
         missing
             ? 'Missing GraphQL response field "${segments.last}" at ${_formatPath(segments)}.'
             : 'Failed to decode ${scalar == null ? 'response' : 'scalar $scalar'} at ${_formatPath(segments)}.${timeIssueDetail(cause)}',
       );

  /// Response keys (including aliases) and zero-based list indices from data.
  final List<Object> path;

  /// A readable path, for example `books[2].authors[0].name`.
  String get fieldPath => _formatPath(path);

  /// Whether a required key was absent. An explicit null is a present key.
  final bool missing;

  /// The custom GraphQL scalar, when a mapped scalar failed to decode.
  final String? scalar;

  /// Original failure, if any. This can contain sensitive response data.
  final Object? cause;

  static String _formatPath(List<Object> path) {
    final text = StringBuffer();
    for (final segment in path) {
      if (segment is int) {
        text.write('[$segment]');
      } else {
        if (text.isNotEmpty) text.write('.');
        text.write(segment);
      }
    }
    return text.toString();
  }
}

/// Helpers for generated decoders. Paths are assembled only on failure.
abstract final class ResponseDecoder {
  /// Reads a response key, allowing omissions for conditional selections.
  static T field<T>(
    Map<String, Object?> data,
    String key,
    T Function(Object?) decode, {
    bool conditional = false,
    String? scalar,
  }) {
    final value = data[key];
    if (value == null && !conditional && !data.containsKey(key)) {
      throw ResponseDecodingException._([key], missing: true, scalar: scalar);
    }
    try {
      return decode(value);
    } catch (error, stack) {
      _prepend(key, error, stack, scalar);
    }
  }

  /// Reads a union or interface discriminator under its response key.
  static String typeName(Map<String, Object?> data, String key) =>
      field(data, key, (value) {
        if (value is String && value.isNotEmpty) return value;
        throw const FormatException('Expected a non-empty GraphQL type name.');
      });

  /// Decodes and freezes a list, preserving the failing index at each depth.
  static List<T> list<T>(Object? value, T Function(Object?) decode) {
    final raw = value! as List<Object?>;
    return List<T>.unmodifiable(
      List<T>.generate(raw.length, (i) {
        try {
          return decode(raw[i]);
        } catch (error, stack) {
          _prepend(i, error, stack, null);
        }
      }, growable: false),
    );
  }

  static Never _prepend(
    Object segment,
    Object error,
    StackTrace stack,
    String? scalar,
  ) {
    final failure = error is ResponseDecodingException
        ? ResponseDecodingException._(
            [segment, ...error.path],
            missing: error.missing,
            scalar: error.scalar ?? scalar,
            cause: error.cause,
          )
        : ResponseDecodingException._([segment], scalar: scalar, cause: error);
    Error.throwWithStackTrace(failure, stack);
  }
}
