import 'dart:io';

const warmupBatches = 3;
const measuredBatches = 9;

void measure(
  String label, {
  required int iterations,
  required int expected,
  required int Function() run,
}) => measureCases({label: run}, iterations: iterations, expected: expected);

void measureCases(
  Map<String, int Function()> cases, {
  required int iterations,
  required int expected,
}) {
  final entries = cases.entries.toList();
  final samples = {for (final label in cases.keys) label: <double>[]};
  for (var batch = 0; batch < warmupBatches + measuredBatches; batch++) {
    // Rotate the starting case to balance the effect of execution order.
    for (var i = 0; i < entries.length; i++) {
      final MapEntry(key: label, value: run) =
          entries[(batch + i) % entries.length];
      var checksum = 0;
      final stopwatch = Stopwatch()..start();
      for (var iteration = 0; iteration < iterations; iteration++) {
        checksum += run();
      }
      stopwatch.stop();
      if (checksum != expected * iterations) {
        throw StateError(
          '$label produced an unexpected batch checksum $checksum.',
        );
      }
      if (batch >= warmupBatches) {
        samples[label]!.add(
          stopwatch.elapsedTicks / stopwatch.frequency * 1e6 / iterations,
        );
      }
    }
  }

  for (final MapEntry(key: label, value: times) in samples.entries) {
    times.sort();
    final median = times[times.length ~/ 2];
    stdout.writeln(
      '$label: ${median.toStringAsFixed(2)} µs per iteration '
      '(${times.first.toStringAsFixed(2)}–${times.last.toStringAsFixed(2)}, '
      '$iterations iterations per batch, checksum ${expected * iterations})',
    );
  }
}
