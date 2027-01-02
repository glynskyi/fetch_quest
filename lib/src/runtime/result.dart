import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../time_issue.dart';
import 'equality.dart';
import 'transport_cause.dart' if (dart.library.io) 'transport_cause_io.dart';

/// The response to a GraphQL operation.
///
/// Results are equal if their [data], [errors], [extensions], [statusCode]
/// and [retryAfter] match. [Stream.distinct] can then skip repeated results.
final class GraphQLResult<T> {
  /// Creates a result with its data, GraphQL errors, and optional extensions.
  GraphQLResult({
    required this.data,
    Iterable<GraphQLError> errors = const [],
    Map<String, Object?>? extensions,
    this.statusCode,
    this.retryAfter,
  }) : errors = List.unmodifiable(errors),
       extensions = extensions == null ? null : Map.unmodifiable(extensions);

  // Existing results already own unmodifiable snapshots of this metadata.
  GraphQLResult._mapped(
    this.data,
    this.errors,
    this.extensions,
    this.statusCode,
    this.retryAfter,
  );

  /// The response data, which can coexist with [errors].
  final T? data;

  /// Errors reported by the GraphQL server.
  final List<GraphQLError> errors;

  /// Additional metadata reported at the top level of the response.
  final Map<String, Object?>? extensions;

  /// The HTTP response status, including for responses with GraphQL errors.
  ///
  /// Null for subscription events and results from custom transports.
  final int? statusCode;

  /// The server's suggested delay from the time HTTP headers arrived.
  ///
  /// See [GraphQLTransportException.retryAfter] for how values are parsed.
  final Duration? retryAfter;

  /// Whether this result has both non-null data and GraphQL errors.
  bool get isPartial => data != null && errors.isNotEmpty;

  /// Returns non-null data only if the server reported no errors.
  ///
  /// Throws [GraphQLResponseException] with this response for partial data,
  /// errors without data, or a null result (including a null from [mapData]).
  /// Read [data] directly when partial results are useful.
  T get dataOrThrow {
    final value = data;
    if (errors.isNotEmpty || value == null) {
      throw GraphQLResponseException(this);
    }
    return value;
  }

  /// Transforms non-null [data] and retains [errors], [extensions],
  /// [statusCode] and [retryAfter].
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
      statusCode,
      retryAfter,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GraphQLResult<Object?> &&
      statusCode == other.statusCode &&
      retryAfter == other.retryAfter &&
      deepEquals(data, other.data) &&
      deepEquals(errors, other.errors) &&
      deepEquals(extensions, other.extensions);

  @override
  int get hashCode => Object.hash(
    statusCode,
    retryAfter,
    deepHash(data),
    deepHash(errors),
    deepHash(extensions),
  );
}

/// A response rejected by [GraphQLResult.dataOrThrow].
///
/// The original response retains partial data, ordered errors and extensions.
/// Its contents are deliberately omitted from [toString].
final class GraphQLResponseException implements Exception {
  /// Records the original [result] without copying its data.
  const GraphQLResponseException(this.result);

  /// The response that failed the strict data check.
  final GraphQLResult<Object?> result;

  /// All server errors, in response order.
  List<GraphQLError> get errors => result.errors;

  /// The original HTTP response status, if available.
  int? get statusCode => result.statusCode;

  /// The original HTTP response's suggested delay, if available.
  Duration? get retryAfter => result.retryAfter;

  @override
  String toString() => errors.isEmpty
      ? 'GraphQLResponseException: No data returned.'
      : 'GraphQLResponseException: ${errors.length} GraphQL error(s).';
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

  @override
  bool operator ==(Object other) =>
      other is GraphQLError &&
      message == other.message &&
      deepEquals(locations, other.locations) &&
      deepEquals(path, other.path) &&
      deepEquals(extensions, other.extensions);

  @override
  int get hashCode => Object.hash(
    message,
    deepHash(locations),
    deepHash(path),
    deepHash(extensions),
  );
}

/// A location in a GraphQL document.
final class GraphQLErrorLocation {
  /// Creates a document location using one-based line and column numbers.
  const GraphQLErrorLocation({required this.line, required this.column});

  /// The one-based line number.
  final int line;

  /// The one-based column number.
  final int column;

  @override
  bool operator ==(Object other) =>
      other is GraphQLErrorLocation &&
      line == other.line &&
      column == other.column;

  @override
  int get hashCode => Object.hash(line, column);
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

/// How far a request progressed when it failed.
///
/// Neither an HTTP handoff nor a response proves a mutation took effect.
enum GraphQLRequestStage {
  /// Failed before sending the operation, for example during input encoding.
  beforeSend,

  /// The HTTP client was invoked but has not returned a response to Fetch Quest.
  inFlight,

