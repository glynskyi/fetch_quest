import 'package:web_socket_channel/web_socket_channel.dart';

/// Uses the platform's WebSocket API, which owns the handshake.
final class SocketConnector {
  WebSocketChannel connect(Uri endpoint, String protocol) =>
      WebSocketChannel.connect(endpoint, protocols: [protocol]);

  void close() {}
}
