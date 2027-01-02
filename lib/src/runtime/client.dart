import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'decoding.dart';
import 'operation.dart';
import 'result.dart';
import 'retry_after.dart';

/// A GraphQL operation request.
final class GraphQLRequest {
  /// Creates a request with the given document, operation name and variables.
  GraphQLRequest(
    String document, {
    String? operationName,
    Map<String, Object?> variables = const {},
  }) : this._(document, operationName, variables, null);

  GraphQLRequest._(
    this.document,
    this.operationName,
    Map<String, Object?> variables,
    this._abort,
  ) : variables = Map.unmodifiable(variables);

  final Completer<void>? _abort;
  GraphQLRequestStage? _stage;
  int? _statusCode;
  Duration? _retryAfter;
  void Function()? _onResubscribe;

  GraphQLTimeoutPhase get _timeoutPhase => switch (_stage) {
    null => GraphQLTimeoutPhase.transport,
    GraphQLRequestStage.beforeSend => GraphQLTimeoutPhase.requestHeaders,
    _ => GraphQLTimeoutPhase.http,
  };

  /// Completes on timeout or when a watched query is canceled.
  /// Null for one-shot requests without a timeout.
  ///
  /// Custom transports can pass this to [http.AbortableRequest] or use it
  /// to stop pending work. This signal is never serialized.
  Future<void>? get abortTrigger => _abort?.future;

  /// Whether this request timed out or its watch was canceled.
  bool get isAborted => _abort?.isCompleted ?? false;

  /// Signals that a subscription transport has queued a repeat subscription.
  ///
  /// Custom transports should call this once per repeat send, never for the
  /// initial send, a failed connection attempt or an ordinary data event.
  /// The listener's callback runs synchronously. This is a no-op for HTTP
  /// requests, inactive subscriptions and listeners without a callback.
  /// The notification is local and is omitted from [toJson].
  void notifyResubscribed() => _onResubscribe?.call();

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

/// Opens a subscription for a GraphQL JSON payload.
///
/// Call `onQueued` once for every successful send of this operation, including
/// the first. See [GraphQLSubscriptionTransport.fromCallback].
typedef GraphQLSubscriptionCallback = Stream<Map<String, Object?>> Function(
  Map<String, Object?> payload, {
  required void Function() onQueued,
});

/// A transport that returns a sequence of GraphQL response objects.
abstract interface class GraphQLSubscriptionTransport {
  /// Adapts a streaming client that reports when it queues a subscription.
  ///
  /// [open] receives the [GraphQLRequest.toJson] payload once per listener.
  /// Call `onQueued()` after **each** successful send, including the first.
  /// The adapter skips the first signal and calls
  /// [GraphQLRequest.notifyResubscribed] on each later one. Do not signal a
  /// failed attempt, a socket handshake or an incoming data event.
  ///
  /// Return a stream of GraphQL response objects. Its subscription owns the
  /// operation, so cancellation must stop delivery and any pending retries.
  /// If the client has no send hook, leave `onQueued` unused. In that case
  /// the listener will receive data without resubscription notifications.
  const factory GraphQLSubscriptionTransport.fromCallback(
    GraphQLSubscriptionCallback open,
  ) = _CallbackSubscriptionTransport;

  /// Starts [request]. Canceling the returned stream must stop the operation.
  ///
  /// Yield GraphQL errors inside response objects. Use stream errors for
  /// transport and protocol failures, which terminate the subscription.
  /// If the transport reconnects, call [GraphQLRequest.notifyResubscribed]
  /// whenever it queues another subscription for the same listener.
  Stream<Map<String, Object?>> subscribe(GraphQLRequest request);
}

final class const _CallbackSubscriptionTransport(
  final GraphQLSubscriptionCallback open,
) implements GraphQLSubscriptionTransport {
  @override
  Stream<Map<String, Object?>> subscribe(GraphQLRequest request) {
    var sent = false;
    return open(
      request.toJson(),
      onQueued: () {
        if (sent) request.notifyResubscribed();
        sent = true;
      },
    );
  }
}

final class _ClosedClientError extends StateError {
  _ClosedClientError() : super('The GraphQL client is closed.');
}

/// Executes GraphQL documents and typed operations.
final class GraphQLClient {
  /// Creates a client with caller-managed transports.
  ///
  /// [requestTimeout] bounds how long to wait for queries and mutations.
  /// Transports can observe [GraphQLRequest.abortTrigger] to cancel I/O.
  GraphQLClient(
    GraphQLTransport transport, {
    GraphQLSubscriptionTransport? subscriptionTransport,
    Duration? requestTimeout,
  }) : this._(
         transport,
         null,
         subscriptionTransport,
         checkTimeout(requestTimeout, 'requestTimeout'),
       );

