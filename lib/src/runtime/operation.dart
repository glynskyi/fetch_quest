/// A named GraphQL query or mutation and its response decoder.
abstract interface class Operation<T> {
  /// The GraphQL document, including any fragments used by this operation.
  String get document;

  /// The name of the operation to execute within [document].
  String get operationName;

  /// The JSON-compatible values to send as variables.
  Map<String, Object?> get variables;

  /// Decodes a non-null GraphQL data object.
  T decode(Map<String, Object?> data);
}

/// A query that can be executed again when data changes.
///
/// Generated queries implement this interface so they can be passed to
/// `GraphQLClient.watchQuery` as well as `GraphQLClient.execute`. Generated
/// mutations implement only [Operation] to prevent accidental repeat writes.
abstract interface class GraphQLQuery<T> implements Operation<T> {}

/// A named GraphQL subscription and its decoder for each event.
abstract interface class Subscription<T> {
  /// The GraphQL document, including any fragments used by this subscription.
  String get document;

  /// The name of the subscription to execute within [document].
  String get operationName;

  /// The JSON-compatible values to send as variables.
  Map<String, Object?> get variables;

  /// Decodes a non-null GraphQL data object.
  T decode(Map<String, Object?> data);
}
