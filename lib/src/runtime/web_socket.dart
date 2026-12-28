import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'client.dart';
import 'result.dart';
import 'web_socket_connector.dart'
    if (dart.library.io) 'web_socket_connector_io.dart';

/// Runs each subscription over its own `graphql-transport-ws` WebSocket.
///
/// The transport can be shared across clients. A listener owns its connection
/// until cancellation, completion or failure. Retries are opt-in.
final class WebSocketSubscriptionTransport
    implements GraphQLSubscriptionTransport {
  /// Connects to [endpoint] using the `ws` or `wss` scheme.
  ///
  /// [connectionParams] supplies the optional JSON payload of connection_init
  /// before each connection. [ackTimeout] starts when connection_init is sent.
  const WebSocketSubscriptionTransport(
    this.endpoint, {
    this.connectionParams,
    this.upgradeHeaders,
    this.allowSingleError = false,
    this.reconnectDelays = const [],
    this.onResubscribe,
    this.repeatLastReconnectDelay = false,
    this.resetRetriesAfter,
    this.pingInterval,
    this.ackTimeout = const Duration(seconds: 10),
    this.connectTimeout = const Duration(seconds: 30),
  });

  /// The WebSocket endpoint.
  final Uri endpoint;

  /// Supplies authentication or other server-specific connection parameters.
  final FutureOr<Map<String, Object?>> Function()? connectionParams;

  /// Supplies HTTP upgrade headers before each native connection attempt.
  ///
  /// Browsers reject this option with a [GraphQLTransportException] before
  /// calling either callback. Use [connectionParams] for browser credentials.
  final FutureOr<Map<String, String>> Function()? upgradeHeaders;

  /// Accepts a single GraphQL error object as the payload of an `error` frame.
  ///
  /// Defaults to false, requiring the protocol's non-empty list. When enabled,
  /// the client validates the object as a one-element list. This option does
  /// not change how `next` frames are parsed.
  final bool allowSingleError;

  /// Delays before successive retries after transient connection failures.
  ///
  /// The default empty list disables reconnects. Each subscription snapshots
  /// this schedule once. By default the budget lasts for the whole stream.
  /// Resubscribing can skip or repeat events. There is no replay or deduplication.
  final List<Duration> reconnectDelays;

  /// Called after each repeat `subscribe` frame is queued for a listener.
  ///
  /// This transport-wide observer runs before the individual callback on
  /// [GraphQLClient.subscribe] or [GraphQLClient.subscribeRaw]. Closing the
  /// client here also disables the individual callback.
  ///
  /// This runs even on quiet streams, without waiting for an event. It does
  /// not confirm server receipt or replay missed events. The first send is
  /// excluded, even if it took several attempts to establish the connection.
  ///
  /// The callback receives the original request. Keep nested variables
  /// immutable if you use them to refresh data. Event delivery does not wait
  /// for a refresh. Handle refresh errors in your app. Uncaught callback errors
  /// go to the listener's [Zone] without interrupting the subscription.
  final void Function(GraphQLRequest request)? onResubscribe;

  /// Keeps retrying transient failures at the last [reconnectDelays] interval.
  ///
  /// Defaults to false. When enabled, the schedule must be non-empty and its
  /// final delay must be at least one millisecond. [resetRetriesAfter] can
  /// still restart the schedule. Cancellation, completion and terminal errors
  /// stop retries.
  final bool repeatLastReconnectDelay;

  /// Restores the full [reconnectDelays] schedule after this much uninterrupted
  /// time subscribed on one socket. Must be positive when supplied.
  ///
  /// Time starts when the client sends `subscribe`, even for quiet streams.
  /// Defaults to null, which keeps the retry budget fixed.
  final Duration? resetRetriesAfter;

  /// Sends native WebSocket control pings to detect unresponsive peers.
  ///
  /// The peer has one interval to return a pong before the socket closes
  /// and the usual [reconnectDelays] apply. Defaults to null (disabled).
  /// Requires at least one millisecond. Browsers reject this option with
  /// a [GraphQLTransportException] before either credential callback runs.
  final Duration? pingInterval;

  /// The maximum wait for the server to acknowledge connection_init.
  final Duration ackTimeout;

  /// The maximum wait for the WebSocket handshake.
  final Duration connectTimeout;

  void _validateOptions(List<Duration> delays) {
    if (repeatLastReconnectDelay &&
        (delays.isEmpty || delays.last.inMilliseconds < 1)) {
      throw const GraphQLTransportException(
        'WebSocket repeatLastReconnectDelay requires a final delay '
        'of at least one millisecond in reconnectDelays.',
      );
    }
    final interval = pingInterval;
    if (interval != null && !SocketConnector.supportsPingInterval) {
      throw const GraphQLTransportException(
        'WebSocket pingInterval is unsupported in browsers.',
      );
    }
    if (interval != null && interval.inMilliseconds < 1) {
      throw const GraphQLTransportException(
        'WebSocket pingInterval must be at least one millisecond.',
      );
    }
    final resetAfter = resetRetriesAfter;
    if (resetAfter != null && resetAfter <= Duration.zero) {
      throw const GraphQLTransportException(
        'WebSocket resetRetriesAfter must be positive.',
      );
    }
    if (upgradeHeaders != null && !SocketConnector.supportsUpgradeHeaders) {
      throw const GraphQLTransportException(
        'WebSocket upgradeHeaders are unsupported in browsers. '
        'Use connectionParams instead.',
      );
    }
  }

  @override
  Stream<Map<String, Object?>> subscribe(GraphQLRequest request) =>
      _SocketOperation(this, request).stream;
}

