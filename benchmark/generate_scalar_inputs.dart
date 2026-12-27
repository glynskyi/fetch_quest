import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart' show deepEquals;
import 'package:fetch_quest/generator.dart';

void main(List<String> arguments) {
  final output = File.fromUri(Platform.script.resolve('scalar_inputs.g.dart'));
  final source = generate(
    schema: '''
      scalar SeatCount
      scalar StrictSeatCount
      input IntPatch { id: ID! capacity: Int }
      input DefaultPatch { id: ID! capacity: SeatCount }
      input StrictPatch { id: ID! capacity: StrictSeatCount }
      type Query { ready: Boolean! }
      type Mutation {
        updateInt(shows: [IntPatch!]!): Boolean!
        updateDefault(shows: [DefaultPatch!]!): Boolean!
        updateStrict(shows: [StrictPatch!]!): Boolean!
      }
    ''',
    document: r'''
      mutation UpdateInt($shows: [IntPatch!]!) { updateInt(shows: $shows) }
      mutation UpdateDefault($shows: [DefaultPatch!]!) { updateDefault(shows: $shows) }
      mutation UpdateStrict($shows: [StrictPatch!]!) { updateStrict(shows: $shows) }
    ''',
    scalars: {
      'SeatCount': _mapping(),
      'StrictSeatCount': _mapping(rejectNullEncoding: true),
    },
  );
  switch (arguments) {
    case []:
      output.writeAsStringSync(source);
    case ['--check']:
      if (!output.existsSync() ||
          !deepEquals(output.readAsBytesSync(), utf8.encode(source))) {
        throw StateError('Run dart run benchmark/generate_scalar_inputs.dart');
      }
    default:
      throw ArgumentError('Expected no arguments or --check.');
  }
}

ScalarMapping _mapping({bool rejectNullEncoding = false}) => ScalarMapping(
  type: 'int',
  import: 'scalar_codec.dart',
  fromJsonFunctionName: 'readSeats',
  toJsonFunctionName: 'writeSeats',
  rejectNullEncoding: rejectNullEncoding,
);
