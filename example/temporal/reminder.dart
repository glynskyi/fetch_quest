import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';

import 'models.dart';
import 'models.g.dart';

// The timetable keeps the previous reminder unless the patch includes time.
final class ReminderServer implements GraphQLTransport {
  String? time = '08:00';
  int requests = 0;

  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) async {
    requests++;
    final patch = request.variables['patch'] as Map<String, Object?>;
    if (patch.containsKey('time')) time = patch['time'] as String?;
    return {
      'data': {
        'updateReminder': {'time': time},
      },
    };
  }
}

Future<void> main() async {
  final server = ReminderServer();
  final client = GraphQLClient(server);
  try {
    for (final patch in const [
      ReminderPatch(), // Keep the saved time.
      ReminderPatch(time: Optional.value(ClockTime(8, 60))), // Reject.
      ReminderPatch(time: Optional.value(null)), // Clear.
      ReminderPatch(time: Optional.value(ClockTime(9, 5))), // Set.
    ]) {
      try {
        final result = await client.execute(UpdateReminder(patch: patch));
        final time = result.dataOrThrow.updateReminder.time;
        final saved = time == null ? 'off' : writeClock(time);
        print('${jsonEncode(patch.toJson())} -> $saved');
      } on GraphQLProtocolException catch (error) {
        if (error.requestStage != GraphQLRequestStage.beforeSend) rethrow;
        if (error.cause case ScalarEncodingException(
          :final path,
          cause: ArgumentError(),
        )) {
          print('Invalid clock fields at $path. No request sent.');
        } else {
          rethrow;
        }
      }
    }
    print('${server.requests} requests sent.');

    // A previous cache format included seconds. Never turn a failed read
    // into an explicit clear or silently drop the seconds.
    try {
      readClock('09:05:30');
    } on FormatException {
      print('Discard the stale reminder and refresh it from the server.');
    }
  } finally {
    client.close();
  }
}
