import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../example/patch/capacity.g.dart';
import 'support/cli.dart';

void main() {
  final cli = setUpCli();
  for (final schema in ['schema.graphql', 'schema.json']) {
    test('$schema checks the guard and generated code independently', () async {
      final dir = Directory.systemTemp.createTempSync('fq_patch-');
      addTearDown(() => dir.deleteSync(recursive: true));
      File example(String name) => File('example/patch/$name');
      File copy(String name) => example(name).copySync(p.join(dir.path, name));
      copy(schema);
      copy('update.graphql');
      copy('capacity.graphql');
      final mapping = copy('scalars.yaml');
      final guarded = mapping.readAsStringSync();
      const output = 'capacity.g.dart';
      final generated = File(p.join(dir.path, output));

      final inputs = ['--schema', schema, '--scalars', 'scalars.yaml'];
      Future<ProcessResult> audit(String flag) => cli(dir, [
        'validate',
        ...inputs,
        flag,
        'capacity.graphql',
        'update.graphql',
      ]);
      Future<ProcessResult> generate({bool check = false}) => cli(dir, [
        'generate',
        ...inputs,
        '--output',
        output,
        if (check) '--check',
        'capacity.graphql',
      ]);

      mapping.writeAsStringSync(
        guarded.replaceFirst(
          'rejectNullEncoding: true',
          'rejectNullEncoding: false',
        ),
      );
      final review = await audit('--audit-scalars');
      expect(review.exitCode, 0, reason: '${review.stderr}');
      expect(review.stderr, contains(r'SetCapacity.$capacity'));
      expect(review.stderr, contains(r'UpdateShows.$shows[].capacity'));
      expect((await audit('--fail-on-scalar-risk')).exitCode, 1);
      expect((await generate()).exitCode, 0);
      final stale = generated.readAsBytesSync();

      mapping.writeAsStringSync(guarded);
      final strict = await audit('--fail-on-scalar-risk');
      expect(strict.exitCode, 0, reason: '${strict.stderr}');
      expect(strict.stderr, isEmpty);
      final check = await generate(check: true);
      expect(check.exitCode, 1);
      expect(check.stderr, contains('stale'));
      expect(generated.readAsBytesSync(), stale);

      expect((await generate()).exitCode, 0);
      expect((await generate(check: true)).exitCode, 0);
      expect(generated.readAsBytesSync(), example(output).readAsBytesSync());
    });
  }

  test('the guarded variable distinguishes omission, null and valid data', () {
    expect(const SetCapacity().variables, isEmpty);
    expect(const SetCapacity(capacity: Optional.value(null)).variables, {
      'capacity': null,
    });
    expect(const SetCapacity(capacity: Optional.value('120')).variables, {
      'capacity': 120,
    });
    const invalid = SetCapacity(capacity: Optional.value('twelve'));
    expect(
      () => invalid.variables,
      throwsA(
        isA<ScalarEncodingException>()
            .having((e) => e.scalar, 'scalar', 'SeatCount')
            .having((e) => e.path, 'path', r'SetCapacity.$capacity'),
      ),
    );
  });
}