  GraphQLClient._(
    this._transport,
    this._closeTransport,
    this._subscriptionTransport,
    this._requestTimeout,
  );

  /// Creates a client that sends JSON POST requests to [endpoint].
  ///
  /// The body is always UTF-8. The default `Content-Type` is `application/json`
  /// because some servers reject a charset parameter.
  ///
  /// [headers] are copied once. [requestHeaders] runs before each POST and
  /// can override those headers case-insensitively. A failed callback
  /// prevents sending the operation. Fetch Quest never retries an HTTP POST.
  ///
  /// [requestTimeout] includes waiting for headers and the full response.
  /// Override it for one call with [execute] or [executeRaw]. By default
  /// there is no time limit. A timeout signals cancellation to HTTP clients
  /// that support [http.AbortableRequest]. A server may already have applied
  /// a mutation when the timeout occurs.
  ///
  /// After the response headers arrive, results and failures retain the HTTP
  /// status and any valid `Retry-After` delay, even if the response body is
  /// interrupted or cannot be decoded.
  ///
  /// A supplied [client] remains caller-managed. Otherwise this instance
  /// creates an HTTP client and closes it when [close] is called.
  /// Subscriptions use the caller-managed [subscriptionTransport] and do
  /// not inherit HTTP headers.
  factory GraphQLClient.http(
    Uri endpoint, {
    http.Client? client,
    GraphQLSubscriptionTransport? subscriptionTransport,
    Map<String, String> headers = const {},
    FutureOr<Map<String, String>> Function(GraphQLRequest)? requestHeaders,
    Duration? requestTimeout,
  }) {
    checkTimeout(requestTimeout, 'requestTimeout');
    final httpClient = client ?? http.Client();
    final transport = _HttpTransport(
      endpoint,
      httpClient,
      headers,
      requestHeaders,
    );
    return GraphQLClient._(
      transport,
      () {
        transport._closed = true;
        if (client == null) httpClient.close();
      },
      subscriptionTransport,
      requestTimeout,
    );
  }

  final GraphQLTransport _transport;
  final void Function()? _closeTransport;
  final GraphQLSubscriptionTransport? _subscriptionTransport;
  final Duration? _requestTimeout;
  final _active = <Future<void> Function()>{};
  final _lifetime = ClientLifetime._();
  bool get _closed => _lifetime.isClosed;

  /// Whether this client has ended its session.
  ///
  /// Already dispatched one-shot calls can still complete. Check this flag
  /// before applying a result to shared state after an account switch.
  bool get isClosed => _closed;

  // A paused listener can hold events queued before close(). Check when the
  // downstream subscription resumes, including errors from the old session.
  // Keep the StateError raised by a new listen on a closed client.
  Stream<T> _duringSession<T>(Stream<T> source) => source
      .where((_) => !_closed)
      .handleError(
        (Object _) {},
        test: (error) => _closed && error is! _ClosedClientError,
      );

  /// Executes [operation] and decodes each non-null response data object.
  ///
  /// GraphQL errors are returned with any available data. If decoding fails,
  /// throws a [GraphQLProtocolException].
  /// [timeout] overrides the transport wait limit for this operation.
  Future<GraphQLResult<T>> execute<T>(
    Operation<T> operation, {
    Duration? timeout,
  }) => _execute(operation, timeout, null);

  Future<GraphQLResult<T>> _execute<T>(
    Operation<T> operation,
    Duration? timeout,
    Completer<void>? cancellation,
  ) async {
    final variables = encodeVariables(operation);
    final response = await _executeRaw(
      operation.document,
      operationName: operation.operationName,
      variables: variables,
      timeout: timeout,
      cancellation: cancellation,
    );
    return decodeResult(response, operation.decode);
  }

