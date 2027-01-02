import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:fetch_quest/config.dart';

/// The CLI never includes input text, response values, or file names in
/// inspection diagnostics, including when parsing a malformed fixture.
Future<int> inspect(
  ArgResults command,
  Future<FetchQuestProject> Function(String) load,
) async {
  final json = command.flag('json');
  final compare = command.name == 'compare-operations';
  final paths = compare ? command.rest : [command.option('config')!];
  final projects = <ProjectInspection>[];
  int fail(String code, String message, {int? manifest}) {
    if (json) {
      stdout.writeln(
        jsonEncode({
          'version': 1,
          'ok': false,
          'error': code,
          'manifest': ?manifest,
        }),
      );
    } else {
      stderr.writeln(message);
    }
    return 2;
  }

  for (final (index, path) in paths.indexed) {
    try {
      projects.add((await load(path)).inspect());
    } on Object catch (error) {
      if (error is! FormatException && error is! FileSystemException) rethrow;
      return fail(
        'invalidManifest',
        'Run fetch_quest validate --config on manifest #${index + 1} for details.',
        manifest: index + 1,
      );
    }
  }
  if (compare) {
    return _compare(
      projects.last.changesFrom(
        projects.first,
        compareDefaults: command.flag('compare-defaults'),
      ),
      json,
    );
  }

  final operation = command.option('operation')!;
  final project = projects.single;
  if (!project.operations.contains(operation)) {
    return fail('unknownOperation', 'Operation not found in the manifest.');
  }
  final dataOnly = command.flag('data-only');
  final Object? data;
  try {
    final raw = jsonDecode(await File(command.option('input')!).readAsString());
    data = !dataOnly && raw is Map ? raw['data'] : raw;
  } on FileSystemException {
    return fail('unreadableFixture', 'Cannot read the fixture file.');
  } on FormatException {
    return fail('invalidFixture', 'Expected a UTF-8 JSON fixture.');
  }
  if (data is! Map<String, Object?>) {
    return fail(
      'invalidFixture',
      dataOnly ? 'Expected a JSON object for operation data.' : 'Expected a JSON response with a data object. Use --data-only for the inner map.',
    );
  }

  final issues = project.checkFixture(
    operation,
    data,
    checkWireFormats: command.flag('check-wire-formats'),
  );
  if (json) {
    stdout.writeln(
      jsonEncode({
        'version': 1,
        'ok': issues.isEmpty,
        'operation': operation,
        'issues': [
          for (final issue in issues) {'path': issue.path, 'code': issue.code},
        ],
      }),
    );
  } else {
    for (final issue in issues) {
      stderr.writeln('${issue.path}  ${issue.code}');
    }
    stdout.writeln('$operation fixture issues: ${issues.length}.');
  }
  return issues.isEmpty ? 0 : 1;
}

Map<String, Object>? _definition(InputDefinition? field) => field == null
    ? null
    : {
        'type': field.type,
        'required': field.required,
        'hasDefault': field.hasDefault,
      };

String _describe(InputDefinition? field) => field == null
    ? 'absent'
    : '${field.type} (${field.required
          ? 'required'
          : field.hasDefault
          ? 'defaulted'
          : 'optional'})';

int _compare(List<OperationChange> changes, bool json) {
  final count = changes.where((change) => change.requiresReview).length;
  if (json) {
    stdout.writeln(
      jsonEncode({
        'version': 1,
        'ok': count == 0,
        'changes': [
          for (final change in changes)
            {
              'operation': change.operation,
              'beforeKind': change.beforeKind,
              'afterKind': change.afterKind,
              'requiresReview': change.requiresReview,
              'documentChanged': change.documentChanged,
              'changedInputTypes': change.changedInputTypes,
              if (change.changedDefaults.isNotEmpty)
                'changedDefaults': change.changedDefaults,
              'inputs': [
                for (final input in change.inputs)
                  {
                    'path': input.path,
                    'before': _definition(input.before),
                    'after': _definition(input.after),
                  },
              ],
            },
        ],
      }),
    );
  } else {
    for (final change in changes) {
      final status = switch ((change.beforeKind, change.afterKind)) {
        (null, _) => 'added',
        (_, null) => 'removed',
        (final a, final b) when a != b => '$a -> $b',
        _ when change.requiresReview => 'inputs changed',
        _ => 'document changed',
      };
      stdout.writeln('${change.operation}  $status');
      for (final path in change.changedDefaults) {
        stdout.writeln('  $path changed default value');
      }
      for (final type in change.changedInputTypes) {
        stdout.writeln('  $type changed input definition');
      }
      for (final input in change.inputs) {
        stdout.writeln(
          '  ${input.path}  ${_describe(input.before)} -> ${_describe(input.after)}',
        );
      }
    }
    stdout.writeln(
      'Changed operations: ${changes.length}. Review existing callers: $count.',
    );
  }
  return count == 0 ? 0 : 1;
}
