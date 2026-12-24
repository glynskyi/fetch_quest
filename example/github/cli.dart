import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';

/// Keep authentication in the GitHub CLI. Only the request goes to its stdin.
final class GitHubCli implements GraphQLTransport {
  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) async {
    final payload = jsonEncode(request.toJson());
    final process = await Process.start('gh', [
      'api',
      'graphql',
      '--hostname',
      'github.com',
      '--input',
      '-',
    ]);
    unawaited(request.abortTrigger?.then((_) => process.kill()));
    process.stdin.writeln(payload);
    final (code, body, _, _) = await (
      process.exitCode,
      process.stdout.transform(utf8.decoder).join(),
      process.stderr.drain<void>(),
      process.stdin.close(),
    ).wait;
    if (code != 0) {
      throw const GraphQLTransportException(
        'GitHub request failed. Check gh auth status and API limits.',
      );
    }
    return jsonDecode(body) as Map<String, Object?>;
  }
}
