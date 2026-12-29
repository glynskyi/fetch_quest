/// Opt-in recovery for mutations with uncertain delivery.
library;

import 'dart:async';

import 'fetch_quest.dart';
import 'src/runtime/client.dart' show ClientLifetime, delayedQuery;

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

  MutationAttempt._response(GraphQLResult<T> result)
    : this._(result, null, GraphQLRequestStage.response, result.statusCode);

  static MutationAttempt<T>? _failure<T>(Object error) => switch (error) {
    GraphQLTransportException() => MutationAttempt._(
      null,
      error,
      error.requestStage,
      error.statusCode,
    ),
    GraphQLProtocolException() => MutationAttempt._(
      null,
      error,
      error.requestStage,
      error.statusCode,
    ),
    _ => null,
  };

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
  MutationOutcome._(this.state, this.write, {this.read, this._deferred});

  MutationOutcome._afterRead(
    MutationAttempt<M> write,
    MutationAttempt<Q> read,
    bool Function(Q) matches,
  ) : this._(
        read._matches(matches)
            ? MutationState.observed
            : MutationState.uncertain,
        write,
        read: read,
      );

  /// The conclusion supported by the write and any follow-up read.
  final MutationState state;

  /// The original mutation attempt, retained even if the query fails.
  final MutationAttempt<M> write;

  /// The follow-up query attempt, or null when the read was skipped.
  final MutationAttempt<Q>? read;

  ClientLifetime? _deferred;

  /// Whether this uncertain write still has its skipped query available.
  ///
  /// Closing the original client or listening for recovery consumes the read.
  bool get canRecover => _deferred?.isClosed == false;

  /// Waits once, then checks [query] against [matches] without replaying the
  /// mutation. Use the same entity and expected state as in [reconcileMutation].
  ///
  /// Use the same [client] that sent the mutation. A listener using another
  /// client receives a [StateError] without claiming the read. Keep each
  /// client's credentials scoped to one account.
  ///
  /// Listening starts the full positive [MutationAttempt.retryAfter] delay.
  /// For HTTP 429 with no positive delay, the wait is [fallbackBackoff].
  /// [readTimeout] starts with the query. Both arguments must be positive.
  ///
  /// The single-subscription stream emits a new outcome with the original
  /// [write] and the same read semantics as [reconcileMutation]. Listening
  /// when [canRecover] is false produces a [StateError]. Only the first
  /// listener can claim the read, even across separate calls.
  ///
  /// Cancel the subscription on sign-out. This cancels the wait or signals
  /// [GraphQLRequest.abortTrigger] on a pending query and drops late replies.
  /// Closing the client also ends a pending recovery without an outcome.
  /// Cancellation consumes the opportunity to recover this outcome.
  Stream<MutationOutcome<M, Q>> recoverAfterBackoff(
    GraphQLClient client, {
    required GraphQLQuery<Q> query,
    required bool Function(Q) matches,
    required Duration fallbackBackoff,
    Duration readTimeout = const Duration(seconds: 5),
  }) {
    _checkPositive(fallbackBackoff, 'fallbackBackoff');
    _checkPositive(readTimeout, 'readTimeout');
    final lifetime = ClientLifetime.of(client);
    final output = StreamController<MutationAttempt<Q>>();
    StreamSubscription<GraphQLResult<Q>>? pending;
    output.onListen = () {
      if (!canRecover) {
        output.addError(StateError('No deferred query is available.'));
        unawaited(output.close());
        return;
      }
      if (!identical(_deferred, lifetime)) {
        output.addError(StateError('Recovery requires the original client.'));
        unawaited(output.close());
        return;
      }
      _deferred = null;
      final hint = write.retryAfter ?? Duration.zero;
      final results = delayedQuery(
        client,
        query,
        delay: hint > Duration.zero ? hint : fallbackBackoff,
        timeout: readTimeout,
      );
      pending = results.listen(
        (result) => output.add(MutationAttempt._response(result)),
        onError: (Object error, StackTrace trace) {
          final failure = MutationAttempt._failure<Q>(error);
          if (failure == null) {
            output.addError(error, trace);
          } else {
            output.add(failure);
          }
        },
        onDone: output.close,
      );
    };
    output.onCancel = () => pending?.cancel();
    // A paused listener may still have a completed response queued when
    // the account changes. Check again before invoking the caller's predicate.
    return output.stream
        .where((_) => !lifetime.isClosed)
        .map((read) => MutationOutcome._afterRead(write, read, matches));
  }
}

/// Executes [mutation] once and checks [query] at most once.
///
/// After an ambiguous write, HTTP 429 or a positive
/// [MutationAttempt.retryAfter] skips the immediate query. The outcome is
/// [MutationState.uncertain] with no read. To opt into a delayed query,
/// see [MutationOutcome.recoverAfterBackoff]. This helper never waits for
/// a retry or repeats the mutation.
///
/// Closing [client] before or during a follow-up read preserves the [mutation]
/// attempt. If no read completed, the outcome stays [MutationState.uncertain]
/// with no read and no further recovery. An already closed client cannot
/// start a mutation.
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
  _checkPositive(readTimeout, 'readTimeout');
  final write = await _write(client, mutation, writeTimeout);
  if (write.stage == GraphQLRequestStage.beforeSend) {
    return MutationOutcome._(MutationState.notSent, write);
  }
  if (write.result case final result? when isRejected(result)) {
    return MutationOutcome._(MutationState.rejected, write);
  }
  if (write._matches(confirms)) {
    return MutationOutcome._(MutationState.confirmed, write);
  }
  final lifetime = ClientLifetime.of(client);
  if (lifetime.isClosed) {
    return MutationOutcome._(MutationState.uncertain, write);
  }
  if (write.statusCode == 429 ||
      (write.retryAfter ?? Duration.zero) > Duration.zero) {
    return MutationOutcome._(
      MutationState.uncertain,
      write,
      deferred: lifetime,
    );
  }
  final read = await _read(client, query, readTimeout);
  if (read == null || lifetime.isClosed) {
    return MutationOutcome._(MutationState.uncertain, write);
  }
  return MutationOutcome._afterRead(write, read, matches);
}

void _checkPositive(Duration value, String name) {
  if (value <= Duration.zero) {
    throw ArgumentError.value(value, name, 'Must be positive.');
  }
}

// A watch with no refresh events performs one read and ends without a
// response if the client closes. A plain execute would outlive the session.
Future<MutationAttempt<T>?> _read<T>(
  GraphQLClient client,
  GraphQLQuery<T> query,
  Duration timeout,
) async {
  final results = client.watchQuery(
    query,
    refreshOn: const Stream<void>.empty(),
    timeout: timeout,
  );
  try {
    await for (final result in results) {
      return MutationAttempt._response(result);
    }
    return null;
  } catch (error) {
    final failure = MutationAttempt._failure<T>(error);
    if (failure == null) rethrow;
    return failure;
  }
}

Future<MutationAttempt<T>> _write<T>(
  GraphQLClient client,
  GraphQLMutation<T> operation,
  Duration? timeout,
) async {
  try {
    return MutationAttempt._response(
      await client.execute(operation, timeout: timeout),
    );
  } catch (error) {
    final failure = MutationAttempt._failure<T>(error);
    if (failure == null) rethrow;
    return failure;
  }
}
