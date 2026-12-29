import 'dart:convert';
import 'dart:io';

import 'package:gql/language.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/cli.dart';

typedef _Json = Map<String, Object?>;

_Json _capabilities({bool modern = true}) {
  _Json field(String name, {bool deprecated = false}) => {
    'name': name,
    'args': [
      if (modern && deprecated) {'name': 'includeDeprecated'},
    ],
  };

  return {
    'schema': {
      'fields': [
        field('types'),
        field('directives', deprecated: true),
        if (modern) field('description'),
      ],
    },
    'type': {
      'fields': [
        field('inputFields', deprecated: true),
        if (modern) field('isOneOf'),
        if (modern) field('specifiedByURL'),
      ],
    },
    'directive': {
      'fields': [
        field('args', deprecated: true),
        if (modern) field('isRepeatable'),
        if (modern) field('isDeprecated'),
        if (modern) field('deprecationReason'),
      ],
    },
    'field': {
      'fields': [field('args', deprecated: true)],
    },
    'input': {
      'fields': [
        field('name'),
        if (modern) field('isDeprecated'),
        if (modern) field('deprecationReason'),
      ],
    },
  };
}

void main() {
  const token = 'mock-graphql-secret';
  const apiKey = 'mock-key-secret';
  const auth = [
    '--token-env',
    'FQ_TEST_TOKEN',
    '--header-env',
    'X-Api-Key=FQ_TEST_KEY',
    '--header-env',
    'X-Tenant=FQ_TEST_TENANT',
  ];
  final cli = setUpCli(
    environment: {
      'FQ_TEST_TOKEN': token,
      'FQ_TEST_KEY': apiKey,
      'FQ_TEST_TENANT': 'example-tenant',
      'FQ_TEST_EMPTY': ' ',
      'FQ_TEST_INVALID': 'abc\r\nInjected: value',
    },
  );
  final fixture = File('example/lookup/schema.json').readAsStringSync();
  late Directory dir;
  late HttpServer server;
  late File output;
  late List<String> fetch;
  late List<String> queries;
  late List<HttpHeaders> headers;
  late bool stall;
  late void Function(HttpResponse, String) respond;

  void success(HttpResponse response, String name) {
    response.write(
      name == 'FetchQuestCapabilities'
          ? jsonEncode({'data': _capabilities()})
          : fixture,
    );
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('fetch_quest_download_');
    addTearDown(() => dir.deleteSync(recursive: true));
    output = File(p.join(dir.path, 'schema.json'));
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    fetch = [
      'fetch-schema',
      '--endpoint',
      'http://127.0.0.1:${server.port}/graphql',
      '--output',
      'schema.json',
    ];
    headers = [];
    queries = [];
    stall = false;
    respond = success;
    server.listen((request) async {
      expect(request.method, 'POST');
      expect(request.uri.path, '/graphql');
      expect(request.headers.value('content-type'), 'application/json');
      headers.add(request.headers);
      final body = await utf8.decoder.bind(request).join();
      expect(body, isNot(contains(token)));
      expect(body, isNot(contains(apiKey)));
      final json = jsonDecode(body) as _Json;
      final query = json['query'] as String;
      parseString(query);
      queries.add(query);
      request.response.headers.contentType = ContentType.json;
      if (stall) {
        request.response.write('{');
        await request.response.flush();
        return;
      }
      respond(request.response, json['operationName'] as String);
      await request.response.close();
    });
  });

  Future<ProcessResult> run(List<String> args, [int code = 0]) async {
    final result = await cli(dir, args);
    final logs = '${result.stdout}${result.stderr}';
    expect(logs, isNot(contains(token)));
    expect(logs, isNot(contains(apiKey)));
    expect(logs, isNot(contains('server-private')));
    expect(result.exitCode, code, reason: logs);
    return result;
  }

  test(
    'authenticates both requests and saves only a reusable schema',
    () async {
      respond = (response, name) {
        if (name == 'FetchQuestCapabilities') return success(response, name);
        expect(name, 'IntrospectionQuery');
        final json = jsonDecode(fixture) as _Json;
        json['extensions'] = {'debug': token};
        (json['data'] as _Json)['other'] = apiKey;
        response.write(jsonEncode(json));
      };
      expect((await run([...fetch, ...auth])).stderr, isEmpty);
      expect(queries, hasLength(2));
      expect(queries.first, contains('__type(name: "__Type")'));
      for (final header in headers) {
        expect(header.value('authorization'), 'Bearer $token');
        expect(header.value('x-api-key'), apiKey);
        expect(header.value('x-tenant'), 'example-tenant');
      }
      for (final selection in [
        'isOneOf',
        'isRepeatable',
        'specifiedByURL',
        'defaultValue',
        'inputFields(includeDeprecated: true)',
        'directives(includeDeprecated: true)',
        'fields(includeDeprecated: true)',
        'enumValues(includeDeprecated: true)',
        'deprecationReason',
        'subscriptionType',
        'mutationType',
        'possibleTypes',
        'interfaces',
      ]) {
        expect(queries.last, contains(selection));
      }
      expect(
        'args(includeDeprecated: true)'.allMatches(queries.last),
        hasLength(2),
      );
      expect(
        'ofType'.allMatches(queries.last).length,
        greaterThanOrEqualTo(12),
      );
      expect(jsonDecode(output.readAsStringSync()), jsonDecode(fixture));
      await server.close(force: true);
      File('example/lookup/lookup.graphql')
          .copySync(p.join(dir.path, 'lookup.graphql'));
      const schema = ['--schema', 'schema.json'];
      await run(['validate', ...schema, 'lookup.graphql']);
      await run([
        'generate',
        ...schema,
        '--output',
        'out.dart',
        'lookup.graphql',
      ]);
      expect(
        File(p.join(dir.path, 'out.dart')).readAsStringSync(),
        File('example/lookup/lookup.g.dart')
            .readAsStringSync()
            .replaceAll('\r\n', '\n'),
      );
      await run([
        'import-schema',
        '--input',
        'schema.json',
        '--output',
        'schema.graphqls',
      ]);
    },
  );

  test('older public endpoints omit unsupported selections and warn', () async {
    respond = (response, name) {
      response.write(
        name == 'FetchQuestCapabilities'
            ? jsonEncode({'data': _capabilities(modern: false)})
            : fixture.replaceFirst('"isOneOf": true,', ''),
      );
    };
    fetch.last = 'nested/public.json';
    final result = await run(fetch);
    expect(result.stderr, contains('isOneOf'));
    expect(File(p.join(dir.path, fetch.last)).existsSync(), isTrue);
    for (final header in headers) {
      expect(header.value('authorization'), isNull);
      expect(header.value('x-api-key'), isNull);
    }
    for (final selection in [
      'isOneOf',
      'specifiedByURL',
      'isRepeatable',
      'args(',
      'directives(',
      'inputFields(',
    ]) {
      expect(queries.last, isNot(contains(selection)));
    }
  });

  test('refreshes an existing snapshot and skips unchanged output', () async {
    output.writeAsStringSync(fixture.replaceFirst('title', 'oldTitle'));
    await run(fetch);
    expect(jsonDecode(output.readAsStringSync()), jsonDecode(fixture));
    output.setLastModifiedSync(DateTime(2010));
    final lastModified = output.lastModifiedSync();
    expect((await run(fetch)).stdout, contains('up to date'));
    expect(output.lastModifiedSync(), lastModified);
    expect(dir.listSync(), hasLength(1));
  });

  test('does not widen existing snapshot permissions', () async {
    output.writeAsStringSync(fixture.replaceFirst('title', 'oldTitle'));
    expect(Process.runSync('chmod', ['600', output.path]).exitCode, 0);
    final mode = output.statSync().mode;
    await run(fetch);
    expect(output.statSync().mode, mode);
    expect(jsonDecode(output.readAsStringSync()), jsonDecode(fixture));
  }, skip: Platform.isWindows);

  test('checks for concurrent edits even on an unchanged refresh', () async {
    await run(fetch);
    respond = (response, name) {
      output.writeAsStringSync('{"manual":true}');
      success(response, name);
    };
    await run(fetch, 1);
    expect(output.readAsStringSync(), '{"manual":true}');
  });

  test('refuses redirects, HTTP and discovery errors without retry', () async {
    output.writeAsStringSync(fixture);
    for (final status in [301, 307, 401, 500, 200]) {
      queries.clear();
      respond = (response, _) {
        response.statusCode = status;
        response.headers.set('location', fetch[2]);
        response.write('{"data":{"type":null},"extensions":"server-private"}');
      };
      final result = await run([...fetch, ...auth], 1);
      expect(
        result.stderr,
        contains(status == 200 ? 'Invalid' : 'HTTP $status'),
      );
      expect(queries, hasLength(1));
      expect(output.readAsStringSync(), fixture);
    }
  });

  test('rejects partial, malformed and invalid schema responses', () async {
    output.writeAsStringSync(fixture);
    for (final body in [
      'server-private $token',
      '{"data":{"__schema":null}}',
      fixture.replaceFirst(
        '{',
        '{"errors":[{"message":"server-private $token"}],',
      ),
      fixture.replaceFirst('"Query"', '"server-private"'),
      fixture.replaceFirst(
        '"queryType"',
        '"description": "key $apiKey", "queryType"',
      ),
      fixture.replaceFirst(
        '"queryType"',
        '"description": "$token", "queryType"',
      ),
      fixture.replaceFirst('"kind": "SCALAR"', '"kind": "LIST"'),
      fixture.replaceFirst(
        '"kind": "SCALAR", "name": "ID"',
        '"kind": "NON_NULL", "ofType": {"name": "ID"}',
      ),
    ]) {
      respond = (response, name) {
        if (name == 'FetchQuestCapabilities') return success(response, name);
        response.write(body);
      };
      await run([...fetch, ...auth], 1);
      expect(output.readAsStringSync(), fixture);
      expect(dir.listSync(), hasLength(1));
    }
  });

  test('times out while reading a stalled body', () async {
    stall = true;
    final result = await run([...fetch, '--timeout-seconds', '1'], 1);
    expect(result.stderr, contains('timed out'));
    expect(output.existsSync(), isFalse);
  });

  test('protects unrelated files and concurrent edits', () async {
    output.writeAsStringSync('{"manual":true}');
    expect((await run(fetch, 1)).stderr, contains('Refusing to overwrite'));
    expect(queries, isEmpty);
    expect(output.readAsStringSync(), '{"manual":true}');
    output.writeAsStringSync(fixture);
    respond = (response, name) {
      output.writeAsStringSync('$fixture\n');
      success(response, name);
    };
    expect((await run(fetch, 1)).stderr, contains('changed'));
    expect(output.readAsStringSync(), '$fixture\n');
    expect(dir.listSync(), hasLength(1));
  });

  test('refuses a symlink before sending credentials', () async {
    final target = File(p.join(dir.path, 'target'))..writeAsStringSync(fixture);
    Link(output.path).createSync(target.path);
    expect(
      (await run([...fetch, ...auth], 1)).stderr,
      contains('regular file'),
    );
    expect(target.readAsStringSync(), fixture);
    expect(queries, isEmpty);
  }, skip: Platform.isWindows);

  test('help and invalid arguments never contact the endpoint', () async {
    expect(
      (await run(['fetch-schema', '--help'])).stdout,
      contains('--header-env'),
    );
    for (final args in [
      ['fetch-schema'],
      [...fetch.take(4), 'schema.graphqls'],
      [...fetch, 'extra'],
      [...fetch, '--token=$token'],
      [...fetch, '--token-env', token],
      for (final env in ['FQ_TEST_MISSING', 'FQ_TEST_EMPTY', 'FQ_TEST_INVALID'])
        [...fetch, '--token-env', env],
      for (final header in [
        'invalid',
        'bad name=FQ_TEST_KEY',
        'Host=FQ_TEST_KEY',
        'Content-Length=FQ_TEST_KEY',
        'Authorization=FQ_TEST_KEY',
        'X-API-KEY=FQ_TEST_KEY',
      ])
        [...fetch, ...auth, '--header-env', header],
      for (final value in ['0', '301', 'bad'])
        [...fetch, '--timeout-seconds', value],
      for (final url in [
        'http://example.invalid',
        'http://localhost.example.invalid',
        'ftp://localhost',
        'https://$token@example.invalid',
        '${fetch[2]}?key=$apiKey',
        '${fetch[2]}#$token',
      ])
        [...fetch.take(2), url, ...fetch.skip(3)],
    ]) {
      await run(args, 64);
    }
    expect(queries, isEmpty);
    expect(dir.listSync(), isEmpty);
  });
}