const _protocol = 'graphql-transport-ws';
// IDs need only be unique within one connection.
const _id = '1';
const _transientCloseCodes = {null, 1001, 1005, 1006, 1011, 1012, 1013, 1014};

enum _Phase { connecting, awaitingAck, subscribed }

final class _SocketOperation {
  _SocketOperation(this.transport, this.request)
    : _delays = List<Duration>.of(transport.reconnectDelays) {
    _output.onListen = () {
      if (transport.onResubscribe case final notify?) {
        _onResubscribe = Zone.current.bindUnaryCallbackGuarded(notify);
      }
      _connect();
    };
    _output.onCancel = () => _finish(cancel: true);
  }

  final WebSocketSubscriptionTransport transport;
  final GraphQLRequest request;
  final _output = StreamController<Map<String, Object?>>();
  final List<Duration> _delays;
  int _nextDelay = 0;
  bool _subscribedOnce = false;
  void Function(GraphQLRequest)? _onResubscribe;
  // Reuse the exact wire variables even if a nested input changes later.
  late final _subscribe = _encode({
    'id': _id,
    'type': 'subscribe',
    'payload': request.toJson(),
  });
  late _SocketAttempt _attempt;
  Timer? _backoff;

  Stream<Map<String, Object?>> get stream => _output.stream;

  void _connect() {
    _attempt = _SocketAttempt(this);
    unawaited(_attempt.connect());
  }

  void _didSubscribe() {
    if (!_subscribedOnce) {
      _subscribedOnce = true;
      return;
    }
    _onResubscribe?.call(request);
    request.notifyResubscribed();
  }

  bool _retry() {
    // Check only on failure, so an idle subscription needs no reset timer.
    final resetAfter = transport.resetRetriesAfter;
    final elapsed = _attempt._subscribedFor?.elapsed;
    if (resetAfter != null && elapsed != null && elapsed >= resetAfter) {
      _nextDelay = 0;
    }
    final exhausted = _nextDelay == _delays.length;
    if (exhausted && !transport.repeatLastReconnectDelay) return false;
    final delay = exhausted ? _delays.last : _delays[_nextDelay++];
    unawaited(_attempt.close());
    _backoff = Timer(delay, () {
      if (_output.isPaused) {
        _output.onResume = () {
          _output.onResume = null;
          _connect();
        };
      } else {
        _connect();
      }
    });
    return true;
  }

  Future<void> _finish({bool cancel = false, int code = 1000}) async {
    if (_output.isClosed) return;
    _backoff?.cancel();
    _output.onResume = null;
    unawaited(_output.close());
    await _attempt.close(cancel: cancel, code: code);
  }
}

// A late handshake, timer or close from a previous socket must never affect
// the next one. Each attempt owns its own connector and protocol state.
final class _SocketAttempt {
  _SocketAttempt(this.operation);

  final _SocketOperation operation;
  WebSocketSubscriptionTransport get transport => operation.transport;
  var _closed = false;
  final _connector = SocketConnector();
  WebSocketChannel? _channel;
  StreamSubscription<Object?>? _incoming;
  Timer? _deadline;
  Stopwatch? _subscribedFor;
  var _phase = _Phase.connecting;

  Future<void> connect() async {
    try {
      transport._validateOptions(operation._delays);
      final getHeaders = transport.upgradeHeaders;
      final headers = getHeaders == null
          ? null
          : Map<String, String>.of(await getHeaders());
      if (_closed) return;
      final params = await transport.connectionParams?.call();
      if (_closed) return;
      final init = _encode({'type': 'connection_init', 'payload': ?params});
      final channel = _channel = _connector.connect(
        transport.endpoint,
        _protocol,
        headers,
        transport.pingInterval,
      );
      // Connection failures can surface on both ready and the stream.
      // Keep reading control messages even while event delivery is paused.
      _incoming = channel.stream.listen(
        _receive,
        onError: _socketError,
        onDone: () => _fail(
          GraphQLTransportException(
            'The WebSocket closed before the operation finished.',
            closeCode: channel.closeCode,
          ),
          StackTrace.current,
          transient: _transientCloseCodes.contains(channel.closeCode),
        ),
      );
      _deadline = Timer(transport.connectTimeout, () {
        _fail(
          GraphQLTransportException(
            'WebSocket handshake timed out.',
            cause: TimeoutException(
              'WebSocket handshake',
              transport.connectTimeout,
            ),
          ),
          StackTrace.current,
          transient: true,
        );
      });
      try {
        await channel.ready;
      } catch (error, trace) {
        _socketError(error, trace);
        return;
      }
      if (_closed) return;
      _connector.close();
      _deadline?.cancel();
      if (channel.protocol != _protocol) {
        throw const GraphQLProtocolException(
          'The server did not negotiate graphql-transport-ws.',
        );
      }
      channel.sink.add(init);
      _phase = _Phase.awaitingAck;
      _deadline = Timer(transport.ackTimeout, () {
        _fail(
          GraphQLTransportException(
            'Timed out waiting for connection_ack.',
            cause: TimeoutException('connection_ack', transport.ackTimeout),
          ),
          StackTrace.current,
          closeCode: 4504,
        );
      });
    } catch (error, trace) {
      _fail(error, trace);
    }
  }

