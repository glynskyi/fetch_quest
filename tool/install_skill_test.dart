import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory project;
  final script = p.absolute('tool', 'install_skill.dart');

  setUp(() {
    project = Directory.systemTemp.createTempSync('fetch quest install ');
    addTearDown(() => project.deleteSync(recursive: true));
  });

  test(
    'README links both agents to the current project skill before the CLI',
    () {
      final readme = File('README.md')
          .readAsStringSync()
          .replaceAll('\r\n', '\n');
      expect(readme, contains('**Already using a GraphQL client?**'));
      final intro = readme.split('**Already using a GraphQL client?**').first;
      final prompt = RegExp(r'```text\n([\s\S]*?)```').firstMatch(intro)![1]!;
      final lines = prompt.trim().split('\n');
      expect(lines.length, lessThanOrEqualTo(4));
      for (final line in lines) {
        expect(line.length, lessThanOrEqualTo(80));
      }
      const source = 'https://github.com/glynskyi/fetch_quest/tree/main/';
      final url = lines.singleWhere((line) => line.startsWith(source));
      final skill = url.substring(source.length);
      expect(skill, 'skills/fetch-quest');
      expect(File('$skill/SKILL.md').existsSync(), isTrue);
      expect(prompt, isNot(contains('--user')));
    },
  );

  ProcessResult install(String agent, {String? target}) {
    return Process.runSync(
      Platform.resolvedExecutable,
      [script, agent, target ?? project.path],
      workingDirectory: project.path,
      environment: {'HOME': project.path, 'USERPROFILE': project.path},
    );
  }

  String path(String folder) =>
      p.join(project.path, folder, 'skills', 'fetch-quest');

  test('both agents receive all skill resources and repeats are safe', () {
    final result = install('both', target: '.');
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final source = Directory('skills/fetch-quest');
    for (final entity in source.listSync(recursive: true).whereType<File>()) {
      for (final folder in ['.agents', '.claude']) {
        final copy = File(
          p.join(path(folder), p.relative(entity.path, from: source.path)),
        );
        expect(copy.readAsBytesSync(), entity.readAsBytesSync());
      }
    }
    expect(install('both').exitCode, 0);
  });

  test('user scope respects the isolated home and requested client', () {
    expect(install('codex', target: '--user').exitCode, 0);
    expect(File(p.join(path('.agents'), 'SKILL.md')).existsSync(), isTrue);
    expect(Directory(path('.claude')).existsSync(), isFalse);
  });

  test('a customized reference blocks a partial two-agent install', () {
    expect(install('claude').exitCode, 0);
    final file = File(p.join(path('.claude'), 'references', 'setup.md'));
    file.writeAsStringSync('local edits');
    expect(install('both').exitCode, 1);
    expect(file.readAsStringSync(), 'local edits');
    expect(Directory(path('.agents')).existsSync(), isFalse);
  });

  test('invalid agent does not create paths', () {
    expect(install('unknown').exitCode, 64);
    expect(Directory(path('.agents')).existsSync(), isFalse);
  });

  test('a linked root cannot redirect installation', () {
    final elsewhere = Directory(p.join(project.path, 'other'))..createSync();
    Link(p.join(project.path, '.agents')).createSync(elsewhere.path);
    expect(install('both').exitCode, 1);
    expect(elsewhere.listSync(), isEmpty);
  }, skip: Platform.isWindows);
}
