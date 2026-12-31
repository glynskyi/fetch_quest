// Standalone so a new project can install the skill before resolving packages.
import 'dart:io';

const _files = [
  'SKILL.md',
  'agents/openai.yaml',
  'references/setup.md',
  'references/migrate.md',
];

void main(List<String> args) {
  const usage =
      'Usage: dart tool/install_skill.dart <codex|claude|both> '
      '<existing-project-directory|--user>';
  if (args.length != 2 ||
      !{'codex', 'claude', 'both'}.contains(args.first) ||
      args.last.isEmpty) {
    stderr.writeln(usage);
    exitCode = 64;
    return;
  }
  final root = args.last == '--user'
      ? Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME']
      : args.last;
  if (root == null || root.isEmpty || !Directory(root).existsSync()) {
    stderr.writeln('Choose an existing project directory or a valid home.');
    exitCode = 64;
    return;
  }
  try {
    final source = Platform.script.resolve('../skills/fetch-quest/');
    final files = {
      for (final name in _files)
        name: File.fromUri(source.resolve(name)).readAsBytesSync(),
    };
    final targets = [
      if (args.first != 'claude') '.agents',
      if (args.first != 'codex') '.claude',
    ];
    // Check both destinations before writing either one.
    final pending = <Directory>[];
    for (final folder in targets) {
      var dir = Directory(root).absolute;
      for (final part in [folder, 'skills', 'fetch-quest']) {
        dir = Directory('${dir.path}/$part');
        final type = FileSystemEntity.typeSync(dir.path, followLinks: false);
        if (type != FileSystemEntityType.notFound &&
            type != FileSystemEntityType.directory) {
          throw FileSystemException('Expected an ordinary directory', dir.path);
        }
      }
      if (!dir.existsSync()) {
        pending.add(dir);
        continue;
      }
      for (final entry in files.entries) {
        final file = File('${dir.path}/${entry.key}');
        final parent = FileSystemEntity.typeSync(
          file.parent.path,
          followLinks: false,
        );
        if (parent != FileSystemEntityType.directory ||
            FileSystemEntity.typeSync(file.path, followLinks: false) !=
                FileSystemEntityType.file ||
            !_matches(file, entry.value)) {
          throw FileSystemException(
            'Local skill differs. Review or move it first',
            dir.path,
          );
        }
      }
      stdout.writeln('Already installed at ${dir.path}');
    }
    for (final dir in pending) {
      dir.parent.createSync(recursive: true);
      final staging = dir.parent.createTempSync('.fetch-quest-');
      try {
        for (final entry in files.entries) {
          final file = File('${staging.path}/${entry.key}');
          file.parent.createSync(recursive: true);
          file.writeAsBytesSync(entry.value);
        }
        staging.renameSync(dir.path);
        stdout.writeln('Installed at ${dir.path}');
      } finally {
        if (staging.existsSync()) staging.deleteSync(recursive: true);
      }
    }
  } on FileSystemException catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
}

bool _matches(File file, List<int> expected) {
  final actual = file.readAsBytesSync();
  if (actual.length != expected.length) return false;
  for (var i = 0; i < expected.length; i++) {
    if (actual[i] != expected[i]) return false;
  }
  return true;
}