  void _socketError(Object error, StackTrace trace) {
    final failure = _connector.classify(error);
    _fail(
      GraphQLTransportException(
        'The GraphQL WebSocket failed.',
        statusCode: failure.status,
        cause: error,
      ),
      trace,
      transient: failure.transient,
    );
  }

  void _receive(Object? frame) {
    if (_closed) return;
    try {
      if (frame is! String) {
        throw const GraphQLProtocolException(
          'Expected a WebSocket text message.',
        );
      }
      final Object? message = jsonDecode(frame);
      if (message is! Map<String, Object?>) {
        throw const GraphQLProtocolException(
          'Expected a WebSocket JSON object.',
        );
      }
      final type = message['type'];
      final payload = message['payload'];
      switch (type) {
        case 'ping':
        case 'pong':
        case 'connection_ack':
          if (payload != null && payload is! Map<String, Object?>) {
            throw const GraphQLProtocolException('Invalid connection payload.');
          }
          if (type == 'ping') {
            _channel!.sink.add(_encode({'type': 'pong', 'payload': ?payload}));
          } else if (type == 'connection_ack') {
            if (_phase != _Phase.awaitingAck) {
              throw const GraphQLProtocolException(
                'Unexpected connection_ack.',
              );
            }
            _deadline!.cancel();
            _channel!.sink.add(operation._subscribe);
            _phase = _Phase.subscribed;
            if (transport.resetRetriesAfter != null) {
              _subscribedFor = Stopwatch()..start();
            }
            operation._didSubscribe();
          }
        case 'next':
        case 'error':
        case 'complete':
          if (_phase != _Phase.subscribed || message['id'] != _id) {
            throw const GraphQLProtocolException(
              'Unexpected subscription message.',
            );
          }
          if (type == 'next') {
            if (payload is! Map<String, Object?>) {
              throw const GraphQLProtocolException('Invalid next payload.');
            }
            operation._output.add(payload);
          } else {
            if (type == 'error') {
              final errors = switch (payload) {
                List<Object?> list when list.isNotEmpty => list,
                Map<String, Object?> error
                    when transport.allowSingleError &&
                        error['message'] is String =>
                  [error],
                _ => throw const GraphQLProtocolException(
                  'Invalid error payload.',
                ),
              };
              operation._output.add({'errors': errors});
            }
            unawaited(operation._finish());
          }
        default:
          throw const GraphQLProtocolException(
            'Unknown WebSocket message type.',
          );
      }
    } on FormatException catch (error, trace) {
      _fail(
        GraphQLProtocolException('Invalid WebSocket JSON.', cause: error),
        trace,
      );
    } catch (error, trace) {
      _fail(error, trace);
    }
  }

  void _fail(
    Object error,
    StackTrace trace, {
    int? closeCode,
    bool transient = false,
  }) {
    if (_closed || (transient && operation._retry())) return;
    operation._output.addError(
      error is GraphQLProtocolException || error is GraphQLTransportException
          ? error
          : GraphQLTransportException(
              'The GraphQL WebSocket failed.',
              cause: error,
            ),
      trace,
    );
    unawaited(
      operation._finish(
        code: closeCode ?? (error is GraphQLProtocolException ? 4400 : 1000),
      ),
    );
  }

  Future<void> close({bool cancel = false, int code = 1000}) async {
    if (_closed) return;
    _closed = true;
    _deadline?.cancel();
    _connector.close();
    final channel = _channel;
    if (channel == null) return;
    // A close may race a peer disconnect, or precede the WebSocket handshake.
    // Avoid waiting on a pending handshake during cancellation.
    await _incoming?.cancel();
    try {
      if (cancel && _phase == _Phase.subscribed) {
        channel.sink.add(_encode({'id': _id, 'type': 'complete'}));
      }
    } finally {
      channel.sink.close(code).ignore();
    }
  }
}

String _encode(Map<String, Object?> message) {
  try {
    return jsonEncode(message);
  } on JsonUnsupportedObjectError catch (error, trace) {
    Error.throwWithStackTrace(
      GraphQLProtocolException(
        'Could not encode the WebSocket message.',
        cause: error,
      ),
      trace,
    );
  }
}
