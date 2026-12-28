import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;

import 'shared.dart';

// Capture the actual response so a moving feed can be checked against
// the same bytes, independently of the earlier executeRaw request.
class _Capture extends PublicClient {
  _Capture(super.id, super.stage);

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
  final stage = Platform.environment['STAGE']!;
  final capture = _Capture(id, stage);
  final client = connect(c, capture);
  try {
    if (!deepEquals(query.variables, c['variables'])) {
      throw StateError('Variable encoding mismatch');
    }
    final offline = Platform.environment['REPLAY'] == '1';
    final String body;
    final T data;
    if (offline) {
      body = file.readAsStringSync();
      data = query.decode((jsonDecode(body) as Json)['data'] as Json);
    } else {
      final r = await client.execute(query);
      if (r.errors.isNotEmpty) throw StateError(r.errors.first.message);
      data = r.dataOrThrow;
      body = capture.body;
    }
    final wire = jsonDecode(body) as Json;
    if ((wire['errors'] as List<dynamic>?)?.isNotEmpty ?? false) {
      throw StateError('Cached response contains GraphQL errors');
    }
    if (read(data) != probe(c, wire['data'])) {
      throw StateError('Typed field mismatch');
    }
    final other = query.decode((jsonDecode(body) as Json)['data'] as Json);
    if (data != other || data.hashCode != other.hashCode) {
      throw StateError('Equality mismatch');
    }
    if (!offline) file.writeAsStringSync(body);
    capture.record();
    print('ok $stage $id');
  } catch (e) {
    capture.record(error: e);
  } finally {
    client.close();
    capture.close();
  }
}