  /// A response was received, possibly with an incomplete or invalid body.
  response,
}

/// A transport diagnostic that does not contain request or credential data.
enum GraphQLTransportFailureKind {
  /// A Fetch Quest deadline expired or a provider threw [TimeoutException].
  timeout,

  /// A native socket operation failed, including DNS and connection failures.
  socket,

  /// The native TLS layer reported a failure, such as a failed handshake.
  tls,

  /// The HTTP client reported an error without a more specific cause.
  client,

  /// No recognized cause was available. Check the HTTP and WebSocket codes.
  other,
}

/// A failure to send a request or receive a GraphQL response.
final class GraphQLTransportException implements Exception {
  /// Creates a transport failure with an optional status and cause.
  const GraphQLTransportException(
    this.message, {
    this.statusCode,
    this.retryAfter,
    this.closeCode,
    this.timeoutPhase,
    this.requestStage,
    this.cause,
  });

  /// A description of the failure.
  final String message;

  /// The HTTP response status code, if available.
  final int? statusCode;

  /// The server's suggested delay from the time HTTP headers arrived.
  ///
  /// Past dates give [Duration.zero]. Missing, repeated, malformed or
  /// out-of-range `Retry-After` values give null. Fetch Quest never retries
  /// an HTTP POST. Check whether a mutation took effect before repeating it.
  final Duration? retryAfter;

  /// The WebSocket close code if a socket closed unexpectedly.
  final int? closeCode;

  /// Where a Fetch Quest deadline expired, or null for other failures.
  ///
  /// Only [GraphQLTimeoutPhase.requestHeaders] guarantees that Fetch Quest
  /// did not hand the request to its HTTP client.
  final GraphQLTimeoutPhase? timeoutPhase;

  /// Last known request stage, or null for failures with no delivery context.
  final GraphQLRequestStage? requestStage;

  /// Classifies the immediate failure without reading its message.
  ///
  /// Use [timeoutPhase] to distinguish a request deadline from a timeout
  /// reported by a provider. Browsers may only expose a generic client error.
  /// This category alone cannot tell you whether a mutation was applied.
  GraphQLTransportFailureKind get failureKind {
    if (timeoutPhase != null) return .timeout;
    final error = switch (cause) {
      WebSocketChannelException(:final inner) => inner,
      final value => value,
    };
    if (error is TimeoutException) return .timeout;
    if (isTlsFailure(error)) return .tls;
    // The native HTTP client can implement both socket and client errors.
    if (isSocketFailure(error)) return .socket;
    if (error is http.ClientException) return .client;
    return .other;
  }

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

/// A generated operation could not encode a mapped scalar input.
///
/// When using the client, look for this in [GraphQLProtocolException.cause]
/// at [GraphQLRequestStage.beforeSend]. The message includes the schema name
/// and field path without formatting the input value or original exception.
final class ScalarEncodingException extends FormatException {
  /// Reports a thrown encoder error or an unexpected null result.
  ScalarEncodingException({required this.scalar, required this.path, this.cause})
    : super(
        cause == null
            ? 'Scalar $scalar encoded as null at $path.'
            : 'Failed to encode scalar $scalar at $path.${timeIssueDetail(cause)}',
      );

  /// The custom GraphQL scalar name.
  final String scalar;

  /// GraphQL variable and field names, including zero-based list indices.
  /// A standalone input object's path starts with its GraphQL type.
  final String path;

  /// The original error, or null if the encoder returned an unexpected null.
  /// The original error may contain private input values.
  final Object? cause;

  @override
  String toString() => 'ScalarEncodingException: $message';
}

/// A request encoding failure, invalid response, or operation decoding failure.
final class GraphQLProtocolException implements Exception {
  /// Creates a protocol failure with an optional underlying cause.
  const GraphQLProtocolException(
    this.message, {
    this.cause,
    this.requestStage,
    this.rawResult,
    this._statusCode,
    this._retryAfter,
  });

  final int? _statusCode;
  final Duration? _retryAfter;

  /// The HTTP status received before parsing or typed decoding failed.
  ///
  /// Null if no HTTP response was received.
  int? get statusCode => rawResult?.statusCode ?? _statusCode;

  /// The server's suggested delay before parsing or typed decoding failed.
  Duration? get retryAfter => rawResult?.retryAfter ?? _retryAfter;

  /// A description of the failure.
  final String message;

  /// Last known request stage, or null for failures with no delivery context.
  final GraphQLRequestStage? requestStage;

  /// The validated envelope when the typed decoder failed.
  ///
  /// Includes any GraphQL errors and extensions, along with the original JSON
  /// data. Treat the payload as sensitive. Null for invalid envelopes and
  /// failures before decoding.
  final GraphQLResult<Map<String, Object?>>? rawResult;

  /// The underlying error, if available. It may contain payload details.
  final Object? cause;

  @override
  String toString() => 'GraphQLProtocolException: $message';
}
