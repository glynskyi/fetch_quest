import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:fetch_quest/generator.dart';
import 'package:fetch_quest/src/compiler/compiler.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/books.g.dart';
import '../example/catalog.g.dart' show WatchCatalog, WatchCatalogData;

void main() {
  test('only generated queries support event-driven refresh', () {
    const GraphQLQuery<GetBookData> query = GetBook(id: '42');
    const GraphQLMutation<EditBookData> mutation = EditBook(
      id: '42',
      patch: BookPatch(),
    );
    const Subscription<WatchCatalogData> subscription = WatchCatalog();

    expect(query, isA<Operation<GetBookData>>());
    expect(mutation, isA<Operation<EditBookData>>());
    expect(query, isNot(isA<GraphQLMutation<Object?>>()));
    expect(subscription, isNot(isA<GraphQLMutation<Object?>>()));
    expect(mutation, isNot(isA<GraphQLQuery<Object?>>()));
    expect(subscription, isNot(isA<GraphQLQuery<Object?>>()));
    expect(subscription, isNot(isA<Operation<Object?>>()));
  });

  test(
    'optional patch shorthand preserves explicit clears and empty values',
    () {
      BookPatch patch(String? text, Status? status) => BookPatch(
        subtitle: Optional.ifNotNull(text),
        status: Optional.ifNotNull(status),
      );
      expect(patch(null, null).toJson(), isEmpty);
      expect(patch('', Status.DRAFT).toJson(), {
        'subtitle': '',
        'status': 'DRAFT',
      });
      expect(const BookPatch(subtitle: Optional.value(null)).toJson(), {
        'subtitle': null,
      });
      expect(Optional.ifNotNull(0), isA<Present<int>>());
      expect(Optional.ifNotNull(false), isA<Present<bool>>());
    },
  );

  test('the checked-in example comes from the current compiler', () {
    final source = generate(
      schema: File('example/schema.graphql').readAsStringSync(),
      document: File('example/books.graphql').readAsStringSync(),
    );
    expect(source, File('example/books.g.dart').readAsStringSync());
  });

  test('query decodes aliases, lists, and errors together over HTTP', () async {
    final httpClient = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      expect(body['operationName'], 'GetBook');
      expect(body['variables'], {'id': '42'});
      final document = body['query']! as String;
      expect(document, isNot(contains('EditBook')));
      expect(document, contains('label: title'));
      expect(parseString(document).definitions, hasLength(2));
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'data': {
              'book': {
                'id': '42',
                'revision': null,
                'label': 'Żółty',
                'status': 'DRAFT',
                'authors': [
                  {'name': 'Zoë'},
                ],
                'subtitle': null,
              },
            },
            'errors': [
              {
                'message': 'Hidden',
                'path': ['book', 'subtitle'],
              },
            ],
          }),
        ),
        200,
      );
    });
    final client = GraphQLClient.http(
      Uri.https('example.org', '/graphql'),
      client: httpClient,
    );
    addTearDown(httpClient.close);
    addTearDown(client.close);
    final result = await client.execute(const GetBook(id: '42'));
    expect(result.data!.book!.label, 'Żółty');
    expect(result.data!.book!.authors.single.name, 'Zoë');
    expect(result.data!.book!.status, Status.DRAFT);
    expect(result.errors.single.path, ['book', 'subtitle']);
  });

  test(
    'typed mutation preserves omission, null, empty list and enums',
    () async {
      expect(const BookPatch().toJson(), isEmpty);
      expect(const BookPatch(tags: Optional.value(null)).toJson(), {
        'tags': null,
      });
      expect(const BookPatch(subtitle: Optional.value('abc')).toJson(), {
        'subtitle': 'abc',
      });
      final httpClient = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, Object?>;
        expect(body['operationName'], 'EditBook');
        expect(body['variables'], {
          'id': '42',
          'patch': {
            'subtitle': null,
            'status': 'PUBLISHED',
            'tags': <String>[],
          },
        });
        return http.Response(
          '{"data":{"editBook":{"id":"42","revision":null,"label":"A",'
          '"subtitle":null,"status":"PUBLISHED"}}}',
          200,
        );
      });
      final client = GraphQLClient.http(
        Uri.https('example.org', '/graphql'),
        client: httpClient,
      );
      addTearDown(httpClient.close);
      addTearDown(client.close);
      final result = await client.execute(
        const EditBook(
          id: '42',
          patch: BookPatch(
            subtitle: Optional.value(null),
            status: Optional.value(Status.PUBLISHED),
            tags: Optional.value([]),
          ),
        ),
      );
      expect(result.data!.editBook.status, Status.PUBLISHED);
    },
  );

  test('wire text round-trips string literals and block strings', () {
    const source = r'''
query Escapes {
  a: echo(text: "Quote \" and \\ slash\n$ interpolation")
  b: echo(text: """
    line one
    line two
  """)
}
''';
    const schema = 'type Query { echo(text: String!): String! }';
    final op = compile(schema, 'schema', {'op': source}).operations.single;
    List<String> literals(String document) {
      final operation =
          parseString(document).definitions.single as OperationDefinitionNode;
      return operation.selectionSet.selections
          .cast<FieldNode>()
          .map((f) => (f.arguments.single.value as StringValueNode).value)
          .toList();
    }

    expect(literals(op.document), literals(source));
  });

  test(
    'diamond fragments merge fields and emit one copy of each definition',
    () {
      final op = compile(
        'type Query { node: Node! } type Node { id: ID! name: String }',
        'schema',
        {
          'main': '''
        query Get { node { ...A ...B } node { name } }
        fragment A on Node { ...Both }
        fragment B on Node { ...Both }
        fragment Both on Node { id }
      ''',
        },
      ).operations.single;
      expect(op.fields.single.children.map((f) => f.key), ['id', 'name']);
      expect(parseString(op.document).definitions, hasLength(4));
    },
  );
}
