import 'dart:io';

import 'package:fetch_quest/generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _schema = '''
  scalar Instant
  scalar Bytes
  scalar Counter
  scalar Tag
  scalar Metadata
  scalar Unused
  # The operation Error already owns this name. Both must compile alongside
  # the generated call to dart:core Error.throwWithStackTrace.
  input Error { tag: Tag! }
  input Filter { error: Error dates: [[Instant]] last: Instant value: Counter tags: [Tag] toJson: [[Tag]] }
  type Query {
    event(at: Instant! before: Instant filter: Filter data: Bytes count: Counter!): Event!
    search(tag: Tag, filter: Filter): Boolean!
  }
  type Event { time: Instant! dates: [[Instant]] data: Bytes value: Counter! raw: Metadata score: Float tag: Tag! tags: [Tag] }
''';
const _query = r'''
  query DateTime($at: Instant!, $before: Instant, $filter: Filter, $data: Bytes, $count: Counter! = 1) {
    event(at: $at before: $before filter: $filter data: $data count: $count) {
      time dates data value raw score tag tags
    }
  }
  query Error($class: Tag, $filter: Filter) { search(tag: $class, filter: $filter) }
''';
const _instant = ScalarMapping(
  type: 'DateTime',
  import: 'codecs.dart',
  fromJsonFunctionName: 'readDate',
  toJsonFunctionName: 'writeDate',
);
const _scalars = {
  'Instant': _instant,
  'Bytes': ScalarMapping(
    type: 'Uint8List',
    typeImport: 'dart:typed_data',
    import: 'codecs.dart',
    fromJsonFunctionName: 'readBytes',
    toJsonFunctionName: 'writeBytes',
  ),
  'Counter': ScalarMapping(
    type: 'Counter',
    import: 'codecs.dart',
    fromJsonFunctionName: 'readCounter',
    toJsonFunctionName: 'writeCounter',
  ),
  'Tag': ScalarMapping(
    type: 'Tag',
    import: 'codecs.dart',
    fromJsonFunctionName: 'readTag',
    toJsonFunctionName: 'writeTag',
    rejectNullEncoding: true,
  ),
  'Unused': ScalarMapping(
    type: 'Unused',
    import: 'missing.dart',
    fromJsonFunctionName: 'read',
    toJsonFunctionName: 'write',
  ),
};

void main() {
  test(
    'compile and run typed inputs, optional variables and nested results',
    () async {
      final workspace = Directory.systemTemp.createTempSync(
        'fetch_quest_scalar-',
      );
      addTearDown(() => workspace.deleteSync(recursive: true));
      File file(String name) => File(p.join(workspace.path, name));
      final source = generate(
        schema: _schema,
        document: _query,
        scalars: _scalars,
      );
      expect(source, isNot(contains('missing.dart')));
      expect(source.split("import 'codecs.dart'"), hasLength(2));
      expect(
        generateSources(
          schema: _schema,
          documents: {'q': _query},
          scalars: Map.fromEntries(_scalars.entries.toList().reversed),
        ),
        source,
      );
      file('generated.dart').writeAsStringSync(source);
      file('codecs.dart').writeAsStringSync(_codecs);
      file('runner.dart').writeAsStringSync(_runner);
      final run = await Process.run(Platform.resolvedExecutable, [
        '--packages=${p.absolute('.dart_tool', 'package_config.json')}',
        '--enable-asserts',
        file('runner.dart').path,
      ]);
      expect(run.exitCode, 0, reason: '${run.stderr}');
    },
  );

  test('an unused mapping leaves generated code unchanged', () {
    expect(
      generate(
        schema: _schema,
        document: _query,
        scalars: {'Unused': _scalars['Unused']!},
      ),
      generate(schema: _schema, document: _query),
    );
  });

  test('rejects unknown, built-in or non-scalar GraphQL keys', () {
    for (final name in ['Date', 'String', 'Query', 'Filter']) {
      expect(
        () => validate(
          schema: _schema,
          document: _query,
          scalars: {name: _instant},
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains(name),
          ),
        ),
      );
    }
  });

  test('rejects unsafe names, expressions, and invalid imports', () {
    ScalarMapping mapping({
      String type = 'DateTime',
      String import = 'codecs.dart',
      String? typeImport,
      String decode = 'decode',
      String encode = 'encode',
    }) => ScalarMapping(
      type: type,
      import: import,
      typeImport: typeImport,
      fromJsonFunctionName: decode,
      toJsonFunctionName: encode,
    );
    for (final bad in [
      mapping(type: 'DateTime?'),
      mapping(type: 'void'),
      mapping(type: 'import'),
      mapping(type: 'List<int>'),
      mapping(import: "x.dart'; import 'bad.dart"),
      mapping(import: r'bad$path.dart'),
      mapping(import: 'package:bad.dart'),
      mapping(typeImport: 'https://example.org/codecs.dart'),
      mapping(decode: 'parse(value)'),
      mapping(encode: '_private'),
      mapping(encode: 'print; malicious'),
    ]) {
      expect(
        () => generate(
          schema: _schema,
          document: _query,
          scalars: {'Instant': bad},
        ),
        throwsFormatException,
      );
    }
  });
}

const _codecs = '''
import 'dart:convert';
import 'dart:typed_data';

