import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'operation.dart';
import 'result.dart';

/// A GraphQL operation request.
final class GraphQLRequest {
  /// Creates a request with the given document, operation name and variables.
  GraphQLRequest(
    this.document, {
    this.operationName,
    Map<String, Object?> variables = const {},
  }) : variables = Map.unmodifiable(variables);

  /// The GraphQL document to execute.
  final String document;

  /// The operation to execute when the document contains multiple operations.
  final String? operationName;

  /// The JSON-compatible input variables.
  final Map<String, Object?> variables;

  /// The GraphQL request object to encode as JSON.
  Map<String, Object?> toJson() => {
    'query': document,
    'operationName': ?operationName,
    'variables': variables,
  };
}

/// Sends a GraphQL request and returns its decoded response object.
abstract interface class GraphQLTransport {
  /// Sends [request] and returns its GraphQL response object.
  ///
  /// Implementations may throw [GraphQLTransportException] for communication
  /// failures or [GraphQLProtocolException] for encoding and protocol failures.
  Future<Map<String, Object?>> send(GraphQLRequest request);
}

/// A transport that returns a sequence of GraphQL response objects.
abstract interface class GraphQLSubscriptionTransport {
  /// Starts [request]. Canceling the returned stream must stop the operation.
  ///
  /// Yield GraphQL errors inside response objects. Use stream errors for
  /// transport and protocol failures, which terminate the subscription.
  Stream<Map<String, Object?>> subscribe(GraphQLRequest request);
}

/// Executes GraphQL documents and typed operations.
final class GraphQLClient {
  /// Creates a client with caller-managed transports.
  GraphQLClient(
    GraphQLTransport transport, {
    GraphQLSubscriptionTransport? subscriptionTransport,
  }) : this._(transport, null, subscriptionTransport);

  GraphQLClient._(
    this._transport,
    this._closeTransport,
    this._subscriptionTransport,
  );

  /// Creates a client that sends JSON POST requests to [endpoint].
  ///
  /// Supply [headers] to add or override request headers. A supplied [client]
  /// remains caller-managed. If omitted, this instance creates an HTTP client
  /// and closes it when [close] is called. Subscriptions use the separate,
  /// caller-managed [subscriptionTransport] and do not inherit HTTP headers.
  factory GraphQLClient.http(
    Uri endpoint, {
    http.Client? client,
    GraphQLSubscriptionTransport? subscriptionTransport,
    Map<String, String> headers = const {},
  }) {
    final httpClient = client ?? http.Client();
    return GraphQLClient._(
      _HttpTransport(endpoint, httpClient, headers),
      client == null ? httpClient.close : null,
      subscriptionTransport,
    );
  }

  final GraphQLTransport _transport;
  final void Function()? _closeTransport;
  final GraphQLSubscriptionTransport? _subscriptionTransport;
  final _active = <Future<void> Function()>{};
  bool _closed = false;

  /// Executes [operation] and decodes each non-null response data object.
  ///
  /// GraphQL errors are returned with any available data. If decoding fails,
  /// throws a [GraphQLProtocolException].
  Future<GraphQLResult<T>> execute<T>(Operation<T> operation) async {
    final response = await executeRaw(
      operation.document,
      operationName: operation.operationName,
      variables: operation.variables,
    );
    return _decode(response, operation.decode);
  }

  GraphQLResult<T> _decode<T>(
    GraphQLResult<Map<String, Object?>> response,
    T Function(Map<String, Object?>) decode,
  ) {
    final data = response.data;
    T? decoded;
    if (data != null) {
      try {
        decoded = decode(data);
      } catch (error, stackTrace) {
        Error.throwWithStackTrace(
          GraphQLProtocolException(
            'Could not decode the operation data.',
            cause: error,
          ),
          stackTrace,
        );
      }
    }
    return GraphQLResult(
      data: decoded,
      errors: response.errors,
      extensions: response.extensions,
    );
  }

