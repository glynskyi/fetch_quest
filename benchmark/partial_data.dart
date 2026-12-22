import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';

const _iterations = 100000;

void main() {
  // Compare equivalent mappings of predecoded responses. The title changes
  // each iteration so the consumer has to observe each mapped result.
  final results = [
    for (var i = 0; i < 16; i++)
      GraphQLResult(
        data: {'title': 'Volume $i'},
        errors: [
          GraphQLError(message: 'No cover', path: ['cover']),
          GraphQLError(message: 'No subtitle', path: ['subtitle']),
        ],
        extensions: {'requestId': i},
      ),
  ];
  String title(Map<String, String> data) => data['title']!;
  final samples = <String, List<double>>{'rebuild': [], 'mapData': []};
  for (var batch = 0; batch < 12; batch++) {
    final order = samples.keys.toList();
    for (final name in batch.isEven ? order : order.reversed) {
      final map = name == 'mapData';
      var checksum = 0;
      final timer = Stopwatch()..start();
      for (var i = 0; i < _iterations; i++) {
        final source = results[i % results.length];
        final result = map
            ? source.mapData(title)
            : GraphQLResult(
                data: title(source.data!),
                errors: source.errors,
                extensions: source.extensions,
              );
        checksum +=
            result.data!.length +
            result.errors.length +
            (result.extensions!['requestId'] as int);
      }
      timer.stop();
      // Sixteen titles have 134 characters, 32 errors and IDs totaling 120.
      if (checksum != 286 * (_iterations ~/ 16)) {
        throw StateError('Unexpected $name checksum $checksum');
      }
      if (batch >= 3) {
        samples[name]!.add(
          timer.elapsedTicks * 1e9 / timer.frequency / _iterations,
        );
      }
    }
  }
  stdout.writeln('Dart ${Platform.version}');
  for (final MapEntry(:key, :value) in samples.entries) {
    value.sort();
    stdout.writeln(
      '$key: ${value[value.length ~/ 2].toStringAsFixed(1)} ns per result '
      '(${value.first.toStringAsFixed(1)}–${value.last.toStringAsFixed(1)})',
    );
  }
}
