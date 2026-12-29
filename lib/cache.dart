/// Optional integration with normalized GraphQL stores.
///
/// Keep one store per endpoint and signed-in user. See the cache guide for
/// examples using package:graphql and Ferry.
library;

import 'package:gql/ast.dart' show DocumentNode;
import 'package:gql/language.dart' show parseString;
import 'package:gql_exec/gql_exec.dart' as gql;

import 'fetch_quest.dart';
import 'src/runtime/client.dart'
    show ClientLifetime, checkTimeout, decodeResult, encodeVariables;

/// A parsed operation and its encoded variables, without HTTP credentials.
typedef CacheRequest = gql.Request;

/// Controls cache access for one [CachedExecution.executeCached] call.
enum CachePolicy {
  /// Use a cached query if available. Send mutations and cache misses.
  cacheFirst,

  /// Always send, then write successful data to the cache.
  networkOnly,

  /// Skip both cache reads and writes.
  noCache,
}

/// Identifies a failed cache action without exposing data or variables.
enum CacheFailure {
  /// The document could not be parsed for the store.
  request,

  /// The store threw or the generated decoder rejected the cached data.
  read,

  /// The store rejected the network data.
  write,
}

/// Connects typed operations to a caller-owned normalized cache.
///
/// Both callbacks must run synchronously. Treat all arguments as read-only.
/// Return null for a missing or incomplete query. The store decides how to
/// identify entities, merge fields, invalidate entries and notify observers.
///
/// ```dart
/// final cache = GraphQLCacheAdapter(
///   read: store.readQuery,
///   write: store.writeQuery,
/// );
/// ```
final class GraphQLCacheAdapter {
  /// Wraps an existing store. [onError] can count cache failures. Its errors
  /// are ignored so a reporting failure cannot mask a completed mutation.
  GraphQLCacheAdapter({
    required this._read,
    required this._write,
    this._onError,
  });

  final Map<String, Object?>? Function(CacheRequest) _read;
  final void Function(CacheRequest, {required Map<String, Object?> data})
  _write;
  final void Function(CacheFailure)? _onError;
  final _documents = <String, DocumentNode>{};

  /// Reads a query without sending it. Returns null on a miss or cache error.
  /// Variable encoding errors propagate as [GraphQLProtocolException].
  T? read<T>(GraphQLQuery<T> query) {
    final request = _request(
      query.document,
      query.operationName,
      encodeVariables(query, snapshot: true),
    );
    return request == null ? null : _lookup(request, query);
  }

  CacheRequest? _request(
    String source,
    String name,
    Map<String, Object?> variables,
  ) {
    try {
      var document = _documents[source];
      if (document == null) {
        document = parseString(source);
        // Retain only a bounded set of syntax trees, never request variables.
        if (_documents.length >= 64) _documents.remove(_documents.keys.first);
        _documents[source] = document;
      }
      return gql.Request(
        operation: gql.Operation(document: document, operationName: name),
        variables: variables,
      );
    } catch (_) {
      _report(CacheFailure.request);
      return null;
    }
  }

  T? _lookup<T>(CacheRequest request, GraphQLQuery<T> query) {
    try {
      final data = _read(request);
      return data == null ? null : query.decode(data);
    } catch (_) {
      _report(CacheFailure.read);
      return null;
    }
  }

  void _report(CacheFailure failure) {
    try {
      _onError?.call(failure);
    } catch (_) {
      // Cache diagnostics are best effort.
    }
  }
}

/// Adds opt-in cached execution without changing [GraphQLClient.execute].
extension CachedExecution on GraphQLClient {
  /// Reads typed queries from [cache] according to [policy]. A cache hit
  /// has no HTTP metadata or extensions. Mutations always go to the server.
  ///
  /// Writes only decoded, non-null response data without GraphQL or HTTP
  /// errors. A failed read falls back to the network. A failed write never
  /// replaces a response or retries the operation. [timeout] applies to the
  /// network step as in [GraphQLClient.execute].
  Future<GraphQLResult<T>> executeCached<T>(
    Operation<T> operation, {
    required GraphQLCacheAdapter cache,
    CachePolicy policy = CachePolicy.cacheFirst,
    Duration? timeout,
  }) async {
    if (policy == CachePolicy.noCache) {
      return execute(operation, timeout: timeout);
    }
    final lifetime = ClientLifetime.of(this);
    if (lifetime.isClosed) throw StateError('The GraphQL client is closed.');
    checkTimeout(timeout, 'timeout');
    final variables = encodeVariables(operation, snapshot: true);
    final document = operation.document;
    final name = operation.operationName;
    final request = cache._request(document, name, variables);
    if (request != null &&
        policy == CachePolicy.cacheFirst &&
        operation is GraphQLQuery<T>) {
      final hit = cache._lookup(request, operation);
      if (hit != null) return GraphQLResult<T>(data: hit);
    }
    final raw = await executeRaw(
      document,
      operationName: name,
      variables: variables,
      timeout: timeout,
    );
    final result = decodeResult(raw, operation.decode);
    final data = raw.data;
    final status = raw.statusCode;
    if (request != null &&
        !lifetime.isClosed &&
        data != null &&
        raw.errors.isEmpty &&
        (status == null || (status >= 200 && status < 300))) {
      try {
        cache._write(request, data: data);
      } catch (_) {
        cache._report(CacheFailure.write);
      }
    }
    return result;
  }
}
