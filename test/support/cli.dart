import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Compile once per suite so repeated checks don't rebuild the compiler on
/// every invocation. Each invocation still gets a separate working directory
/// and process with real stdout, stderr and exit status.
Future<ProcessResult> Function(Directory, List<String>) setUpCli({
  Map<String, String>? environment,
}) {
  late Directory temp;
  late String kernel;
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('fetch_quest_cli-');
    kernel = p.join(temp.path, 'cli.dill');
    final result = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'kernel',
      '-o',
      kernel,
      p.join('bin', 'fetch_quest.dart'),
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });
  tearDownAll(() => temp.delete(recursive: true));
  return (dir, args) => Process.run(
    Platform.resolvedExecutable,
    [kernel, ...args],
    environment: environment,
    workingDirectory: dir.path,
    stdoutEncoding: args.contains('--json') ? utf8 : systemEncoding,
  );
}
