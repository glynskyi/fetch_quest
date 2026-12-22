import 'dart:io';

import 'package:web_socket_channel/io.dart';

/// Owns the HTTP upgrade until the native WebSocket detaches its socket.
final class SocketConnector {
  HttpClient? _client;

  IOWebSocketChannel connect(Uri endpoint, String protocol) =>
      IOWebSocketChannel.connect(
        endpoint,
        protocols: [protocol],
        customClient: _client = HttpClient(),
      );

  // Closing a channel's sink alone waits indefinitely for a stalled upgrade.
  void close() {
    _client?.close(force: true);
    _client = null;
  }
}
