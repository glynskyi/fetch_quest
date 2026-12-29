/// Opt-in recovery for mutations with uncertain delivery.
library;

import 'fetch_quest.dart';

/// What the caller can conclude after one mutation and at most one query.
enum MutationState {
  /// The client failed before handing off the mutation.
  notSent,

  /// The server reported a definitive rejection according to the caller.
  rejected,

  /// The mutation response confirmed the requested change.
  confirmed,

  /// A query saw the desired state. Another writer may be responsible.
  observed,

  /// The mutation may have succeeded, even if a query saw stale data.
  uncertain,
}

/// The response or exception from one step of [reconcileMutation].
final class MutationAttempt<T> {
  MutationAttempt._(this.result, this.exception, this.stage, this.statusCode);

  /// The original typed response, including partial data and GraphQL errors.
  final GraphQLResult<T>? result;

  /// The transport or protocol exception when no typed response was available.
  final Exception? exception;

  /// The last known delivery stage, if available.
  final GraphQLRequestStage? stage;

  /// The HTTP status of this attempt, if available.
  final int? statusCode;

  /// The server's requested delay when the HTTP response included one.
  Duration? get retryAfter => switch (exception) {
    GraphQLTransportException(:final retryAfter) => retryAfter,
    GraphQLProtocolException(:final retryAfter) => retryAfter,
    _ => result?.retryAfter,
  };

  bool _matches(bool Function(T) predicate) {
    final status = statusCode;
    if (status != null && (status < 200 || status >= 300)) return false;
    final response = result;
    final data = response?.data;
    return data != null && response!.errors.isEmpty && predicate(data);
  }
}

/// Evidence from the mutation and its optional follow-up query.
final class MutationOutcome<M, Q> {
  MutationOutcome._(this.state, this.write, [this.read]);

  /// The conclusion supported by the write and any follow-up read.
  final MutationState state;

  /// The original mutation attempt, retained even if the query fails.
  final MutationAttempt<M> write;

  /// The follow-up query attempt, or null when the read was skipped.
  final MutationAttempt<Q>? read;
}

/// Executes [mutation] once and checks [query] at most once.
///
/// After an ambiguous write, HTTP 429 or a positive
/// [MutationAttempt.retryAfter] skips the immediate query. The outcome is
/// [MutationState.uncertain] with no read. Schedule a later query in the
/// application. This helper never waits for a retry or repeats the mutation.
///
/// Use [isRejected] for definitive rejections such as your server's validation
/// errors. It runs before [confirms] on every typed mutation response.
/// [confirms] and [matches] only see non-null data with no GraphQL errors
/// and a successful HTTP status (or no status for custom transports).
/// Check the entity identity and requested state in both predicates.
///
/// [writeTimeout] defaults to the client's request timeout. The independent
/// [readTimeout] begins with the query. Both must be positive when supplied.
/// Transport and protocol exceptions are retained in the outcome. Other
/// exceptions, including exceptions from the predicates, propagate.
Future<MutationOutcome<M, Q>> reconcileMutation<M, Q>(
  GraphQLClient client,
  GraphQLMutation<M> mutation, {
  required GraphQLQuery<Q> query,
  required bool Function(GraphQLResult<M>) isRejected,
  required bool Function(M) confirms,
  required bool Function(Q) matches,
  Duration? writeTimeout,
  Duration readTimeout = const Duration(seconds: 5),
}) async {
  if (readTimeout <= Duration.zero) {
    throw ArgumentError.value(readTimeout, 'readTimeout', 'Must be positive.');
  }
  final write = await _attempt(client, mutation, writeTimeout);
  if (write.stage == GraphQLRequestStage.beforeSend) {
    return MutationOutcome._(MutationState.notSent, write);
  }
  if (write.result case final result? when isRejected(result)) {
    return MutationOutcome._(MutationState.rejected, write);
  }
  if (write._matches(confirms)) {
    return MutationOutcome._(MutationState.confirmed, write);
  }
  if (write.statusCode == 429 ||
      (write.retryAfter ?? Duration.zero) > Duration.zero) {
    return MutationOutcome._(MutationState.uncertain, write);
  }
  final read = await _attempt(client, query, readTimeout);
  return MutationOutcome._(
    read._matches(matches) ? MutationState.observed : MutationState.uncertain,
    write,
    read,
  );
}

Future<MutationAttempt<T>> _attempt<T>(
  GraphQLClient client,
  Operation<T> operation,
  Duration? timeout,
) async {
  try {
    final result = await client.execute(operation, timeout: timeout);
    return MutationAttempt._(
      result,
      null,
      GraphQLRequestStage.response,
      result.statusCode,
    );
  } on GraphQLTransportException catch (error) {
    return MutationAttempt._(null, error, error.requestStage, error.statusCode);
  } on GraphQLProtocolException catch (error) {
    return MutationAttempt._(null, error, error.requestStage, error.statusCode);
  }
}
