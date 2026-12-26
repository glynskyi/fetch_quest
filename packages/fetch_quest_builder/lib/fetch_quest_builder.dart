/// The build_runner adapter for Fetch Quest manifests.
library;

import 'package:build/build.dart';
import 'package:fetch_quest/config.dart';

/// Creates the builder for `*.fetch_quest.yaml` inputs.
///
/// Configure each library in its own manifest. Use `generate_for` in
/// `build.yaml` to restrict which manifests are built.
Builder fetchQuestBuilder(BuilderOptions options) {
  if (options.config.isNotEmpty) {
    throw ArgumentError(
      'Configure Fetch Quest in a .fetch_quest.yaml file. '
      'Unexpected builder options: ${options.config.keys.join(', ')}.',
    );
  }
  return const _FetchQuestBuilder();
}

final class _FetchQuestBuilder implements Builder {
  const _FetchQuestBuilder();

  @override
  Map<String, List<String>> get buildExtensions => const {
    '.fetch_quest.yaml': ['.fetch_quest.dart'],
  };

  @override
  Future<void> build(BuildStep step) async {
    final input = step.inputId;
    Future<String> read(String path) async {
      final id = AssetId(input.package, path);
      if (!await step.canRead(id)) {
        throw FormatException(
          '${input.path}: Cannot read "$path". Check the path and target sources.',
        );
      }
      return step.readAsString(id);
    }

    try {
      final project = await FetchQuestProject.load(
        input.path,
        read: read,
        find: (pattern) => step.findAssets(pattern).map((file) => file.path),
      );
      final output = step.allowedOutputs.single;
      if (output.path != project.outputPath) {
        throw StateError('Unexpected output for ${input.path}: ${output.path}');
      }
      await step.writeAsString(
        output,
        project.generate(onWarning: log.warning),
      );
    } on FormatException catch (error) {
      log.severe(error.message);
    }
  }
}
