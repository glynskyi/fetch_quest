/// How generated decoders handle an enum member introduced by a newer server.
///
/// The policy never relaxes validation of enum literals in a GraphQL document.
enum UnknownEnumPolicy {
  /// Generate a Dart enum and throw [FormatException] on an unknown member.
  reject,

  /// Generate a sealed type with a known enum and an unknown string case.
  ///
  /// Both expose the original GraphQL spelling through `value`. Invalid names
  /// and non-string JSON values still fail decoding.
  preserve,
}
