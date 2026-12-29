import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/cli.dart';

const _scalars = '''
scalars:
  Timestamp:
    type: DateTime
    import: package:calendar/private_codecs.dart
    fromJsonFunctionName: readPrivateDate
    toJsonFunctionName: writePrivateDate
''';
const _direct = ['--schema', 'schema.graphql', '--scalars', 'scalars.yaml'];
const _manifest = ['--config', 'calendar.fetch_quest.yaml'];
const _path = r'Available.$windows[].start';
const _timestamp = {
  'scalar': 'Timestamp',
  'file': 'scalars.yaml',
  'line': 2,
  'column': 3,
};

void main() {
  final cli = setUpCli();
  late Directory workspace;
  File file(String name) => File(p.join(workspace.path, name));

  setUp(() {
    workspace = Directory.systemTemp.createTempSync('fetch_quest_audit_cli-');
    file('schema.graphql').writeAsStringSync('''
      scalar Timestamp
      input Window { start: Timestamp }
      type Query { available(windows: [Window!]!, label: String): Boolean! }
    ''');
    file('query.graphql').writeAsStringSync(r'''
      query Available($windows: [Window!]!) {
        available(windows: $windows, label: "private-label")
      }
    ''');
    file('scalars.yaml').writeAsStringSync(_scalars);
    file('calendar.fetch_quest.yaml').writeAsStringSync('''
schema: schema.graphql
operations: [query.graphql]
scalars: scalars.yaml
''');
  });
  tearDown(() => workspace.deleteSync(recursive: true));

  test('direct validation reports scalar risks only on request', () async {
    Future<ProcessResult> validate(List<String> flags) =>
        cli(workspace, ['validate', ..._direct, ...flags, 'query.graphql']);

    final plain = await validate([]);
    expect(plain.exitCode, 0, reason: '${plain.stderr}');
    expect(plain.stdout, contains('Validated 1 operation'));
    expect(plain.stdout, isNot(contains('Scalar audit:')));
    expect(plain.stderr, isEmpty);

    final audit = await validate(['--audit-scalars']);
    expect(audit.exitCode, 0, reason: '${audit.stderr}');
    expect(audit.stdout, contains('Validated 1 operation'));
    expect(audit.stdout, contains('Scalar audit: 1 '));
    expect(audit.stdout, isNot(contains(_path)));
    expect(audit.stderr, contains('scalars.yaml:2:3: $_path'));
    expect(audit.stderr, contains('Timestamp'));
    expect(audit.stderr, contains('rejectNullEncoding: true'));
    for (final marker in [
      'private-label',
      'private_codecs.dart',
      'readPrivateDate',
      'writePrivateDate',
    ]) {
      expect('${audit.stdout}${audit.stderr}', isNot(contains(marker)));
    }
  });

  test('manifest validation can fail on risks and pass after opt-in', () async {
    const strict = ['validate', ..._manifest, '--fail-on-scalar-risk'];
    for (final args in [
      strict,
      [...strict, '--audit-scalars'],
    ]) {
      final result = await cli(workspace, args);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect(result.stdout, contains('Validated 1 operation'));
      expect(result.stdout, contains('Scalar audit: 1 '));
      expect(result.stderr, contains('scalars.yaml:2:3: $_path'));
    }

    file('scalars.yaml')
        .writeAsStringSync('$_scalars    rejectNullEncoding: true\n');
    final fixed = await cli(workspace, strict);
    expect(fixed.exitCode, 0, reason: '${fixed.stderr}');
    expect(fixed.stdout, contains('Scalar audit: 0 '));
    expect(fixed.stderr, isEmpty);
    expect(file('calendar.fetch_quest.dart').existsSync(), isFalse);
  });

  test('text audits use the same safe mapping labels as JSON', () async {
    Directory(p.join(workspace.path, 'lib')).createSync();
    for (final (name, label) in [
      ('scalars.yaml', 'scalars.yaml'),
      ('token=secret.yaml', 'scalar mapping'),
    ]) {
      final mapping = file(name)..writeAsStringSync('# note\n$_scalars');
      for (final mode in ['--audit-scalars', '--group-scalars']) {
        final result = await cli(workspace, [
          'validate',
          '--schema',
          'schema.graphql',
          '--scalars',
          mapping.path,
          mode,
          'query.graphql',
        ]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(result.stderr, contains('warning: $label:3:3: '));
        for (final marker in [workspace.path, 'secret', 'private_codecs']) {
          expect(result.stderr, isNot(contains(marker)));
        }
      }
    }

    file('lib/mappings.yaml').writeAsStringSync(_scalars);
    file('calendar.fetch_quest.yaml').writeAsStringSync('''
schema: schema.graphql
operations: [query.graphql]
scalars: lib/mappings.yaml
''');
    final result = await cli(workspace, [
      'validate',
      ..._manifest,
      '--group-scalars',
      '--fail-on-scalar-risk',
    ]);
    expect(result.exitCode, 1);
    expect(result.stderr, contains('lib/mappings.yaml:2:3: Timestamp'));
  });

  test('validation errors prevent partial audit reports', () async {
    file('second.graphql').writeAsStringSync('query Broken { missing }');
    final result = await cli(workspace, [
      'validate',
      ..._direct,
      '--fail-on-scalar-risk',
      'query.graphql',
      'second.graphql',
    ]);
    expect(result.exitCode, 1);
    expect(result.stderr, contains('missing'));
    expect(result.stderr, isNot(contains(_path)));
    expect(result.stdout, isEmpty);
  });

  Future<Map<String, dynamic>> validateJson(
    List<String> args, {
    int exit = 0,
  }) async {
    final result = await cli(workspace, ['validate', '--json', ...args]);
    expect(result.exitCode, exit, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stderr, isEmpty);
    return jsonDecode(result.stdout as String) as Map<String, dynamic>;
  }

  test('YAML warnings cannot leak source text into JSON reports', () async {
    const directive = '%FOO hidden-value\n---\n';
    for (final name in ['scalars.yaml', 'calendar.fetch_quest.yaml']) {
      final source = file(name).readAsStringSync();
      file(name).writeAsStringSync('$directive$source');
    }
    for (final inputs in [
      _manifest,
      [..._direct, 'query.graphql'],
    ]) {
      final report = await validateJson(inputs);
      expect(report['status'], 'valid');
      expect(jsonEncode(report), isNot(contains('hidden-value')));
    }
  });

  test('JSON distinguishes skipped, advisory and enforced audits', () async {
    const valid = {
      'version': 1,
      'status': 'valid',
      'summary': {'operationCount': 1, 'fragmentCount': 0, 'documentCount': 1},
      'metadataWarnings': <String>[],
      'scalarAudit': null,
    };
    final audited = {
      ...valid,
      'scalarAudit': {
        'mappingFile': 'scalars.yaml',
        'riskCount': 1,
        'findings': [
          {
            ..._timestamp,
            'operation': 'Available',
            'variable': 'windows',
            'path': _path,
          },
        ],
      },
    };
    expect(await validateJson(_manifest), valid);
    expect(
      await validateJson([..._direct, '--audit-scalars', 'query.graphql']),
      audited,
    );
    const strict = [..._manifest, '--fail-on-scalar-risk'];
    expect(await validateJson(strict, exit: 1), {
      ...audited,
      'status': 'scalarRisk',
    });
    file('scalars.yaml')
        .writeAsStringSync('$_scalars    rejectNullEncoding: true\n');
    expect(await validateJson(strict), {
      ...valid,
      'scalarAudit': {
        'mappingFile': 'scalars.yaml',
        'riskCount': 0,
        'findings': <Object>[],
      },
    });
  });

  test(
    'groups keep the first three paths per scalar and count every position',
    () async {
      file('schema.graphql').writeAsStringSync('''
      scalar Timestamp
      scalar Zone
      input Window { start: Timestamp, end: Timestamp, zone: Zone }
      type Query { available(windows: [Window!]!, times: [Timestamp], now: Timestamp): Boolean! }
    ''');
      file('query.graphql').writeAsStringSync(r'''
      query Available($windows: [Window!]!, $times: [Timestamp], $now: Timestamp) {
        available(windows: $windows, times: $times, now: $now)
      }
    ''');
      file('scalars.yaml').writeAsStringSync('''$_scalars  Zone:
    type: String
    import: zones.dart
    fromJsonFunctionName: readZone
    toJsonFunctionName: writeZone
''');
      const grouped = [..._manifest, '--group-scalars'];
      final text = await cli(workspace, ['validate', ...grouped]);
      expect(text.exitCode, 0, reason: '${text.stderr}');
      expect(text.stdout, contains('Scalar audit: 5 risks.'));
      final lines = const LineSplitter().convert(text.stderr as String);
      expect(lines, hasLength(2));
      expect(lines.first, contains('scalars.yaml:2:3: Timestamp'));
      expect(lines.last, contains('scalars.yaml:7:3: Zone'));
      expect(lines.first, contains('4 positions'));
      expect(lines.first, contains(_path));
      expect(lines.first, isNot(contains(r'$now')));
      expect(lines.last, contains('1 position'));
      for (final line in lines) {
        expect('rejectNullEncoding: true'.allMatches(line), hasLength(1));
        expect(line, contains('scalars.yaml'));
      }
      final report = await validateJson([
        ...grouped,
        '--fail-on-scalar-risk',
      ], exit: 1);
      expect(report['status'], 'scalarRisk');
      const start = {
        'operation': 'Available',
        'variable': 'windows',
        'path': _path,
      };
      final end = {...start, 'path': r'Available.$windows[].end'};
      final zone = {...start, 'path': r'Available.$windows[].zone'};
      final times = {
        ...start,
        'variable': 'times',
        'path': r'Available.$times[]',
      };
      final now = {...start, 'variable': 'now', 'path': r'Available.$now'};
      final zoneKey = {..._timestamp, 'scalar': 'Zone', 'line': 7};
      expect(report['scalarAudit'], {
        'mappingFile': 'scalars.yaml',
        'mappingFileIsRelative': true,
        'riskCount': 5,
        'groups': [
          {
            ..._timestamp,
            'count': 4,
            'examples': [start, end, times],
            'suggestion': {'rejectNullEncoding': true},
          },
          {
            ...zoneKey,
            'count': 1,
            'examples': [zone],
            'suggestion': {'rejectNullEncoding': true},
          },
        ],
      });
      final full = await validateJson([..._manifest, '--audit-scalars']);
      expect(full['scalarAudit'], {
        'mappingFile': 'scalars.yaml',
        'riskCount': 5,
        'findings': [
          {...start, ..._timestamp},
          {...end, ..._timestamp},
          {...zone, ...zoneKey},
          {...times, ..._timestamp},
          {...now, ..._timestamp},
        ],
      });
    },
  );

  test('mapping diagnostics locate keys without exposing values', () async {
    for (final (source, line, column, scalar) in [
      ('{scalars: [private-value]}', 1, 2, null),
      ('scalars: {}\nprivate: value', 2, 1, null),
      ('scalars: {Timestamp: {type: DateTime}}', 1, 11, 'Timestamp'),
      ('scalars: {"Timestamp": {"type": []}}', 1, 25, 'Timestamp'),
      ('scalars:\n  Timestamp: private-value', 2, 3, 'Timestamp'),
      ('scalars:\n  [private-value]: {}', 2, 3, null),
      ('scalars:\n  "private-value": {}', 2, 3, null),
      ('scalars:\n  Timestamp:\n    [private-value]: 0', 3, 5, 'Timestamp'),
      ('$_scalars    unknown: private-value', 7, 5, 'Timestamp'),
      ('$_scalars    rejectNullEncoding: 1', 7, 5, 'Timestamp'),
      (_scalars.replaceFirst('DateTime', 'Private?'), 3, 5, 'Timestamp'),
      (_scalars.replaceFirst('.dart', '.secret'), 4, 5, 'Timestamp'),
      (_scalars.replaceFirst('readPrivateDate', '_private'), 5, 5, 'Timestamp'),
      ('$_scalars    typeImport: private-value', 7, 5, 'Timestamp'),
    ]) {
      file('scalars.yaml').writeAsStringSync(source);
      for (final inputs in [
        _manifest,
        [..._direct, 'query.graphql'],
      ]) {
        final report = await validateJson([
          ...inputs,
          '--group-scalars',
        ], exit: 1);
        expect(report['error'], {
          'code': 'invalidScalarMapping',
          'file': 'scalars.yaml',
          'line': line,
          'column': column,
          'scalar': ?scalar,
        }, reason: source);
        expect(report['scalarAudit'], isNull);
        expect(jsonEncode(report).toLowerCase(), isNot(contains('private')));
      }
    }
  });

  test('undeclared mappings point to YAML even with converted SDL', () async {
    File('example/lookup/schema.json').copySync(file('schema.json').path);
    for (final name in ['Missing', 'String', 'Query']) {
      file('scalars.yaml').writeAsStringSync(
        '$_scalars  "$name":\n    type: DateTime\n    import: private.dart\n'
        '    fromJsonFunctionName: read\n    toJsonFunctionName: write\n',
      );
      final report = await validateJson(_manifest, exit: 1);
      expect(report['error'], {
        ..._timestamp,
        'code': 'undeclaredScalar',
        'scalar': name,
        'line': 7,
      });
    }
    final snapshot = await validateJson([
      '--schema',
      'schema.json',
      '--scalars',
      file('scalars.yaml').path,
      'query.graphql',
    ], exit: 1);
    expect(snapshot['error'], {..._timestamp, 'code': 'undeclaredScalar'});
    expect(jsonEncode(snapshot), isNot(contains(workspace.path)));
  });

  test('direct audits use safe labels and quoted scalar key locations', () async {
    for (final name in ['scalars.yaml', 'token=secret.yaml']) {
      final mapping = file(name)
        ..writeAsStringSync(
          '# Timestamp:\n${_scalars.replaceFirst('Timestamp:', '"Timestamp":')}',
        );
      final result = await validateJson([
        '--schema',
        'schema.graphql',
        '--scalars',
        mapping.path,
        '--group-scalars',
        'query.graphql',
      ]);
      final label = name == 'scalars.yaml' ? name : null;
      expect(result['scalarAudit'], {
        'mappingFile': label,
        'riskCount': 1,
        'groups': [
          {
            'file': ?label,
            'line': 3,
            'column': 3,
            'scalar': 'Timestamp',
            'count': 1,
            'examples': [
              {'operation': 'Available', 'variable': 'windows', 'path': _path},
            ],
            'suggestion': {'rejectNullEncoding': true},
          },
        ],
      });
    }
  });

  test(
    'drive-relative mappings never acquire a project-relative identity',
    () async {
      const path = r'C:private\..\scalars.yaml';
      file(path).writeAsStringSync(_scalars);
      final report = await validateJson([
        '--schema',
        'schema.graphql',
        '--scalars',
        path,
        '--group-scalars',
        'query.graphql',
      ]);
      final audit = report['scalarAudit'] as Map<String, dynamic>;
      expect(audit['mappingFile'], isNull);
      expect(audit.containsKey('mappingFileIsRelative'), isFalse);
      expect(jsonEncode(report), isNot(contains('private')));
    },
    skip: Platform.isWindows,
  );

  test(
    'Windows paths and literal POSIX backslashes yield unmarked basenames',
    () async {
      // POSIX treats these Windows paths as literal filenames.
      for (final path in [
        r'private\scalars.yaml',
        r'C:\private\scalars.yaml',
        r'C:\..\private\scalars.yaml',
        r'\\server\private\scalars.yaml',
        r'..\private\scalars.yaml',
      ]) {
        file(path).writeAsStringSync(_scalars);
        final report = await validateJson([
          '--schema',
          'schema.graphql',
          '--scalars',
          path,
          '--group-scalars',
          'query.graphql',
        ]);
        final audit = report['scalarAudit'] as Map<String, dynamic>;
        expect(audit['mappingFile'], 'scalars.yaml');
        expect(audit.containsKey('mappingFileIsRelative'), isFalse);
        expect(jsonEncode(report), isNot(contains('private')));
      }
    },
    skip: Platform.isWindows,
  );

  test(
    'JSON separates metadata warnings from later validation failures',
    () async {
      final schema = File('example/lookup/schema.json').readAsStringSync();
      file('schema.json')
          .writeAsStringSync(schema.replaceFirst('"isOneOf": true,', ''));
      File('example/lookup/lookup.graphql')
          .copySync(file('query.graphql').path);
      const args = [
        '--schema',
        'schema.json',
        '--group-scalars',
        'query.graphql',
      ];
      final valid = await validateJson(args);
      expect(valid['status'], 'valid');
      expect(valid['metadataWarnings'], [contains('isOneOf')]);
      expect(valid['scalarAudit'], {
        'mappingFile': null,
        'riskCount': 0,
        'groups': <Object>[],
      });
      file('query.graphql').writeAsStringSync('query Broken { privateField }');
      expect(await validateJson(args, exit: 1), {
        'version': 1,
        'status': 'invalid',
        'error': {
          'code': 'graphqlValidation',
          'file': 'query.graphql',
          'line': 1,
          'column': 16,
        },
        'metadataWarnings': valid['metadataWarnings'],
        'summary': null,
        'scalarAudit': null,
      });
    },
  );

  test(
    'JSON hides raw operation, server, YAML and filesystem diagnostics',
    () async {
      const failure = {
        'version': 1,
        'status': 'invalid',
        'metadataWarnings': <String>[],
        'summary': null,
        'scalarAudit': null,
      };
      final schema = file('schema.graphql');
      schema.writeAsStringSync('''
        enum Access { PRIVATE }
        type Query { allowed(access: Access): Boolean }
      ''');
      file('query.graphql').writeAsStringSync(r'''
        query Check($access: Access = "PRIVATE") { allowed(access: $access) }
      ''');
      expect(
        await validateJson([
          '--schema',
          'schema.graphql',
          'query.graphql',
        ], exit: 1),
        {
          ...failure,
          'error': {
            'code': 'invalidEnumDefault',
            'file': 'query.graphql',
            'line': 1,
            'column': 22,
            'owner': r'Check.$access',
          },
        },
      );
      file('schema.json')
          .writeAsStringSync('{"errors":[{"message":"private response"}]}');
      expect(
        await validateJson([
          '--schema',
          'schema.json',
          'query.graphql',
        ], exit: 1),
        {
          ...failure,
          'error': {'code': 'invalidIntrospection', 'file': 'schema.json'},
        },
      );
      file('scalars.yaml').writeAsStringSync('scalars: [private value');
      expect(await validateJson([..._manifest, '--audit-scalars'], exit: 1), {
        ...failure,
        'error': {
          'code': 'invalidScalarMapping',
          'file': 'scalars.yaml',
          'line': 1,
          'column': 24,
        },
      });
      file('scalars.yaml').deleteSync();
      expect(await validateJson(_manifest, exit: 1), {
        ...failure,
        'status': 'inputError',
        'error': {'code': 'inputError', 'file': 'scalars.yaml'},
      });
    },
  );

  test(
    'converted SDL uses its own coordinates and the original file',
    () async {
      final snapshot = file('schema.json')
        ..writeAsStringSync(r'''
{"__schema":{"queryType":{"name":"Catalog"},"directives":[],"types":[
  {"name":"Catalog","kind":"OBJECT","interfaces":[],"fields":[
    {"name":"title","type":{"name":"String"},"args":[
      {"name":"style","type":{"name":"Format"},"defaultValue":"\"PRIVATE\""}
    ]}
  ]},
  {"name":"Format","kind":"ENUM","enumValues":[{"name":"PRIVATE"}]}
]}}
''');
      final args = ['--schema', snapshot.path, 'query.graphql'];
      final report = await validateJson(args, exit: 1);
      expect(report['error'], {
        'code': 'invalidEnumDefault',
        'file': 'schema.json',
        'line': 6,
        'column': 9,
        'convertedSdl': true,
        'owner': 'Catalog.title(style:)',
      });
      expect(report['metadataWarnings'], isNotEmpty);
      expect(jsonEncode(report), isNot(contains('PRIVATE')));
      expect(jsonEncode(report), isNot(contains(workspace.path)));
      final plain = await cli(workspace, ['validate', ...args]);
      expect(plain.stderr, contains('schema.json (converted SDL):6:9:'));
      expect(plain.stderr, contains('Use PRIVATE without quotes.'));
      snapshot.renameSync(file('token=secret.json').path);
      file('calendar.fetch_quest.yaml').writeAsStringSync(
        'schema: token=secret.json\noperations: [query.graphql]',
      );
      final hidden = await validateJson(_manifest, exit: 1);
      expect(hidden['error'], isNot(contains('file')));
      expect(hidden['metadataWarnings'], isNotEmpty);
      expect(jsonEncode(hidden), isNot(contains('secret')));
    },
  );

  test(
    'nested defaults identify fields and indices without literals',
    () async {
      const schema = '''
enum Access { PRIVATE }
input Rule { allowed: [Access!], count: Int! }
type Query { available(rules: [Rule!]): Boolean }
''';
      const args = ['--schema', 'schema.graphql', 'query.graphql'];
      for (final (source, code, owner) in [
        (
          'input Options { rules: [Rule!] = [{\n  allowed: [PRIVATE, "PRIVATE"], count: 1}] }',
          'invalidEnumDefault',
          'Options.rules[0].allowed[1]',
        ),
        (
          'directive @filter(rules: [Rule!] = [{\n  allowed: [null], count: 1}]) on FIELD',
          'invalidEnumDefault',
          '@filter(rules:)[0].allowed[0]',
        ),
        (
          'input Options { rules: [Rule!] = [{\n  count: "secret"}] }',
          'invalidDefault',
          'Options.rules[0].count',
        ),
        (
          'input Options { rules: [Rule!] = [{\n  privateKey: "secret"}] }',
          'invalidDefault',
          'Options.rules[0]',
        ),
      ]) {
        file('schema.graphql').writeAsStringSync('$schema$source');
        final report = await validateJson(args, exit: 1);
        expect(report['error'], {
          'code': code,
          'file': 'schema.graphql',
          'line': 5,
          'column': 3,
          'owner': owner,
        });
      }
      file('schema.graphql').writeAsStringSync(schema);
      file('query.graphql').writeAsStringSync(r'''
query Find($rules: [Rule!] = [{
  allowed: [PRIVATE, UNDECLARED], count: 1
}]) { available(rules: $rules) }
''');
      final report = await validateJson(args, exit: 1);
      expect(report['error'], {
        'code': 'invalidEnumDefault',
        'file': 'query.graphql',
        'line': 2,
        'column': 3,
        'owner': r'Find.$rules[0].allowed[1]',
      });
    },
  );

  test('syntax failures distinguish files from source excerpts', () async {
    file('query.graphql').writeAsStringSync('query Read {\n  "private"\n}');
    final syntax = await validateJson(_manifest, exit: 1);
    expect(syntax['error'], {
      'code': 'graphqlSyntax',
      'file': 'query.graphql',
      'line': 2,
      'column': 3,
    });
    file('calendar.fetch_quest.yaml').writeAsStringSync('private: secret');
    final config = await validateJson(_manifest, exit: 1);
    expect(config['error'], {
      'code': 'invalidConfig',
      'file': 'calendar.fetch_quest.yaml',
    });
  });

  test('file labels omit suspicious paths and retain Unicode names', () async {
    for (final name in [
      'private\nname',
      'private\u2028name',
      'private\u2029name',
      'user@secret.io',
      'schema?token=secret',
      'secret%2Fvalue',
      'schema#secret',
    ]) {
      final report = await validateJson([
        '--schema',
        name,
        'query.graphql',
      ], exit: 1);
      expect(report['error'], {'code': 'inputError'}, reason: name);
    }
    const name = 'книги читача.graphql';
    file(name).writeAsStringSync('query Read { missing }');
    final report = await validateJson([..._direct, name], exit: 1);
    expect(report['error'], containsPair('file', name));
  });

  test('generate rejects validation flags', () async {
    for (final flag in [
      '--audit-scalars',
      '--fail-on-scalar-risk',
      '--json',
      '--group-scalars',
    ]) {
      final result = await cli(workspace, [
        'generate',
        ..._direct,
        '--output',
        'output.dart',
        flag,
        'query.graphql',
      ]);
      expect(result.exitCode, 64, reason: flag);
      expect(result.stderr, contains('Usage:'));
      expect(file('output.dart').existsSync(), isFalse);
    }
  });
}
