/// The response to a GraphQL operation.
final class GraphQLResult<T> {
  /// Creates a result with its data, GraphQL errors, and optional extensions.
  GraphQLResult({
    required this.data,
    Iterable<GraphQLError> errors = const [],
    Map<String, Object?>? extensions,
  }) : errors = List.unmodifiable(errors),
       extensions = extensions == null ? null : Map.unmodifiable(extensions);

  // Existing results already own unmodifiable snapshots of this metadata.
  GraphQLResult._mapped(this.data, this.errors, this.extensions);

  /// The response data, which can coexist with [errors].
  final T? data;

  /// Errors reported by the GraphQL server.
  final List<GraphQLError> errors;

  /// Additional metadata reported at the top level of the response.
  final Map<String, Object?>? extensions;

  /// Whether this result has both non-null data and GraphQL errors.
  bool get isPartial => data != null && errors.isNotEmpty;

  /// Transforms non-null [data] and retains all [errors] and [extensions].
  ///
  /// The mapper runs once, even for partial data. It is skipped when [data]
  /// is null. Exceptions thrown by [transform] propagate to the caller.
  ///
  /// ```dart
  /// final title = result.mapData((data) => data.book?.label);
  /// ```
  GraphQLResult<R> mapData<R>(R Function(T data) transform) {
    final value = data;
    return GraphQLResult<R>._mapped(
      value == null ? null : transform(value),
      errors,
      extensions,
    );
  }
}

/// An error reported by the GraphQL server.
final class GraphQLError {
  /// Creates a GraphQL error and its optional metadata.
  GraphQLError({
    required this.message,
    Iterable<GraphQLErrorLocation>? locations,
    Iterable<Object>? path,
    Map<String, Object?>? extensions,
  }) : locations = locations == null ? null : List.unmodifiable(locations),
       path = path == null ? null : List.unmodifiable(path),
       extensions = extensions == null ? null : Map.unmodifiable(extensions);

  /// The server's description of the error.
  final String message;

  /// Locations in the GraphQL document associated with the error.
  final List<GraphQLErrorLocation>? locations;

  /// Response field names and list indices leading to the error.
  final List<Object>? path;

  /// Additional metadata reported with the error.
  final Map<String, Object?>? extensions;
}

/// A location in a GraphQL document.
final class GraphQLErrorLocation {
  /// Creates a document location using one-based line and column numbers.
  const GraphQLErrorLocation({required this.line, required this.column});

  /// The one-based line number.
  final int line;

  /// The one-based column number.
  final int column;
}

/// The work in progress when a Fetch Quest request deadline expired.
enum GraphQLTimeoutPhase {
  /// The header callback was pending. Fetch Quest did not start a POST.
  requestHeaders,

  /// The HTTP client was invoked. The server may have applied the operation.
  http,

  /// A custom transport was running. Delivery depends on that transport.
  transport,
}

/// A failure to send a request or receive a GraphQL response.
final class GraphQLTransportException implements Exception {
  /// Creates a transport failure with an optional status and cause.
  const GraphQLTransportException(
    this.message, {
    this.statusCode,
    this.closeCode,
    this.timeoutPhase,
    this.cause,
  });

  /// A description of the failure.
  final String message;

  /// The HTTP response status code, if available.
  final int? statusCode;

  /// The WebSocket close code if a socket closed unexpectedly.
  final int? closeCode;

  /// Where a Fetch Quest deadline expired, or null for other failures.
  ///
  /// Only [GraphQLTimeoutPhase.requestHeaders] guarantees that Fetch Quest
  /// did not hand the request to its HTTP client.
  final GraphQLTimeoutPhase? timeoutPhase;

  /// The underlying error, if available. It may contain request details.
  final Object? cause;

  @override
  String toString() {
    final status = statusCode;
    return status == null
        ? 'GraphQLTransportException: $message'
        : 'GraphQLTransportException (HTTP $status): $message';
  }
}

/// A request encoding failure, invalid response, or operation decoding failure.
final class GraphQLProtocolException implements Exception {
  /// Creates a protocol failure with an optional underlying cause.
  const GraphQLProtocolException(this.message, {this.cause});

  /// A description of the failure.
  final String message;

  /// The underlying error, if available. It may contain payload details.
  final Object? cause;

  @override
  String toString() => 'GraphQLProtocolException: $message';
}
