import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';

import 'measure.dart';
import 'scalar_inputs.g.dart';

const _patches = 512;

void main() {
  final shows = [
    for (var i = 0; i < _patches; i++) (id: 'show-$i', capacity: i + 100),
  ];
  final operations = <String, GraphQLMutation<Object?>>{
    'Built-in Int': UpdateInt(
      shows: [
        for (final show in shows)
          IntPatch(id: show.id, capacity: Optional.value(show.capacity)),
      ],
    ),
    'Default scalar': UpdateDefault(
      shows: [
        for (final show in shows)
          DefaultPatch(id: show.id, capacity: Optional.value(show.capacity)),
      ],
    ),
    'Scalar with rejectNullEncoding': UpdateStrict(
      shows: [
        for (final show in shows)
          StrictPatch(id: show.id, capacity: Optional.value(show.capacity)),
      ],
    ),
  };
  final expected = json.fuse(utf8).encode({
    'shows': [
      for (final show in shows) {'id': show.id, 'capacity': show.capacity},
    ],
  });
  for (final MapEntry(:key, :value) in operations.entries) {
    if (!deepEquals(json.fuse(utf8).encode(value.variables), expected)) {
      throw StateError('$key produced unexpected variables.');
    }
  }

  stdout.writeln('Dart ${Platform.version}');
  stdout.writeln(
    '$_patches patches, ${expected.length} identical JSON bytes, '
    '$warmupBatches warmup batches, $measuredBatches timed batches',
  );
  var checksum = shows.length;
  for (var i = 0; i < shows.length; i++) {
    checksum += (i + 1) * shows[i].capacity;
  }
  measureCases(
    {
      for (final MapEntry(:key, :value) in operations.entries)
        key: () => _serialize(value),
    },
    iterations: 256,
    expected: checksum,
  );
}

int _serialize(GraphQLMutation<Object?> operation) {
  final patches = operation.variables['shows'] as List<Map<String, Object?>>;
  var result = patches.length;
  for (var i = 0; i < patches.length; i++) {
    result += (i + 1) * (patches[i]['capacity'] as int);
  }
  return result;
}
