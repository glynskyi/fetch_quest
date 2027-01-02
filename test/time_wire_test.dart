import 'dart:io';

import 'package:fetch_quest/config.dart';
import 'package:fetch_quest/generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _mapping = '''
scalars:
  LocalTime:
    type: String
    import: codec.dart
    fromJsonFunctionName: read
    toJsonFunctionName: write
    rejectNullEncoding: true
''';

void main() {
  test('wire validation is explicit and rejects unknown formats safely', () {
    expect(parseScalarMappings(_mapping)['LocalTime']!.wireFormat, isNull);
    for (final value in ['HH:mm:ss', 'secret-value', 'null', 'true']) {
      expect(
        () => parseScalarMappings('$_mapping    wireFormat: $value\n'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('LocalTime.wireFormat'),
              isNot(contains('secret-value')),
            ),
          ),
        ),
      );
    }
  });

  test(
    'strict time mapping guards both directions of a permissive codec',
    () async {
      final workspace = Directory.systemTemp.createTempSync('fq_time_');
      addTearDown(() => workspace.deleteSync(recursive: true));
      File file(String name) => File(p.join(workspace.path, name));
      final scalars = parseScalarMappings('$_mapping    wireFormat: HH:mm\n');
      expect(scalars['LocalTime']!.wireFormat, ScalarWireFormat.hourMinute);
      file('operations.dart').writeAsStringSync(
        generate(
          schema: 'scalar LocalTime type Query { times(at: [LocalTime]): [[LocalTime]] }',
          document: r'query Times($at: [LocalTime]) { slots: times(at: $at) }',
          scalars: scalars,
        ),
      );
      file('codec.dart').writeAsStringSync(r'''
int reads = 0;
String read(String value) {
  reads++;
  if (value == '13:37') throw FormatException('sensitive: $value');
  return value;
}
String? write(String value) => value == 'clear' ? null : value;
''');
      file('main.dart').writeAsStringSync(_run);
      final result = await Process.run(Platform.resolvedExecutable, [
        '--packages=${p.absolute('.dart_tool', 'package_config.json')}',
        '--enable-asserts',
        file('main.dart').path,
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    },
  );
}

const _run = r'''
import 'package:fetch_quest/fetch_quest.dart';
import 'codec.dart';
import 'operations.dart';

void main() {
  const operation = Times();
  assert(operation.variables.isEmpty);
  assert(const Times(at: Present(null)).variables.containsKey('at'));
  assert((const Times(at: Present(['23:59', null])).variables['at'] as List).first == '23:59');
  for (final value in ['25:61', '22:60', 'private', 'clear']) {
    try {
      Times(at: Present([null, value])).variables;
      throw StateError('Accepted malformed scalar');
    } on ScalarEncodingException catch (error) {
      assert(error.path == r'Times.$at[1]' && error.scalar == 'LocalTime');
      assert(!error.message.contains(value));
      assert((error.cause == null) == (value == 'clear'));
      if (value == '22:60') assert(error.message.contains('minute'));
    }
  }
  assert(operation.decode({'slots': [[null, '00:00']]}).slots!.single!.last == '00:00');
  for (final value in ['24:00', '00:60', 390, '13:37']) {
    try {
      operation.decode({'slots': [null, [null, value]]});
      throw StateError('Accepted malformed response');
    } on ResponseDecodingException catch (error) {
      assert(error.fieldPath == 'slots[1][1]' && error.scalar == 'LocalTime');
      assert(error.cause is FormatException);
      assert(!error.message.contains('$value') && !error.message.contains('sensitive'));
    }
  }
  assert(reads == 2);
}
''';
