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
/// until cancellation, completion or failure. There are no automatic retries.
final class WebSocketSubscriptionTransport
    implements GraphQLSubscriptionTransport {
  /// Connects to [endpoint] using the `ws` or `wss` scheme.
  ///
  /// [connectionParams] supplies the optional JSON payload of connection_init
  /// before each connection. [ackTimeout] starts when connection_init is sent.
  const WebSocketSubscriptionTransport(
    this.endpoint, {
    this.connectionParams,
    this.ackTimeout = const Duration(seconds: 10),
    this.connectTimeout = const Duration(seconds: 30),
  });

  /// The WebSocket endpoint.
  final Uri endpoint;

  /// Supplies authentication or other server-specific connection parameters.
  final FutureOr<Map<String, Object?>> Function()? connectionParams;

  /// The maximum wait for the server to acknowledge connection_init.
  final Duration ackTimeout;

  /// The maximum wait for the WebSocket handshake.
  final Duration connectTimeout;

  @override
  Stream<Map<String, Object?>> subscribe(GraphQLRequest request) =>
      _SocketOperation(this, request).stream;
}

const _protocol = 'graphql-transport-ws';
// IDs need only be unique within one connection.
const _id = '1';

enum _Phase { connecting, awaitingAck, subscribed }

final class _SocketOperation {
  _SocketOperation(this.transport, this.request) {
    _output.onListen = _connect;
    _output.onCancel = () => _finish(cancel: true);
  }

  final WebSocketSubscriptionTransport transport;
  final GraphQLRequest request;
  final _output = StreamController<Map<String, Object?>>();
  final _connector = SocketConnector();
  WebSocketChannel? _channel;
  StreamSubscription<Object?>? _incoming;
  Timer? _deadline;
  var _phase = _Phase.connecting;

  Stream<Map<String, Object?>> get stream => _output.stream;

  Future<void> _connect() async {
    try {
      final params = await transport.connectionParams?.call();
      if (_output.isClosed) return;
      final init = _encode({'type': 'connection_init', 'payload': ?params});
      final channel = _channel = _connector.connect(
        transport.endpoint,
        _protocol,
      );
      // Connection failures can surface on both ready and the stream.
      // Keep reading control messages even while event delivery is paused.
      _incoming = channel.stream.listen(
        _receive,
        onError: (Object error, StackTrace trace) => _fail(error, trace),
        onDone: () => _fail(
          GraphQLTransportException(
            'The WebSocket closed before the operation finished.',
            closeCode: channel.closeCode,
          ),
          StackTrace.current,
        ),
      );
      _deadline = Timer(transport.connectTimeout, () {
        _fail(
          const GraphQLTransportException('WebSocket handshake timed out.'),
          StackTrace.current,
        );
      });
      await channel.ready;
      _connector.close();
      _deadline?.cancel();
      if (_output.isClosed) return;
      if (channel.protocol != _protocol) {
        throw const GraphQLProtocolException(
          'The server did not negotiate graphql-transport-ws.',
        );
      }
      channel.sink.add(init);
      _phase = _Phase.awaitingAck;
      _deadline = Timer(transport.ackTimeout, () {
        _fail(
          const GraphQLTransportException(
            'Timed out waiting for connection_ack.',
          ),
          StackTrace.current,
          closeCode: 4504,
        );
      });
    } catch (error, trace) {
      _fail(error, trace);
    }
  }

  void _receive(Object? frame) {
    if (_output.isClosed) return;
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
            _channel!.sink.add(
              _encode({
                'id': _id,
                'type': 'subscribe',
                'payload': request.toJson(),
              }),
            );
            _phase = _Phase.subscribed;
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
            _output.add(payload);
          } else {
            if (type == 'error') {
              if (payload is! List<Object?> || payload.isEmpty) {
                throw const GraphQLProtocolException('Invalid error payload.');
              }
              _output.add({'errors': payload});
            }
            unawaited(_finish());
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

  void _fail(Object error, StackTrace trace, {int? closeCode}) {
    if (_output.isClosed) return;
    _output.addError(
      error is GraphQLProtocolException || error is GraphQLTransportException
          ? error
          : GraphQLTransportException(
              'The GraphQL WebSocket failed.',
              cause: error,
            ),
      trace,
    );
    unawaited(
      _finish(
        code: closeCode ?? (error is GraphQLProtocolException ? 4400 : 1000),
      ),
    );
  }

  Future<void> _finish({bool cancel = false, int code = 1000}) async {
    if (_output.isClosed) return;
    _deadline?.cancel();
    unawaited(_output.close());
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
