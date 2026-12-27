import 'package:fetch_quest/fetch_quest.dart';
import 'package:fetch_quest/temporal.dart';

import 'schedule.g.dart';

typedef _Json = Map<String, Object?>;

final class _Timetable
    implements GraphQLTransport, GraphQLSubscriptionTransport {
  @override
  Future<_Json> send(GraphQLRequest request) async => {
    'data': {
      'departure': {'day': request.variables['day'], 'time': '09:45'},
    },
  };

  @override
  Stream<_Json> subscribe(GraphQLRequest request) async* {
    // This date would roll over to March if parsed with DateTime.parse.
    yield {
      'data': {
        'departureChanged': {'day': '2041-02-29', 'time': '09:50'},
      },
    };
  }
}

Future<void> main() async {
  final server = _Timetable();
  final client = GraphQLClient(server, subscriptionTransport: server);
  final day = readDate('2041-02-28');
  try {
    final result = await client.execute(
      NextDeparture(day: day, after: readTime('09:00')),
    );
    final departure = result.dataOrThrow.departure;
    print(
      'Departure ${writeDate(departure.day)} at ${writeTime(departure.time)}',
    );

    try {
      // The server only accepts whole minutes. No request is sent.
      await client.execute(
        NextDeparture(day: day, after: const Duration(seconds: 1)),
      );
    } on GraphQLProtocolException catch (error) {
      if (error.requestStage != GraphQLRequestStage.beforeSend) rethrow;
      if (error.cause case ScalarEncodingException(
        :final scalar,
        :final path,
      )) {
        print('Invalid $scalar at $path');
      } else {
        rethrow;
      }
    }

    try {
      await for (final event in client.subscribe(WatchDepartures(day: day))) {
        print(
          'Updated time ${writeTime(event.dataOrThrow.departureChanged.time)}',
        );
      }
    } on GraphQLProtocolException catch (error) {
      if (error.cause is! FormatException) rethrow;
      print('Invalid timetable update. The subscription ended.');
    }
  } finally {
    client.close();
  }
}
