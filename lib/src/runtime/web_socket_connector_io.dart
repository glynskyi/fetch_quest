import 'dart:io';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Owns the HTTP upgrade until the native WebSocket detaches its socket.
final class SocketConnector {
  static const supportsUpgradeHeaders = true;
  static const supportsPingInterval = true;

  HttpClient? _client;
  bool _closed = false;

  IOWebSocketChannel? connect(
    Uri endpoint,
    String protocol,
    Map<String, String>? headers,
    Duration? pingInterval,
  ) {
    final client = HttpClient();
    // HttpOverrides can end the session while constructing the client.
    if (_closed) {
      client.close(force: true);
      return null;
    }
    _client = client;
    return IOWebSocketChannel.connect(
      endpoint,
      protocols: [protocol],
      headers: headers,
      pingInterval: pingInterval,
      customClient: client,
    );
  }

  ({int? status, bool transient}) classify(Object error) {
    final cause = error is WebSocketChannelException ? error.inner : error;
    final status = cause is WebSocketException ? cause.httpStatusCode : null;
    return (
      status: status,
      transient:
          cause is SocketException || const {502, 503, 504}.contains(status),
    );
  }

  // Closing a channel's sink alone waits indefinitely for a stalled upgrade.
  void close() {
    _closed = true;
    final client = _client;
    _client = null;
    client?.close(force: true);
  }
}
