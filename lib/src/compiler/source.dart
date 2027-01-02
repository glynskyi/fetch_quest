import '../introspection.dart';
import '../validation_failure.dart';

({String text, bool convertedSdl}) loadSchema(
  String schema,
  String schemaName,
  void Function(String message)? onWarning,
) {
  if (!schemaName.toLowerCase().endsWith('.json')) {
    if (RegExp(r'^\s*\{\s*"').hasMatch(schema)) {
      throw ValidationFailure(
        '$schemaName: Expected GraphQL SDL. For introspection JSON use a '
        '.json schema path or call importIntrospection first.',
        ValidationCode.graphqlSyntax,
        file: schemaName,
      );
    }
    return (text: schema, convertedSdl: false);
  }
  final snapshot = importIntrospection(schema, schemaName: schemaName);
  for (final warning in snapshot.warnings) {
    onWarning?.call('$schemaName: $warning');
  }
  return (text: snapshot.sdl, convertedSdl: true);
}
