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
  final actions = compare && command.flag('github-actions');
  final outputs = compare && command.flag('compare-outputs');
  final paths = compare ? command.rest : [command.option('config')!];
  final projects = <ProjectInspection>[];
  int fail(
    String code,
    String message, {
    int? manifest,
    List<({String operation, OutputChange output})> removed = const [],
  }) {
    if (json) {
      stdout.writeln(
        jsonEncode({
          'version': 1,
          'ok': false,
          'error': code,
          'manifest': ?manifest,
          if (removed.isNotEmpty)
            'removedFields': [
              for (final item in removed)
                {'operation': item.operation, ..._output(item.output)},
            ],
        }),
      );
    } else {
      for (final item in removed) {
        final description =
            '${item.operation}  ${_describeOutput(item.output)}';
        if (actions) {
          _annotate('error', description);
        } else {
          stderr.writeln(description);
        }
      }
      if (actions) {
        _annotate('error', message);
      } else {
        stderr.writeln(message);
      }
    }
    return 2;
  }

  for (final (index, path) in paths.indexed) {
    FetchQuestProject? candidate;
    try {
      candidate = await load(path);
      projects.add(candidate.inspect());
    } on Object catch (error) {
      if (error is! FormatException && error is! FileSystemException) rethrow;
      var removed = const <({String operation, OutputChange output})>[];
      if (outputs && index == 1 && candidate != null) {
        try {
          removed = candidate.removedFieldsSince(projects.first);
        } on FormatException {
          // A malformed schema cannot establish which fields disappeared.
        }
      }
      return fail(
        'invalidManifest',
        'Run fetch_quest validate --config on manifest #${index + 1} for details.',
        manifest: index + 1,
        removed: removed,
      );
    }
  }
  if (compare) {
    return _compare(
      projects.last.changesFrom(
        projects.first,
        compareDefaults: command.flag('compare-defaults'),
        compareOutputs: outputs,
      ),
      json: json,
      actions: actions,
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

Map<String, Object?> _output(OutputChange output) => {
  'path': output.path,
  'code': output.code,
  'severity': output.severity.name,
  'before': output.before,
  'after': output.after,
  if (output.addedMembers.isNotEmpty) 'addedMembers': output.addedMembers,
  if (output.removedMembers.isNotEmpty) 'removedMembers': output.removedMembers,
};

String _describeOutput(OutputChange output) {
  final added = output.addedMembers.map((name) => '+$name');
  final removed = output.removedMembers.map((name) => '-$name');
  final members = [...added, ...removed];
  final detail = members.isEmpty ? '' : ' (${members.join(', ')})';
  return '${output.path}  ${output.before} -> ${output.after ?? 'absent'} '
      '[${output.severity.name} ${output.code}]$detail';
}

// Headers are constant. Keep even future diagnostics on one command line.
void _annotate(String level, String message) {
  final safe = message
      .replaceAll('%', '%25')
      .replaceAll('\r', '%0D')
      .replaceAll('\n', '%0A');
  stdout.writeln('::$level title=Fetch Quest::$safe');
}

int _compare(
  List<OperationChange> changes, {
  required bool json,
  required bool actions,
}) {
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
              if (change.outputs.isNotEmpty)
                'outputs': [
                  for (final output in change.outputs) _output(output),
                ],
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
      final inputs =
          change.inputs.isNotEmpty ||
          change.changedInputTypes.isNotEmpty ||
          change.changedDefaults.isNotEmpty;
      final status = switch ((change.beforeKind, change.afterKind)) {
        (null, _) => 'added',
        (_, null) => 'removed',
        (final a, final b) when a != b => '$a -> $b',
        _ when change.outputs.isNotEmpty && inputs =>
          'inputs and outputs changed',
        _ when change.outputs.isNotEmpty => 'outputs changed',
        _ when change.requiresReview => 'inputs changed',
        _ => 'document changed',
      };
      void line(String message, {String severity = 'error'}) {
        if (actions) {
          _annotate(severity, '${change.operation}  $message');
        } else {
          stdout.writeln('  $message');
        }
      }

      if (!actions) {
        stdout.writeln('${change.operation}  $status');
      } else if (change.beforeKind != change.afterKind ||
          (!inputs && change.outputs.isEmpty)) {
        line(status, severity: change.requiresReview ? 'error' : 'notice');
      }
      for (final path in change.changedDefaults) {
        line('$path changed default value');
      }
      for (final type in change.changedInputTypes) {
        line('$type changed input definition');
      }
      for (final input in change.inputs) {
        line(
          '${input.path}  ${_describe(input.before)} -> ${_describe(input.after)}',
        );
      }
      for (final output in change.outputs) {
        line(
          _describeOutput(output),
          severity: output.severity == OutputSeverity.breaking
              ? 'error'
              : 'warning',
        );
      }
    }
    stdout.writeln(
      'Changed operations: ${changes.length}. Review existing callers: $count.',
    );
  }
  return count == 0 ? 0 : 1;
}
