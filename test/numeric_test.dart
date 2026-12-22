import 'dart:io';

import 'package:fetch_quest/generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _schema = '''
scalar Wide
input Filter { counts: [[Int]] weights: [[Float]] }
type Query {
  count(n: Int!, weight: Float!, filter: Filter, wide: Wide): Int!
  weight: Float!
  counts: [[Int]]
  weights: [[Float]]
  wide: Wide
  title: String
}
''';

const _document = r'''
query Read($n: Int!, $weight: Float!, $filter: Filter, $wide: Wide) {
  count(n: $n, weight: $weight, filter: $filter, wide: $wide)
  weight counts weights wide
}
''';

const _scalars = {
  'Wide': ScalarMapping(
    type: 'int',
    import: 'codec.dart',
    fromJsonFunctionName: 'readWide',
    toJsonFunctionName: 'writeWide',
  ),
};

void main() {
  test('unused numeric types and custom scalars add no checks', () {
    final source = generate(
      schema: _schema,
      document: 'query Read { title wide }',
      scalars: _scalars,
    );
    expect(source, isNot(contains('_checkedInt')));
    expect(source, isNot(contains('_checkedFloat')));
  });

  test(
    'generated numbers are checked on both sides of the transport',
    () async {
      final dir = Directory.systemTemp.createTempSync('fq_numbers-');
      addTearDown(() => dir.deleteSync(recursive: true));
      File file(String name) => File(p.join(dir.path, name));
      file('generated.dart').writeAsStringSync(
        generate(schema: _schema, document: _document, scalars: _scalars),
      );
      file('codec.dart').writeAsStringSync('''
int readWide(int value) => value;
int writeWide(int value) => value;
''');
      file('runner.dart').writeAsStringSync(_runner);
      final result = await Process.run(Platform.resolvedExecutable, [
        '--packages=${p.absolute('.dart_tool', 'package_config.json')}',
        '--enable-asserts',
        file('runner.dart').path,
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}\n${result.stdout}');
    },
  );
}

const _runner = r'''
import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';

import 'generated.dart';

const min = -2147483648;
const max = 2147483647;

final class Transport implements GraphQLTransport {
  int calls = 0;
  Map<String, Object?> data = {};

  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) async {
    calls++;
    return {'data': data};
  }
}

Future<void> main() async {
  final transport = Transport();
  final client = GraphQLClient(transport);

  const filter = Filter(
    counts: Optional.value([[min, null, max], null]),
    weights: Optional.value([[0.5, null], []]),
  );
  const read = Read(n: min, weight: 1.5,
    filter: Optional.value(filter), wide: Optional.value(max + 1));
  final variables = read.variables;
  assert(variables['n'] == min && variables['weight'] == 1.5);
  assert(variables['wide'] == max + 1);
  assert(jsonEncode(variables['filter']) ==
      '{"counts":[[-2147483648,null,2147483647],null],"weights":[[0.5,null],[]]}');
  assert(const Filter().toJson().isEmpty);
  assert(jsonEncode(const Filter(counts: Optional.value(null)).toJson()) ==
      '{"counts":null}');

  transport.data = {
    'count': max, 'weight': 2, 'wide': max + 1,
    'counts': [[min, null], null], 'weights': [[1, null, 2.5], []],
  };
  final result = (await client.execute(read)).dataOrThrow;
  assert(result.count == max && result.weight == 2.0 && result.wide == max + 1);
  assert(result.counts!.first!.first == min && result.counts!.last == null);
  assert(result.weights!.first![1] == null && result.weights!.first!.last == 2.5);

  Future<void> reject(Read op, GraphQLRequestStage stage) async {
    final before = transport.calls;
    try {
      await client.execute(op);
      throw StateError('Accepted invalid number');
    } on GraphQLProtocolException catch (e) {
      assert(e.cause is FormatException);
      assert(e.requestStage == stage);
      if (stage == GraphQLRequestStage.beforeSend) {
        assert(transport.calls == before && e.rawResult == null);
      } else {
        assert(transport.calls == before + 1 && e.rawResult != null);
      }
    }
  }

  for (final n in [min - 1, max + 1]) {
    await reject(Read(n: n, weight: 0), GraphQLRequestStage.beforeSend);
    final bad = Filter(counts: Optional.value([[0, n]]));
    await reject(Read(n: 0, weight: 0, filter: Optional.value(bad)),
        GraphQLRequestStage.beforeSend);
    transport.data = {'count': n, 'weight': 1};
    await reject(read, GraphQLRequestStage.response);
    transport.data = {'count': 0, 'weight': 1, 'counts': [[null, n]]};
    await reject(read, GraphQLRequestStage.response);
  }

  for (final f in [double.nan, double.infinity, double.negativeInfinity]) {
    await reject(Read(n: 0, weight: f), GraphQLRequestStage.beforeSend);
    final bad = Filter(weights: Optional.value([null, [f]]));
    await reject(Read(n: 0, weight: 0, filter: Optional.value(bad)),
        GraphQLRequestStage.beforeSend);
    transport.data = {'count': 1, 'weight': f};
    await reject(read, GraphQLRequestStage.response);
    transport.data = {'count': 1, 'weight': 0, 'weights': [[f]]};
    await reject(read, GraphQLRequestStage.response);
  }
  client.close();
}
''';
