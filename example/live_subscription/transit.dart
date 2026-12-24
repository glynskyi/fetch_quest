import 'package:fetch_quest/fetch_quest.dart';

import 'transit.g.dart';

Future<void> main() async {
  const identification = {'ET-Client-Name': 'glynskyi-fetch_quest'};
  final client = GraphQLClient.http(
    Uri.https('api.entur.io', '/realtime/v2/vehicles/graphql'),
    headers: identification,
    subscriptionTransport: WebSocketSubscriptionTransport(
      Uri.parse('wss://api.entur.io/realtime/v2/vehicles/subscriptions'),
      upgradeHeaders: () => identification,
      connectionParams: () => identification,
    ),
  );
  const oslo = BoundingBox(
    minLat: 59.7,
    minLon: 10.1,
    maxLat: 60.2,
    maxLon: 11.2,
  );
  try {
    final batches = client
        .subscribe(const WatchLines(area: oslo))
        .map((event) => event.dataOrThrow.vehicles ?? const [])
        .where((vehicles) => vehicles.isNotEmpty)
        .timeout(const Duration(seconds: 20))
        .take(2);

    var count = 0;
    await for (final vehicles in batches) {
      final lines = {
        for (final vehicle in vehicles) ?vehicle?.line?.publicCode,
      };
      final routes = lines.isEmpty ? 'unknown' : lines.join(', ');
      print(
        'Entur Oslo batch ${++count} • ${vehicles.length} updates • lines $routes',
      );
    }
    if (count < 2) throw StateError('Entur closed the stream early.');
  } finally {
    client.close();
  }
}
