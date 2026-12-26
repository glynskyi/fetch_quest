import 'dart:io';

const warmupBatches = 3;
const measuredBatches = 9;

void measure(
  String label, {
  required int iterations,
  required int expected,
  required int Function() run,
}) {
  final samples = <double>[];
  for (var batch = 0; batch < warmupBatches + measuredBatches; batch++) {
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
      samples.add(
        stopwatch.elapsedTicks / stopwatch.frequency * 1e6 / iterations,
      );
    }
  }

  samples.sort();
  final median = samples[samples.length ~/ 2];
  stdout.writeln(
    '$label: ${median.toStringAsFixed(2)} µs per iteration '
    '(${samples.first.toStringAsFixed(2)}–${samples.last.toStringAsFixed(2)}, '
    '$iterations iterations per batch, checksum ${expected * iterations})',
  );
}
