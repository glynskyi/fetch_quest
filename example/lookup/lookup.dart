// Run from the repository root with dart run example/lookup/lookup.dart.
import 'dart:convert';

import 'lookup.g.dart';

void main() {
  const operation = Lookup(key: BookKey.id('42'));
  print(jsonEncode(operation.variables));
  print(operation.decode({'title': 'A Small Planet'}).title);
}
