import 'package:source_span/source_span.dart';

/// Stable names used in version 1 validation reports.
enum ValidationCode {
  graphqlSyntax,
  graphqlValidation,
  invalidDefault,
  invalidEnumDefault,
  invalidIntrospection,
  invalidConfig,
  invalidScalarMapping,
  undeclaredScalar,
  invalidInput,
  inputError,
}

/// Keeps the human diagnostic separate from facts safe to include in a report.
/// Store coordinates only, so the exception doesn't retain the source file.
final class ValidationFailure extends FormatException {
  ValidationFailure(
    super.message,
    this.code, {
    this.file,
    SourceLocation? location,
    this.convertedSdl = false,
    this.owner,
    this.scalar,
  }) : line = location == null ? null : location.line + 1,
       column = location == null ? null : location.column + 1;

  final ValidationCode code;
  final String? file;
  final int? line;
  final int? column;
  final bool convertedSdl;
  final String? owner;
  final String? scalar;
}
