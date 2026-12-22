import 'package:web_socket_channel/web_socket_channel.dart';

/// Uses the platform's WebSocket API, which owns the handshake.
final class SocketConnector {
  static const supportsUpgradeHeaders = false;

  WebSocketChannel connect(
    Uri endpoint,
    String protocol,
    Map<String, String>? headers,
  ) => WebSocketChannel.connect(endpoint, protocols: [protocol]);

  // A browser does not distinguish an HTTP rejection from a network error.
  ({int? status, bool transient}) classify(Object error) =>
      (status: null, transient: false);

  void close() {}
}
