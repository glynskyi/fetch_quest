// Ask about individual capabilities. Older servers support different subsets
// of the newer introspection fields and includeDeprecated arguments.
const capabilityQuery = '''
query FetchQuestCapabilities {
  schema: __type(name: "__Schema") { ...Capabilities }
  type: __type(name: "__Type") { ...Capabilities }
  directive: __type(name: "__Directive") { ...Capabilities }
  field: __type(name: "__Field") { ...Capabilities }
  input: __type(name: "__InputValue") { ...Capabilities }
}

fragment Capabilities on __Type {
  fields(includeDeprecated: true) { name args { name } }
}
''';

String introspectionQuery(Map<String, Object?> data) {
  final fields = <String>{};
  final deprecated = <String>{};
  for (final alias in ['schema', 'type', 'directive', 'field', 'input']) {
    final type = data[alias] as Map<String, Object?>;
    final definitions = type['fields'] as List<Object?>;
    if (definitions.isEmpty) throw const FormatException();
    for (final field in definitions.cast<Map<String, Object?>>()) {
      final key = '$alias.${field['name'] as String}';
      fields.add(key);
      for (final arg
          in (field['args'] as List<Object?>).cast<Map<String, Object?>>()) {
        if (arg['name'] == 'includeDeprecated') deprecated.add(key);
      }
    }
  }

  String optional(String key) =>
      fields.contains(key) ? key.split('.').last : '';
  String include(String key) =>
      deprecated.contains(key) ? '(includeDeprecated: true)' : '';

  // A list of non-null lists consumes two levels per list. Truncation
  // beyond this depth is rejected by importIntrospection before writing.
  var reference = 'kind name';
  for (var i = 0; i < 16; i++) {
    reference = 'kind name ofType { $reference }';
  }

  return '''
query IntrospectionQuery {
  __schema {
    ${optional('schema.description')}
    queryType { kind name }
    mutationType { kind name }
    subscriptionType { kind name }
    types {
      kind name description
      ${optional('type.specifiedByURL')}
      ${optional('type.isOneOf')}
      fields(includeDeprecated: true) {
        name description
        args${include('field.args')} { ...InputValue }
        type { ...TypeRef }
        isDeprecated deprecationReason
      }
      inputFields${include('type.inputFields')} { ...InputValue }
      interfaces { kind name }
      enumValues(includeDeprecated: true) {
        name description isDeprecated deprecationReason
      }
      possibleTypes { kind name }
    }
    directives${include('schema.directives')} {
      name description locations
      ${optional('directive.isRepeatable')}
      ${optional('directive.isDeprecated')}
      ${optional('directive.deprecationReason')}
      args${include('directive.args')} { ...InputValue }
    }
  }
}

fragment InputValue on __InputValue {
  name description defaultValue
  type { ...TypeRef }
  ${optional('input.isDeprecated')}
  ${optional('input.deprecationReason')}
}

fragment TypeRef on __Type {
  $reference
}
''';
}