  /// Executes [document] and returns the raw GraphQL data and errors.
  ///
  /// Throws a [GraphQLTransportException] for transport failures or a
  /// [GraphQLProtocolException] for encoding failures and malformed responses.
  /// [timeout] overrides the default wait limit. A timeout throws a
  /// [GraphQLTransportException] with a [TimeoutException] cause and a
  /// [GraphQLTransportException.timeoutPhase].
  Future<GraphQLResult<Map<String, Object?>>> executeRaw(
    String document, {
    String? operationName,
    Map<String, Object?> variables = const {},
    Duration? timeout,
  }) => _executeRaw(
    document,
    operationName: operationName,
    variables: variables,
    timeout: timeout,
  );

  Future<GraphQLResult<Map<String, Object?>>> _executeRaw(
    String document, {
    required String? operationName,
    required Map<String, Object?> variables,
    Duration? timeout,
    Completer<void>? cancellation,
  }) async {
    if (_closed) {
      throw StateError('The GraphQL client is closed.');
    }
    final limit = checkTimeout(timeout, 'timeout') ?? _requestTimeout;
    final abort = cancellation ?? (limit == null ? null : Completer<void>());
    final request = GraphQLRequest._(document, operationName, variables, abort);
    if (request.isAborted) throw StateError('The query watch was canceled.');
    final Map<String, Object?> response;
    try {
      final sent = _transport.send(request);
      // Stop waiting and release the timeout timer even if a custom
      // transport ignores the cancellation signal and never completes.
      final pending = cancellation == null
          ? sent
          : Future.any([
              sent,
              cancellation.future.then<Never>(
                (_) => throw StateError('The query watch was canceled.'),
              ),
            ]);
      response = limit == null
          ? await pending
          : await pending.timeout(
              limit,
              onTimeout: () {
                if (!abort!.isCompleted) abort.complete();
                throw GraphQLTransportException(
                  'The GraphQL request timed out.',
                  timeoutPhase: request._timeoutPhase,
                  requestStage: request._stage,
                  statusCode: request._statusCode,
                  retryAfter: request._retryAfter,
                  cause: TimeoutException('Request timed out.', limit),
                );
              },
            );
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
    return _ResponseParser(request).parse(response);
  }

  /// Runs [query] on listen and again when [refreshOn] emits a signal.
  ///
  /// The single-subscription stream listens for signals before the first
  /// read. Signals during a request or a pause queue just one more read.
  /// Each read emits its own result, including any partial GraphQL errors.
  /// Add [Stream.distinct] to skip results equal to the previous one.
  /// [timeout] applies to each read separately, as in [execute].
  ///
  /// Query failures and errors from [refreshOn] are stream errors. A later
  /// signal can still refresh the query. When [refreshOn] ends, the stream
  /// finishes after the current and queued reads. Canceling the listener
  /// or calling [close] detaches the signal source, triggers
  /// [GraphQLRequest.abortTrigger] on a pending read and ignores late replies.
  Stream<GraphQLResult<T>> watchQuery<T>(
    GraphQLQuery<T> query, {
    required Stream<void> refreshOn,
    Duration? timeout,
  }) => _watchQuery(query, refreshOn: refreshOn, timeout: timeout);

  Stream<GraphQLResult<T>> _watchQuery<T>(
    GraphQLQuery<T> query, {
    required Stream<void> refreshOn,
    Duration? timeout,
    bool deferReads = false,
    Duration? initialDelay,
  }) {
    checkTimeout(timeout, 'timeout');
    final output = StreamController<GraphQLResult<T>>();
    // Paired reads wait for both streams' queued events to drain. In
    // particular, a terminal event or .first can cancel before another POST.
    final schedule = deferReads ? Timer.run : scheduleMicrotask;
    StreamSubscription<void>? signals;
    Completer<void>? inFlight;
    var pending = true;
    var ended = false;
    Timer? delayTimer;

    Future<void> stop() async {
      if (output.isClosed) return;
      _active.remove(stop);
      delayTimer?.cancel();
      unawaited(output.close());
      final abort = inFlight;
      if (abort != null && !abort.isCompleted) abort.complete();
      await signals?.cancel();
    }

    Future<void> read() async {
      if (_closed || output.isClosed || inFlight != null) return;
      if (!pending) {
        if (ended) await stop();
        return;
      }
      if (output.isPaused) return;
      pending = false;
      inFlight = Completer<void>();
      try {
        final result = await _execute(query, timeout, inFlight);
        if (!output.isClosed) output.add(result);
      } catch (error, trace) {
        if (!output.isClosed) output.addError(error, trace);
      } finally {
        inFlight = null;
      }
      // Let first, take and cancelOnError cancel before starting another read.
      if (pending || ended) schedule(read);
    }

    void wait(Duration delay) {
      // Browser timers use signed 32-bit milliseconds. Round up the last
      // chunk so even a fractional millisecond never shortens the backoff.
      const limit = Duration(milliseconds: 0x7fffffff);
      if (delay > limit) {
        delayTimer = Timer(limit, () => wait(delay - limit));
      } else {
        final rounded = Duration(
          milliseconds: (delay.inMicroseconds + 999) ~/ 1000,
        );
        delayTimer = Timer(rounded, () {
          delayTimer = null;
          unawaited(read());
        });
      }
    }

    void startOrResume() {
      if (delayTimer != null) return;
      if (deferReads) {
        Timer.run(read);
      } else {
        unawaited(read());
      }
    }

    output.onListen = () {
      if (_closed) {
        output.addError(_ClosedClientError());
        stop().ignore();
        return;
      }
      _active.add(stop);
      try {
        signals = refreshOn.listen(
          (_) {
            if (pending) return;
            pending = true;
            // A result or error may already be queued for delivery. Give
            // its listener a chance to pause or cancel before sending.
            if (inFlight == null) schedule(read);
          },
          onError: (Object error, StackTrace trace) {
            if (!_closed && !output.isClosed) output.addError(error, trace);
          },
          onDone: () {
            ended = true;
            if (!pending && inFlight == null) stop().ignore();
          },
        );
        if (output.isClosed) {
          signals!.cancel().ignore();
        } else if (initialDelay != null) {
          wait(initialDelay);
        } else {
          startOrResume();
        }
      } catch (error, trace) {
        if (!output.isClosed) output.addError(error, trace);
        stop().ignore();
      }
    };
    // Keep consuming invalidations during a pause so they don't accumulate.
    output.onResume = startOrResume;
    output.onCancel = stop;
    return _duringSession(output.stream);
  }

  /// Combines a live [operation] with a [snapshot] query for the same resource.
  ///
  /// Listening starts the subscription and an initial query. Each repeat send
  /// signaled by this subscription refreshes its own query via [watchQuery].
  /// Several reconnects during a read queue one more read. [timeout] applies
  /// to each query. Starting a subscription does not guarantee server replay.
  ///
  /// [initial] seeds the state without emitting it. [mergeEvent] and
  /// [mergeSnapshot] receive the latest state and complete data in arrival
  /// order. Return immutable state and compare server revisions or timestamps
  /// to reject stale values. Equal states are skipped.
  ///
  /// Partial or missing data produces a [GraphQLResponseException]. Query
  /// failures and exceptions in either merge are also stream errors. These
  /// leave the last state intact and listening can continue. A subscription
  /// stream failure or completion ends the pair and cancels pending reads.
  /// Cancel the returned listener to stop both operations.
  Stream<T> subscribeWithSnapshot<E, Q, T>(
    Subscription<E> operation, {
    required GraphQLQuery<Q> snapshot,
    required T initial,
    required T Function(T current, E event) mergeEvent,
    required T Function(T current, Q data) mergeSnapshot,
    Duration? timeout,
  }) {
    checkTimeout(timeout, 'timeout');
    final output = StreamController<T>();
    final refresh = StreamController<void>(sync: true);
    StreamSubscription<GraphQLResult<E>>? events;
    StreamSubscription<GraphQLResult<Q>>? snapshots;
    var current = initial;

    Future<void> stop() async {
      if (output.isClosed) return;
      _active.remove(stop);
      unawaited(output.close());
      final cleanup = [
        if (snapshots != null) snapshots!.cancel(),
        if (events != null) events!.cancel(),
      ];
      unawaited(refresh.close());
      await Future.wait(cleanup);
    }

    void report(Object error, StackTrace trace) {
      if (!output.isClosed && !_closed) output.addError(error, trace);
    }

    void accept<D>(GraphQLResult<D> result, T Function(T, D) merge) {
      if (output.isClosed || _closed) return;
      try {
        final next = merge(current, result.dataOrThrow);
        if (next == current || output.isClosed || _closed) return;
        current = next;
        output.add(next);
      } catch (error, trace) {
        report(error, trace);
      }
    }

    output.onListen = () {
      if (_closed) {
        output.addError(_ClosedClientError());
        stop().ignore();
        return;
      }
      _active.add(stop);
      try {
        events =
            subscribe(
              operation,
              onResubscribe: () {
                if (!output.isClosed) refresh.add(null);
              },
            ).listen(
              (result) => accept(result, mergeEvent),
              onError: (Object error, StackTrace trace) {
                report(error, trace);
                stop().ignore();
              },
              onDone: () => stop().ignore(),
            );
      } catch (error, trace) {
        report(error, trace);
        stop().ignore();
        return;
      }
      if (output.isClosed) {
        events!.cancel().ignore();
        return;
      }
      snapshots = _watchQuery(
        snapshot,
        refreshOn: refresh.stream,
        timeout: timeout,
        deferReads: true,
      ).listen((result) => accept(result, mergeSnapshot), onError: report);
    };
    output.onPause = () {
      events?.pause();
      snapshots?.pause();
    };
    output.onResume = () {
      events?.resume();
      snapshots?.resume();
    };
    output.onCancel = stop;
    return _duringSession(output.stream);
  }

  /// Decodes each event from [operation] into a typed result.
  ///
  /// If reading [Subscription.variables] throws, the stream reports the error
  /// before opening a connection. A transport can still encounter JSON encoding
  /// errors after connecting. Use [onResubscribe] to refresh this operation
  /// after a reconnect, even if the server sends no further events. See
  /// [subscribeRaw] for notification timing and stream ownership.
  Stream<GraphQLResult<T>> subscribe<T>(
    Subscription<T> operation, {
    void Function()? onResubscribe,
  }) {
    final Map<String, Object?> variables;
    try {
      variables = operation.variables;
    } catch (error, trace) {
      return Stream.error(_variableError(error), trace);
    }
    return _subscribe(
      GraphQLRequest(
        operation.document,
        operationName: operation.operationName,
        variables: variables,
      ),
      (event) => decodeResult(_streamParser.parse(event), operation.decode),
      onResubscribe,
    );
  }

  /// Returns a single-subscription stream of GraphQL results for [document].
  ///
  /// Listening starts the operation. Cancel the listener to stop it. A closed
  /// client or missing subscription transport produces a [StateError] on the
  /// stream. GraphQL errors are part of each result. A transport, protocol or
  /// decoding failure emits a stream error and terminates the operation.
  ///
  /// [onResubscribe] runs when the transport signals a repeat subscription
  /// for this listener via [GraphQLRequest.notifyResubscribed]. It may run
  /// while the stream is paused. It does not confirm delivery or replay.
  /// Callback errors go to the listener's zone. Handle refresh errors and
  /// discard late responses after cancellation in your application.
  Stream<GraphQLResult<Map<String, Object?>>> subscribeRaw(
    String document, {
    String? operationName,
    Map<String, Object?> variables = const {},
    void Function()? onResubscribe,
  }) => _subscribe(
    GraphQLRequest(
      document,
      operationName: operationName,
      variables: variables,
    ),
    _streamParser.parse,
    onResubscribe,
  );

  Stream<GraphQLResult<T>> _subscribe<T>(
    GraphQLRequest request,
    GraphQLResult<T> Function(Map<String, Object?>) parse,
    void Function()? onResubscribe,
  ) {
    final output = StreamController<GraphQLResult<T>>();
    StreamSubscription<GraphQLResult<T>>? input;

    // Cancel directly even when the consumer is paused or no events arrive.
    // Waiting for output.done here would deadlock an onCancel callback.
    Future<void> stop() async {
      if (output.isClosed) return;
      _active.remove(stop);
      request._onResubscribe = null;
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
          _closed
              ? _ClosedClientError()
              : StateError('No GraphQL subscription transport was supplied.'),
        );
        unawaited(output.close());
        return;
      }
      _active.add(stop);
      try {
        if (onResubscribe != null) {
          request._onResubscribe = Zone.current.bindCallbackGuarded(() {
            // Closing one listener can synchronously signal another before
            // close() has detached all of this client's requests.
            if (!_closed) onResubscribe();
          });
        }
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
    return _duringSession(output.stream);
  }

  /// Cancels subscriptions and query watches and closes any owned HTTP client.
  ///
  /// Buffered events for paused listeners are discarded. Already dispatched
  /// one-shot calls may complete. See [isClosed] before updating shared state.
  /// Caller-supplied transports and HTTP clients remain available to others.
  void close() {
    if (_closed) return;
    _lifetime._closed = true;
    for (final stop in _active.toList()) {
      stop().ignore();
    }
    _closeTransport?.call();
  }
}

// A deferred outcome can check the original client without retaining its
// credentials, transport or other active requests.
final class ClientLifetime {
  ClientLifetime._();
  factory ClientLifetime.of(GraphQLClient client) => client._lifetime;

