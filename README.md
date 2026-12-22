# Fetch Quest

Fetch Quest is a schema-first GraphQL code generator and typed client for Dart and Flutter. Give it a local schema and your GraphQL operations. It checks them together and generates Dart constructors for your variables and response models for the fields you selected.

```dart
final result = await client.execute(const GetBook(id: '42'));
print(result.data?.book?.label);
```

Version **0.0.1** supports named queries and mutations over HTTP. The generator runs directly from the Dart CLI without a build configuration. See the [supported features](#supported-features) and [migration guide for graphql_codegen](https://github.com/glynskyi/fetch_quest/blob/main/doc/migration.md) before moving an existing app.

## Quickstart

Use **Flutter 3.50.4 or later** with **Dart 3.14 or later**. Resolve dependencies through Flutter. The generated library and client use Dart and have no widget dependencies. Add Fetch Quest as a regular dependency so generated code can import the runtime.

```sh
flutter pub add fetch_quest
```

### 1. Save your schema and operation

Create `schema.graphql` in the project root.

```graphql
type Query {
  book(id: ID!): Book
}

type Book {
  id: ID!
  title: String!
  authors: [Author!]!
}

type Author {
  name: String!
}
```

Create `books.graphql` alongside it.

```graphql
query GetBook($id: ID!) {
  book(id: $id) {
    label: title
    authors { name }
  }
}
```

### 2. Generate Dart

```sh
dart run fetch_quest generate --schema schema.graphql --output lib/books.g.dart books.graphql
```

The generator uses constant primary constructors for operation and response classes. The generated `GetBook` constructor requires a string `id`. Its response has a nullable `book`, a non-null `label` from the alias, and a list of non-null authors. The unselected `Book.id` field is absent from the model.

### 3. Execute the query

In `lib/read_book.dart`, import the runtime and generated file. Pass your server's GraphQL endpoint to `readBook`.

```dart
import 'package:fetch_quest/fetch_quest.dart';

import 'books.g.dart';

Future<void> readBook(Uri endpoint) async {
  final client = GraphQLClient.http(endpoint);
  try {
    final result = await client.execute(const GetBook(id: '42'));
    for (final error in result.errors) {
      print(error.message);
    }
    if (result.data?.book case final book?) {
      print(book.label);
      for (final author in book.authors) {
        print(author.name);
      }
    }
  } finally {
    client.close();
  }
}
```

To try both a query and a mutation without a server, run the [complete example](https://github.com/glynskyi/fetch_quest/blob/main/example/example.dart) from this repository. It includes a [schema](https://github.com/glynskyi/fetch_quest/blob/main/example/schema.graphql), [operations](https://github.com/glynskyi/fetch_quest/blob/main/example/books.graphql), [generated library](https://github.com/glynskyi/fetch_quest/blob/main/example/books.g.dart) and a mock HTTP client.

```sh
flutter pub get
dart run example/example.dart
```

## Validation and generation

The `validate` command checks operations without writing Dart. You can list several files and share named fragments across them.

```sh
dart run fetch_quest validate --schema schema.graphql books.graphql
dart run fetch_quest generate --schema schema.graphql --output lib/books.g.dart --check books.graphql
```

Use `--check` in CI to fail when the generated file is missing or stale. Run the same command without `--check` to update it. The CLI sorts the input paths and skips writes when the output matches. It refuses to overwrite a file without the Fetch Quest header.

For example, selecting `titlle` on `Book` produces a diagnostic like `books.graphql:3:5: Unknown field "Book.titlle".` Validation stops at the first error. Invalid inputs and stale output exit with status 1. Invalid command usage exits with status 64.

For tooling, import `package:fetch_quest/generator.dart`. The `validate` and `generate` functions take `schema` and `document` strings. Their `validateSources` and `generateSources` counterparts accept a map of filenames to document text, plus the schema string and optional schema filename. They throw `FormatException` on invalid or unsupported input.

## Mutations and optional inputs

The [example schema](https://github.com/glynskyi/fetch_quest/blob/main/example/schema.graphql) defines a `BookPatch` input. A missing key lets the server apply its own default. Passing an explicit null can clear a nullable field.

```dart
const BookPatch().toJson();                                // {}
const BookPatch(subtitle: Optional.value(null)).toJson();  // {"subtitle": null}
const BookPatch(tags: Optional.value([])).toJson();        // {"tags": []}

final result = await client.execute(
  const EditBook(
    id: '42',
    patch: BookPatch(
      subtitle: Optional.value(null),
      status: Optional.value(Status.PUBLISHED),
    ),
  ),
);
```

Required variables and input fields are named constructor arguments. An omittable value uses `Optional<T>` and defaults to `Optional.absent()`. A non-null field with a default uses a non-null `T`, so callers can omit it but cannot pass null.

## HTTP, errors and raw documents

Reuse a `GraphQLClient` across requests and close it when finished. `GraphQLClient.http` sends UTF-8 JSON POST requests. Set `headers` for static headers, or inject a [package:http](https://pub.dev/packages/http) client to control authentication, timeouts and platform behavior. The caller owns an injected client. To replace the entire request transport, implement `GraphQLTransport.send` and pass it to `GraphQLClient(transport)`.

For a one-off request, `executeRaw` sends text without local validation or generation.

```dart
final result = await client.executeRaw(
  r'query Title($id: ID!) { book(id: $id) { title } }',
  operationName: 'Title',
  variables: {'id': '42'},
);
print(result.data?['book']);
```

- A `GraphQLResult<T>` can hold both `data` and `errors`. Inspect each error's message, path, source locations and extensions. Response-level extensions are available separately.
- A `GraphQLTransportException` reports a failed request or unsuccessful HTTP status. A response labeled `application/graphql-response+json` is parsed for GraphQL errors even on a non-2xx status.
- A `GraphQLProtocolException` reports malformed JSON, an invalid response envelope or a failed typed decode. The underlying `cause` can contain application data.

## Supported features

| Area | Available in 0.0.1 | Limits |
| --- | --- | --- |
| Schema | Local SDL, explicit or conventional roots, objects, enums and input objects | Supply merged SDL. No introspection downloads, schema extensions or OneOf inputs. |
| Operations | Named queries and mutations, aliases, arguments, variables, defaults and `__typename` | No subscriptions, executable directives or anonymous operations in generated code. |
| Fragments | Shared named fragments and inline fragments on the same concrete object, with merged selections | Interface and union selections are unsupported. Each supplied fragment must be used. |
| Types | Nested lists, independent list and element nullability, typed enums and variable serialization | Unknown response enum values fail decoding. Custom scalars use JSON-compatible `Object` or `Object?`. Supply structured custom scalar inputs as variables. |
| Validation | Type references, input coercion, required arguments, variable positions, selection shapes, conflicts and fragment cycles | The validator covers a subset of GraphQL. Schema directive semantics and full schema conformance are outside this release. |
| Execution | Generated operations, raw text, a replaceable request transport and HTTP POST | No normalized cache, streaming or built-in HTTP/2 or HTTP/3 negotiation controls. |

`ID` and `String` map to `String`, `Int` to `int`, `Float` to `double`, and `Boolean` to `bool`. Generated identifiers retain GraphQL spelling when possible. A leading underscore gains a `gql` prefix. Reserved names and collisions gain numeric suffixes. JSON keys and operation names keep their wire spelling.

## Development

```sh
dart analyze --fatal-infos
dart test
dart run benchmark/benchmark.dart
```

The [benchmark](https://github.com/glynskyi/fetch_quest/blob/main/benchmark/README.md) measures validation, generation and response decoding separately. The [roadmap](https://github.com/glynskyi/fetch_quest/blob/main/doc/roadmap.md) describes the next milestones and their release checks. Report reproducible failures with a small schema, operation and expected result in the [issue tracker](https://github.com/glynskyi/fetch_quest/issues).

[MIT license](https://github.com/glynskyi/fetch_quest/blob/main/LICENSE)
