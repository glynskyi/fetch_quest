import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';

import 'update.g.dart';

void main() {
  const change = UpdateShows(
    shows: [
      ShowPatch(id: 'a'),
      ShowPatch(id: 'b', capacity: Optional.value(null)),
      ShowPatch(id: 'c', capacity: Optional.value('120')),
    ],
  );
  print(jsonEncode(change.variables));

  const invalid = UpdateShows(
    shows: [
      ShowPatch(id: 'a'),
      ShowPatch(id: 'b', capacity: Optional.value('twelve')),
    ],
  );
  try {
    print(jsonEncode(invalid.variables));
  } on ScalarEncodingException catch (error) {
    print('Check ${error.path} before sending this update.');
  }
}
