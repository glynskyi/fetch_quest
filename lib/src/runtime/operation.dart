/// A named GraphQL operation and its decoder for the response data.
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
