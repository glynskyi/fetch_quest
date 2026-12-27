import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;

import 'shared.dart';

// Capture the actual response so a moving feed can be checked against
// the same bytes, independently of the earlier executeRaw request.
class _Capture extends PublicClient {
  late String body;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final res = await super.send(request);
    final bytes = await res.stream.toBytes();
    body = utf8.decode(bytes);
    return http.StreamedResponse(
      Stream.value(bytes),
      res.statusCode,
      headers: res.headers,
    );
  }
}

final pending = <String>{};

Future<void> check<T>(
  String id,
  GraphQLQuery<T> query,
  Object? Function(T) read,
) async {
  final c = cases[id]!;
  if (!pending.remove(id)) throw StateError('Duplicate case $id');
  final file = File('cache/$id.typed');
  final capture = _Capture();
  final client = connect(c, capture);
  final stage = Platform.environment['STAGE']!;
  try {
    if (!deepEquals(query.variables, c['variables'])) {
      throw StateError('Variable encoding mismatch');
    }
    T decode() => query.decode(
      (jsonDecode(file.readAsStringSync()) as Json)['data'] as Json,
    );
    final T data;
    if (Platform.environment['REPLAY'] == '1') {
      data = decode();
    } else {
      final r = await client.execute(query);
      if (r.errors.isNotEmpty) throw StateError(r.errors.first.message);
      data = r.dataOrThrow;
      file.writeAsStringSync(capture.body);
    }
    final wire = jsonDecode(file.readAsStringSync()) as Json;
    if ((wire['errors'] as List<dynamic>?)?.isNotEmpty ?? false) {
      throw StateError('Cached response contains GraphQL errors');
    }
    if (read(data) != probe(c, wire['data'])) {
      throw StateError('Typed field mismatch');
    }
    final other = decode();
    if (data != other || data.hashCode != other.hashCode) {
      throw StateError('Equality mismatch');
    }
    capture.record(id, stage);
    print('ok $stage $id');
  } catch (e) {
    capture.record(id, stage, error: e);
  } finally {
    client.close();
    capture.close();
  }
}