DateTime readDate(String text) => DateTime.parse(text);
String writeDate(DateTime value) => value.toUtc().toIso8601String();
Uint8List readBytes(String text) => base64Decode(text);
String writeBytes(Uint8List data) => base64Encode(data);
final class const Counter(final int value);
Counter readCounter(int wire) => Counter(wire);
int writeCounter(Counter counter) => counter.value;
extension type const Tag(String value) {}
Tag readTag(dynamic wire) => Tag(wire as String);
int writes = 0;
final failure = ArgumentError('private converter detail');
dynamic writeTag(Tag tag) {
  writes++;
  return switch (tag.value) {
    'private-null' => null,
    'private-failure' => throw failure,
    _ => tag.value,
  };
}
''';

const _runner = r'''
import 'dart:convert';
import 'dart:typed_data';

import 'package:fetch_quest/fetch_quest.dart';

import 'codecs.dart';
import 'generated.dart' as api;

void main() {
  const iso = '2026-03-01T10:00:00.000Z';
  final now = DateTime.parse(iso);
  final minimal = api.DateTime(at: now);
  assert(jsonEncode(minimal.variables) == '{"at":"$iso"}');
  final request = api.DateTime(
    at: now,
    before: const Optional.value(null),
    filter: Optional.value(api.Filter(
      dates: Optional.value([[now, null], null]),
      last: Optional.value(now),
      value: const Optional.value(null),
      tags: const Optional.value([Tag('first'), null]),
    )),
    data: Optional.value(Uint8List.fromList([1, 2])),
    count: const Optional.value(Counter(0)),
  );
  assert(jsonEncode(request.variables) ==
      '{"at":"$iso","before":null,"filter":{"dates":[["$iso",null],null],'
      '"last":"$iso","value":null,"tags":["first",null]},"data":"AQI=","count":0}');
  final event = request.decode({
    'event': {
      'time': iso, 'dates': [[iso, null], null], 'data': 'AQI=',
      'value': 2, 'score': 5, 'raw': {'key': 'value'},
      'tag': 'first', 'tags': [null, 'last'],
    },
  }).event;
  final DateTime time = event.time;
  final List<List<DateTime?>?>? dates = event.dates;
  final Uint8List? bytes = event.data;
  final Counter count = event.value;
  assert(event.tag.value == 'first' && event.tags!.last!.value == 'last');
  assert(time == now && dates!.first!.first == now);
  assert(dates!.first!.last == null && dates!.last == null);
  assert(bytes!.last == 2 && count.value == 2);
  assert(event.score is double && jsonEncode(event.raw) == '{"key":"value"}');
  assert(minimal.decode({
    'event': {
      'time': iso, 'value': 0, 'tag': 'first', 'dates': null, 'data': null,
      'raw': null, 'score': null, 'tags': null,
    },
  }).event.dates == null);

  writes = 0;
  assert(const api.Error().variables.isEmpty);
  const explicit = api.Error(
    class2: Optional.value(null),
    filter: Optional.value(api.Filter(toJson2: Optional.value([null, [null]]))),
  );
  assert(jsonEncode(explicit.variables) ==
      '{"class":null,"filter":{"toJson":[null,[null]]}}');
  assert(writes == 0);

  const nested = api.Filter(
    toJson2: Optional.value([null, [Tag('ok'), null, Tag('private-failure')]]),
  );
  const nullResult = api.Filter(
    toJson2: Optional.value([[null, Tag('private-null')]]),
  );
  for (final (encode, path, cause) in [
    (() => const api.Error(class2: Optional.value(Tag('private-null'))).variables,
     r'Error.$class', null),
    (() => const api.Error(filter: Optional.value(nested)).variables,
     r'Error.$filter.toJson[1][2]', failure),
    (() => const api.Error(filter: Optional.value(nullResult)).variables,
     r'Error.$filter.toJson[0][1]', null),
    (nested.toJson, 'Filter.toJson[1][2]', failure),
  ]) {
    try {
      encode();
      throw StateError('Expected encoding to fail at $path');
    } on ScalarEncodingException catch (error, stack) {
      assert(error.scalar == 'Tag' && error.path == path);
      assert(identical(error.cause, cause));
      assert(!error.toString().contains('private'));
      assert(error.message.contains(path));
      if (cause != null) assert(stack.toString().contains('writeTag'));
    }
  }
  assert(writes == 6);
}
''';
