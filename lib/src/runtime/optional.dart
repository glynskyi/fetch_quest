/// A value that can be omitted from input independently of being null.
sealed class Optional<T> {
  const Optional._();

  /// Omits the field or variable from input.
  const factory Optional.absent() = Absent<T>;

  /// Includes [value] in input, including a null value when [T] is nullable.
  const factory Optional.value(T value) = Present<T>;

  /// Includes a non-null [value] and omits the field for null.
  ///
  /// Useful for a patch where null means "leave unchanged". Use
  /// `Optional.value(null)` to explicitly clear a nullable field.
  factory Optional.ifNotNull(T? value) =>
      value == null ? Absent<T>() : Present<T>(value);
}

/// An omitted input value.
final class Absent<T> extends Optional<T> {
  /// Creates an omitted input value.
  const Absent() : super._();
}

/// An explicitly supplied input value.
final class Present<T> extends Optional<T> {
  /// Creates an explicitly supplied input value.
  const Present(this.value) : super._();

  /// The supplied value, which may be null when [T] is nullable.
  final T value;
}
