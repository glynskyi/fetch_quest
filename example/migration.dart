import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'books.g.dart';

// The existing repository method, bound to the old client.
typedef Publish = Future<bool> Function(
  String id, {
  required bool clearSubtitle,
});

final class Books(final GraphQLClient client, {final Publish? legacyPublish}) {
  // Step 1. A subtitle error still leaves a useful title for the preview.
  Future<GraphQLResult<String?>> previewTitle(String id) async {
    final result = await client.execute(GetBook(id: id));
    return result.mapData((data) => data.book?.label);
  }

  // Step 2. Remove the injected method when EditBook is ready to switch.
  Future<bool> publish(String id, {required bool clearSubtitle}) async {
    if (legacyPublish case final publish?) {
      return publish(id, clearSubtitle: clearSubtitle);
    }

    final result = await client.execute(
      EditBook(
        id: id,
        patch: BookPatch(
          status: const Optional.value(Status.PUBLISHED),
          subtitle: clearSubtitle
              ? const Optional.value(null)
              : const Optional.absent(),
        ),
      ),
    );
    final book = result.dataOrThrow.editBook;
    return book.id == id &&
        book.status == Status.PUBLISHED &&
        (!clearSubtitle || book.subtitle == null);
  }
}

// Keep the same call site across both releases. Never replay a failed edit.
Future<String> publishMessage(
  Books books,
  String id, {
  required bool clearSubtitle,
}) async {
  try {
    final confirmed = await books.publish(id, clearSubtitle: clearSubtitle);
    return confirmed ? 'Published $id.' : 'Check book $id before retrying.';
  } on GraphQLResponseException catch (error) {
    final reason = error.errors.isEmpty ? 'Missing data' : 'GraphQL error';
    return '$reason. Check book $id before retrying.';
  } on GraphQLTransportException {
    return 'Request failed. Check book $id before retrying.';
  } on GraphQLProtocolException {
    return 'Invalid request or reply. Check book $id before retrying.';
  }
}

Future<void> main() async {
  final httpClient = MockClient(_serve);
  final client = GraphQLClient.http(
    Uri.https('books.example', '/graphql'),
    client: httpClient,
  );
  try {
    // Stand in for a successful call through the old repository.
    final mixed = Books(
      client,
      legacyPublish: (id, {required clearSubtitle}) async {
        print('Old client received edit $id (clear subtitle: $clearSubtitle).');
        return true;
      },
    );
    final preview = await mixed.previewTitle('41');
    print(preview.data ?? 'No preview');
    if (preview.errors.isNotEmpty) print('Some details are unavailable.');
    print(await publishMessage(mixed, '41', clearSubtitle: false));

    // A later release uses Fetch Quest for both operations.
    final migrated = Books(client);
    print(await publishMessage(migrated, '42', clearSubtitle: true));
    print(await publishMessage(migrated, '43', clearSubtitle: false));
  } finally {
    client.close();
    httpClient.close();
  }
}

Future<http.Response> _serve(http.Request request) async {
  final body = jsonDecode(request.body) as Map<String, Object?>;
  final variables = body['variables'] as Map<String, Object?>;
  final editing = body['operationName'] == 'EditBook';
  final field = editing ? 'editBook' : 'book';
  if (editing) print('Fetch Quest sent ${jsonEncode(variables)}');
  // Simulate an unavailable subtitle in the preview and the last edit.
  return http.Response(
    jsonEncode({
      'data': {
        field: {
          'id': variables['id'],
          'label': 'A Small Planet',
          'revision': null,
          'subtitle': null,
          'status': editing ? 'PUBLISHED' : 'DRAFT',
          if (!editing) 'authors': <Object>[],
        },
      },
      if (variables['id'] != '42')
        'errors': [
          {
            'message': 'Subtitle unavailable',
            'path': [field, 'subtitle'],
          },
        ],
    }),
    200,
  );
}
