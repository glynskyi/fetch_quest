@TestOn('browser')
library;

import 'package:fetch_quest/fetch_quest.dart';
import 'package:test/test.dart';

void main() {
  test('rejects native pings before fetching credentials', () async {
    final transport = WebSocketSubscriptionTransport(
      Uri.parse('wss://example.test/graphql'),
      pingInterval: const Duration(seconds: 30),
      connectionParams: () => fail('Unexpected params callback'),
      reconnectDelays: [Duration.zero],
    );
    await expectLater(
      transport.subscribe(GraphQLRequest('subscription { value }')),
      emitsInOrder([
        emitsError(
          isA<GraphQLTransportException>().having(
            (error) => error.message,
            'message',
            contains('pingInterval'),
          ),
        ),
        emitsDone,
      ]),
    );
  });

  test('rejects upgrade headers before fetching any credentials', () async {
    final transport = WebSocketSubscriptionTransport(
      Uri.parse('wss://example.test/graphql'),
      upgradeHeaders: () => fail('Unexpected header callback'),
      connectionParams: () => fail('Unexpected params callback'),
      reconnectDelays: [Duration.zero],
    );
    await expectLater(
      transport.subscribe(GraphQLRequest('subscription { value }')),
      emitsInOrder([
        emitsError(
          isA<GraphQLTransportException>().having(
            (error) => error.message,
            'message',
            contains('upgradeHeaders'),
          ),
        ),
        emitsDone,
      ]),
    );
  });
}
