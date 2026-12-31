import 'dart:io';

import 'package:fetch_quest/config.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import '../example/migration_plan.dart';

const prefix = r'''
targets:
  $default:
    builders:
      unrelated:
        options: {token: PRIVATE}
      graphql_codegen:
        generate_for: ['lib/books/*.graphql']
        options:
''';

void main() {
  test('the coexistence layout produces a loadable one-query draft', () async {
    final draft = migrationPlan(
      "$prefix          assetsPath: 'lib/books/*.graphql'",
    );
    final files = {
      'lib/api.fetch_quest.yaml': draft,
      'lib/books/schema.graphql': 'type Query { book: String! }',
      'lib/books/read.graphql': 'query Read { book }',
    };
    final project = await FetchQuestProject.load(
      'lib/api.fetch_quest.yaml',
      read: (path) async => files[path]!,
      find: (glob) => Stream.fromIterable(files.keys.where(glob.matches)),
    );
    expect(project.validate().operationCount, 1);
    expect(draft, contains('generate_for'));
    expect(draft, isNot(contains('PRIVATE')));
  });

  test('manual mappings remain comments and sensitive input stays local', () {
    final draft = migrationPlan('''$prefix
          assetsPath: 'lib/PRIVATE/**.gql'
          clients: [graphql_flutter]
          generatedFileHeader: PRIVATE
          scalars:
            PRIVATE: {type: DateTime, fromJsonFunctionName: PRIVATE}
          enums:
            State: {fallbackEnumValue: PRIVATE}
''');
    expect(loadYaml(draft), {
      'schema': 'lib/graphql/schema.graphql',
      'operations': ['lib/graphql/**/*.gql'],
    });
    for (final hint in [
      'Replace',
      'codecs',
      'fallback',
      'widgets',
      '__typename',
    ]) {
      expect(draft, contains(hint));
    }
    expect(draft, isNot(contains('PRIVATE')));
  });

  test('default extensions need a per-project review', () {
    final draft = migrationPlan(
      prefix.replaceFirst('options:\n', 'options: {}'),
    );
    expect(draft, contains('lib/graphql/**/*.graphql'));
    expect(draft, contains('.gql pattern'));
  });

  test('refuses ambiguous scope, disabled builders and unknown options', () {
    for (final invalid in [
      '$prefix          scopes: [one, two]',
      '$prefix          PRIVATE: [token]',
      '$prefix          assetsPath: https://PRIVATE',
      '$prefix          assetsPath: ../PRIVATE/*.graphql',
      prefix.replaceFirst('options:\n', 'enabled: false'),
      prefix.replaceFirst('options:\n', 'dev_options: {}'),
      prefix.replaceFirst('options:\n', 'options: [PRIVATE'),
      'global_options: {}\n$prefix',
      'targets: {one: {}, two: {}}',
    ]) {
      expect(() => migrationPlan(invalid), throwsFormatException);
    }
  });

  test(
    'command writes no files and never echoes paths, warnings or invalid YAML',
    () {
      final temp = Directory.systemTemp.createTempSync('migration-plan-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final input = File.fromUri(temp.uri.resolve('PRIVATE.yaml'));
      final warnings = yamlWarningCallback;
      expect(previewFile([]).$1, 64);
      for (final (source, success) in [
        (null, false),
        ('%PRIVATE abc\n---\n$prefix', false),
        ('$prefix          PRIVATE: [', false),
        ("$prefix          assetsPath: 'lib/PRIVATE/*.graphql'", true),
      ]) {
        if (source != null) input.writeAsStringSync(source);
        final (status, message) = previewFile([input.path]);
        expect(status, success ? 0 : 1);
        expect(message, isNot(contains('PRIVATE')));
        expect(yamlWarningCallback, same(warnings));
        if (source != null) expect(input.readAsStringSync(), source);
      }
      expect(temp.listSync().map((entry) => entry.path), [input.path]);
    },
  );
}
