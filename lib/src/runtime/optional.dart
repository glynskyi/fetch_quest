import 'equality.dart';

/// A value that can be omitted from input independently of being null.
///
/// Two present values are equal if they hold the same contents. An omitted
/// value never equals a present one, even if that holds null.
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

  @override
  bool operator ==(Object other) => other is Absent<Object?>;

  @override
  int get hashCode => 0;
}

/// An explicitly supplied input value.
final class Present<T> extends Optional<T> {
  /// Creates an explicitly supplied input value.
  const Present(this.value) : super._();

  /// The supplied value, which may be null when [T] is nullable.
  final T value;

  @override
  bool operator ==(Object other) =>
      other is Present<Object?> && deepEquals(value, other.value);

  @override
  int get hashCode => deepHash(value);
}