  bool _closed = false;
  bool get isClosed => _closed;
}

// Keep the delay and request in the same cancellation scope. The listener
// is attached before user code (including variable encoders) can run.
Stream<GraphQLResult<T>> delayedQuery<T>(
  GraphQLClient client,
  GraphQLQuery<T> query, {
  required Duration delay,
  required Duration timeout,
}) => client._watchQuery(
  query,
  refreshOn: const Stream<void>.empty(),
  initialDelay: delay,
  timeout: timeout,
);

Map<String, Object?> encodeVariables<T>(
  Operation<T> operation, {
  bool snapshot = false,
}) {
  try {
    final variables = operation.variables;
    return snapshot ? _snapshotMap(variables) : variables;
  } catch (error, stackTrace) {
    Error.throwWithStackTrace(_variableError(error), stackTrace);
  }
}

// A cache write may run after the caller has edited an input list.
Map<String, Object?> _snapshotMap(Map<String, Object?> data) =>
    Map.unmodifiable(data.map((key, value) => MapEntry(key, _snapshot(value))));

Object? _snapshot(Object? value) => switch (value) {
  Map<String, Object?>() => _snapshotMap(value),
  List<Object?>() => List<Object?>.unmodifiable(value.map(_snapshot)),
  _ => value,
};

GraphQLResult<T> decodeResult<T>(
  GraphQLResult<Map<String, Object?>> response,
  T Function(Map<String, Object?>) decode,
) {
  try {
    return response.mapData(decode);
  } catch (error, stackTrace) {
    Error.throwWithStackTrace(
      GraphQLProtocolException(
        error is ResponseDecodingException
            ? 'Could not decode the operation data. ${error.message}'
            : 'Could not decode the operation data.',
        requestStage: GraphQLRequestStage.response,
        rawResult: response,
        cause: error,
      ),
      stackTrace,
    );
  }
}

Duration? checkTimeout(Duration? timeout, String name) {
  if (timeout != null && timeout <= Duration.zero) {
    throw ArgumentError.value(timeout, name, 'Must be positive.');
  }
  return timeout;
}

final class _HttpTransport implements GraphQLTransport {
  _HttpTransport(
    this.endpoint,
    this.client,
    Map<String, String> headers,
    this.requestHeaders,
  ) : headers = {
        'accept': 'application/graphql-response+json, application/json',
        'content-type': 'application/json',
        for (final entry in headers.entries)
          entry.key.toLowerCase(): entry.value,
      };

