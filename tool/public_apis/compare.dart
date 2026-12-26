import 'dart:io';

import 'package:fetch_quest/generator.dart';

void main() {
  final fixture = File('cache/entur.invalid');
  if (!fixture.existsSync()) {
    print('Skipping EmptyVia without Entur TripViaLocationInput metadata');
    return;
  }
  final documents = {'empty.graphql': fixture.readAsStringSync()};
  validateSources(
    schemaName: 'baseline.json',
    schema: File('cache/entur.intro').readAsStringSync(),
    documents: documents,
  );
  final schema = File('lib/entur/schema.json');
  try {
    validateSources(
      schemaName: schema.path,
      schema: schema.readAsStringSync(),
      documents: documents,
    );
    throw StateError('Entur accepted an empty OneOf choice');
  } on FormatException catch (e) {
    if (!e.message.contains(
      'OneOf input "TripViaLocationInput" requires exactly one field, got 0.',
    )) {
      rethrow;
    }
    print('Fetch Quest EmptyVia: ${e.message}');
  }
}