  /// Executes [document] and returns the raw GraphQL data and errors.
  ///
  /// Throws a [GraphQLTransportException] for transport failures or a
  /// [GraphQLProtocolException] for encoding failures and malformed responses.
  Future<GraphQLResult<Map<String, Object?>>> executeRaw(
    String document, {
    String? operationName,
    Map<String, Object?> variables = const {},
  }) async {
    if (_closed) {
      throw StateError('The GraphQL client is closed.');
    }
    final request = GraphQLRequest(
      document,
      operationName: operationName,
      variables: variables,
    );
    final Map<String, Object?> response;
    try {
      response = await _transport.send(request);
    } on GraphQLTransportException {
      rethrow;
    } on GraphQLProtocolException {
      rethrow;
    } catch (error, stackTrace) {
      Error.throwWithStackTrace(
        GraphQLTransportException(
          'Could not send the GraphQL request.',
          cause: error,
        ),
        stackTrace,
      );
    }
    return _parseResponse(response);
  }

  /// Decodes each event from [operation] into a typed result.
  ///
  /// For stream ownership and error behavior, see [subscribeRaw].
  Stream<GraphQLResult<T>> subscribe<T>(Subscription<T> operation) =>
      _subscribe(
        GraphQLRequest(
          operation.document,
          operationName: operation.operationName,
          variables: operation.variables,
        ),
        (event) => _decode(_parseResponse(event), operation.decode),
      );

  /// Returns a single-subscription stream of GraphQL results for [document].
  ///
  /// Listening starts the operation. Cancel the listener to stop it. A closed
  /// client or missing subscription transport produces a [StateError] on the
  /// stream. GraphQL errors are part of each result. A transport, protocol or
  /// decoding failure emits a stream error and terminates the operation.
  Stream<GraphQLResult<Map<String, Object?>>> subscribeRaw(
    String document, {
    String? operationName,
    Map<String, Object?> variables = const {},
  }) => _subscribe(
    GraphQLRequest(
      document,
      operationName: operationName,
      variables: variables,
    ),
    _parseResponse,
  );

  Stream<GraphQLResult<T>> _subscribe<T>(
    GraphQLRequest request,
    GraphQLResult<T> Function(Map<String, Object?>) parse,
  ) {
    final output = StreamController<GraphQLResult<T>>();
    StreamSubscription<GraphQLResult<T>>? input;

    // Cancel directly even when the consumer is paused or no events arrive.
    // Waiting for output.done here would deadlock an onCancel callback.
    Future<void> stop() async {
      if (output.isClosed) return;
      _active.remove(stop);
      unawaited(output.close());
      await input?.cancel();
    }

    void fail(Object error, StackTrace trace) {
      if (output.isClosed) return;
      output.addError(
        error is GraphQLProtocolException || error is GraphQLTransportException
            ? error
            : GraphQLTransportException(
                'The GraphQL subscription failed.',
                cause: error,
              ),
        trace,
      );
      stop().ignore();
    }

    output.onListen = () {
      final transport = _subscriptionTransport;
      if (_closed || transport == null) {
        output.addError(
          StateError(
            _closed
                ? 'The GraphQL client is closed.'
                : 'No GraphQL subscription transport was supplied.',
          ),
        );
        unawaited(output.close());
        return;
      }
      _active.add(stop);
      try {
        final events = transport.subscribe(request).map(parse);
        input = events.listen(
          output.add,
          onError: fail,
          onDone: () => stop().ignore(),
        );
        // A custom transport may close the client during setup.
        if (output.isClosed) input!.cancel().ignore();
      } catch (error, trace) {
        fail(error, trace);
      }
    };
    output.onPause = () => input?.pause();
    output.onResume = () => input?.resume();
    output.onCancel = stop;
    return output.stream;
  }

  /// Cancels this client's subscriptions and closes any HTTP client it created.
  ///
  /// Caller-supplied transports and HTTP clients remain available to others.
  void close() {
    if (_closed) return;
    _closed = true;
    for (final stop in _active.toList()) {
      stop().ignore();
    }
    _closeTransport?.call();
  }
}