  final Uri endpoint;
  final http.Client client;
  final Map<String, String> headers;
  final FutureOr<Map<String, String>> Function(GraphQLRequest)? requestHeaders;
  bool _closed = false;

  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) async {
    request._stage = GraphQLRequestStage.beforeSend;
    final String encoded;
    try {
      encoded = jsonEncode(request.toJson());
    } on JsonUnsupportedObjectError catch (error, stackTrace) {
      Error.throwWithStackTrace(
        GraphQLProtocolException(
          'Could not encode the GraphQL request as JSON.',
          requestStage: GraphQLRequestStage.beforeSend,
          cause: error,
        ),
        stackTrace,
      );
    }
    final http.Response response;
    try {
      final post = switch (request.abortTrigger) {
        final abort? => http.AbortableRequest(
          'POST',
          endpoint,
          abortTrigger: abort,
        ),
        null => http.Request('POST', endpoint),
      };
      // A redirect may change a POST to a GET or forward request data.
      // Let the caller correct the endpoint before sending another operation.
      post.followRedirects = false;
      post.headers.addAll(headers);
      if (requestHeaders case final provide?) {
        post.headers.addAll(await provide(request));
      }
      post.bodyBytes = utf8.encode(encoded);
      // A timed-out asynchronous header lookup may still complete.
      if (_closed || request.isAborted) {
        throw StateError('Request stopped before sending.');
      }
      request._stage = GraphQLRequestStage.inFlight;
      final incoming = await client.send(post);
      request._stage = GraphQLRequestStage.response;
      request._statusCode = incoming.statusCode;
      request._retryAfter = parseRetryAfter(incoming.headers);
      response = await http.Response.fromStream(incoming);
    } catch (error, trace) {
      // A nested request in a credential callback may itself have a status
      // or timeout. That information belongs to the cause, not this POST.
      Error.throwWithStackTrace(
        GraphQLTransportException(
          'Could not complete the GraphQL request.',
          requestStage: request._stage,
          statusCode: request._statusCode,
          retryAfter: request._retryAfter,
          cause: error,
        ),
        trace,
      );
    }
    if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
      throw GraphQLTransportException(
        'The server redirected the GraphQL request. Check the endpoint URL.',
        statusCode: response.statusCode,
        retryAfter: request._retryAfter,
        requestStage: GraphQLRequestStage.response,
      );
    }
    final successful = response.statusCode >= 200 && response.statusCode < 300;
    if (!successful && !_hasGraphQLMediaType(response.headers)) {
      throw GraphQLTransportException(
        'The server returned an unsuccessful status.',
        statusCode: response.statusCode,
        retryAfter: request._retryAfter,
        requestStage: GraphQLRequestStage.response,
      );
    }

    return _ResponseParser(request).decodeJson(response.bodyBytes);
  }

  static bool _hasGraphQLMediaType(Map<String, String> headers) {
    final value = singleHeader(headers, 'content-type');
    if (value == null) return false;
    const graphql = 'application/graphql-response+json';
    if (value == graphql) return true;
    // A comma can separate multiple fields or belong to a quoted parameter.
    try {
      return http.MediaType.parse(value).mimeType == graphql;
    } on FormatException {
      return false;
    }
  }
}

GraphQLProtocolException _variableError(Object cause) =>
    GraphQLProtocolException(
      'Could not encode the operation variables.',
      requestStage: GraphQLRequestStage.beforeSend,
      cause: cause,
    );

const _streamParser = _ResponseParser(null);

// Keep HTTP metadata through every nested parsing step without passing it in
// the GraphQL envelope or allocating a parser for each result.
extension type const _ResponseParser(GraphQLRequest? _request) {
  Map<String, Object?> decodeJson(List<int> bytes) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException catch (error, stackTrace) {
      Error.throwWithStackTrace(
        GraphQLProtocolException(
          'The response is not valid UTF-8 JSON.',
          requestStage: GraphQLRequestStage.response,
          statusCode: _request?._statusCode,
          retryAfter: _request?._retryAfter,
          cause: error,
        ),
        stackTrace,
      );
    }
    return _jsonObject(decoded, 'The response must be a JSON object.');
  }

  GraphQLProtocolException _invalidResponse(String message) =>
      GraphQLProtocolException(
        message,
        requestStage: GraphQLRequestStage.response,
        statusCode: _request?._statusCode,
        retryAfter: _request?._retryAfter,
      );

  GraphQLResult<Map<String, Object?>> parse(Map<String, Object?> response) {
    final data = response['data'];
    final errors = response['errors'];
    if (!response.containsKey('data') && !response.containsKey('errors')) {
      throw _invalidResponse('The response must contain data or errors.');
    }
    if (response.containsKey('errors') &&
        (errors is! List<Object?> || errors.isEmpty)) {
      throw _invalidResponse('Response errors must be a non-empty list.');
    }
    return GraphQLResult(
      statusCode: _request?._statusCode,
      retryAfter: _request?._retryAfter,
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
      throw _invalidResponse('Each GraphQL error must have a string message.');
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
      throw _invalidResponse('GraphQL error $field must be a list.');
    }
    return value.map(parse).toList();
  }

  GraphQLErrorLocation _parseLocation(Object? entry) {
    final location = _jsonObject(
      entry,
      'Each error location must be an object.',
    );
    final line = location['line'];
    final column = location['column'];
    if (line is! int || line < 1 || column is! int || column < 1) {
      throw _invalidResponse(
        'Error locations must have positive integer line and column numbers.',
      );
    }
    return GraphQLErrorLocation(line: line, column: column);
  }

  Object _parsePathSegment(Object? segment) {
    if (segment is String || (segment is int && segment >= 0)) return segment!;
    throw _invalidResponse(
      'Error paths must contain names and zero-based list indices.',
    );
  }

  Map<String, Object?>? _extensions(Map<String, Object?> object) =>
      object.containsKey('extensions')
      ? _jsonObject(object['extensions'], 'Extensions must be an object.')
      : null;

  Map<String, Object?> _jsonObject(Object? value, String message) {
    if (value is Map<String, Object?>) return value;
    throw _invalidResponse(message);
  }
}