final class _HttpTransport implements GraphQLTransport {
  _HttpTransport(this.endpoint, this.client, Map<String, String> headers)
    : headers = {
        'accept': 'application/graphql-response+json, application/json',
        'content-type': 'application/json; charset=utf-8',
        for (final entry in headers.entries)
          entry.key.toLowerCase(): entry.value,
      };

  final Uri endpoint;
  final http.Client client;
  final Map<String, String> headers;

  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) async {
    final String encoded;
    try {
      encoded = jsonEncode(request.toJson());
    } on JsonUnsupportedObjectError catch (error, stackTrace) {
      Error.throwWithStackTrace(
        GraphQLProtocolException(
          'Could not encode the GraphQL request as JSON.',
          cause: error,
        ),
        stackTrace,
      );
    }
    final response = await client.post(
      endpoint,
      headers: headers,
      body: utf8.encode(encoded),
    );
    final mediaType = response.headers['content-type']
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    final successful = response.statusCode >= 200 && response.statusCode < 300;
    if (!successful && mediaType != 'application/graphql-response+json') {
      throw GraphQLTransportException(
        'The server returned an unsuccessful status.',
        statusCode: response.statusCode,
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException catch (error, stackTrace) {
      Error.throwWithStackTrace(
        GraphQLProtocolException(
          'The response is not valid UTF-8 JSON.',
          cause: error,
        ),
        stackTrace,
      );
    }
    return _jsonObject(decoded, 'The response must be a JSON object.');
  }
}

GraphQLResult<Map<String, Object?>> _parseResponse(
  Map<String, Object?> response,
) {
  final data = response['data'];
  final errors = response['errors'];
  if (!response.containsKey('data') && !response.containsKey('errors')) {
    throw const GraphQLProtocolException(
      'The response must contain data or errors.',
    );
  }
  if (response.containsKey('errors') &&
      (errors is! List<Object?> || errors.isEmpty)) {
    throw const GraphQLProtocolException(
      'Response errors must be a non-empty list.',
    );
  }
  return GraphQLResult(
    data: data == null
        ? null
        : _jsonObject(data, 'Response data must be an object or null.'),
    errors: errors is List<Object?> ? errors.map(_parseError) : const [],
    extensions: _extensions(response),
  );
}

GraphQLError _parseError(Object? entry) {
  final error = _jsonObject(entry, 'Each GraphQL error must be an object.');
  final message = error['message'];
  if (message is! String) {
    throw const GraphQLProtocolException(
      'Each GraphQL error must have a string message.',
    );
  }
  return GraphQLError(
    message: message,
    locations: _errorList(error, 'locations', _parseLocation),
    path: _errorList(error, 'path', _parsePathSegment),
    extensions: _extensions(error),
  );
}

List<T>? _errorList<T>(
  Map<String, Object?> error,
  String field,
  T Function(Object?) parse,
) {
  if (!error.containsKey(field)) return null;
  final value = error[field];
  if (value is! List<Object?>) {
    throw GraphQLProtocolException('GraphQL error $field must be a list.');
  }
  return value.map(parse).toList();
}

GraphQLErrorLocation _parseLocation(Object? entry) {
  final location = _jsonObject(entry, 'Each error location must be an object.');
  final line = location['line'];
  final column = location['column'];
  if (line is! int || line < 1 || column is! int || column < 1) {
    throw const GraphQLProtocolException(
      'Error locations must have positive integer line and column numbers.',
    );
  }
  return GraphQLErrorLocation(line: line, column: column);
}

Object _parsePathSegment(Object? segment) {
  if (segment is String || (segment is int && segment >= 0)) return segment!;
  throw const GraphQLProtocolException(
    'Error paths must contain names and zero-based list indices.',
  );
}

Map<String, Object?>? _extensions(Map<String, Object?> object) =>
    object.containsKey('extensions')
    ? _jsonObject(object['extensions'], 'Extensions must be an object.')
    : null;

Map<String, Object?> _jsonObject(Object? value, String message) {
  if (value is Map<String, Object?>) return value;
  throw GraphQLProtocolException(message);
}
