# Sharing a mapper across operations

Generate all operations that use the mapper in one Dart library. The fragment
and operations may live in separate GraphQL files. Include all the files in
one generation run. Dart treats classes in separate libraries as distinct
types even if their names match.

```graphql
fragment BookFields on Book {
  id
  label: title
  authors { name }
}

query ReadBook($id: ID!) {
  book(id: $id) { ...BookFields }
}

mutation SaveBook($id: ID!, $patch: BookPatch!) {
  editBook(id: $id, patch: $patch) { ...BookFields }
}
```

With the [books schema](../example/schema.graphql), the generated classes
for both books implement `FragmentBookFields`. Nested objects have their own
interfaces, so a mapper can also accept one author.

```dart
String authorName(FragmentBookFieldsAuthors author) => author.name;

String describe(FragmentBookFields book) =>
    '${book.label} by ${book.authors.map(authorName).join(", ")}';

String? fromRead(ReadBookData data) {
  final book = data.book;
  return book == null ? null : describe(book);
}

String fromSave(SaveBookData data) => describe(data.editBook);
```

Interfaces expose read-only getters. The response object already implements
the interface, so passing it to a mapper requires no conversion. Operation
models retain their constructors, decoders and any extra selected fields.
The fragment adds no extra network request or response wrapper.

Results of different operations are never equal, even if both implement the
interface. Compare the getters you need instead, for example in a record such as
`(book.id, book.label)`.

## Which results implement the interface?

- An unconditional spread contributes its interface at that selection.
  Spreads inside another fragment also work. A fragment that always includes
  another can be passed to a mapper for the included fragment.
- A spread guarded by a variable, a literal that excludes it, or a conditional
  inline fragment makes no such promise. `@include(if: true)` and
  `@skip(if: false)` are unconditional. A guarded field **inside** a fragment
  has a nullable getter. If merging another selection weakens a required
  nested getter, that result omits the incompatible interface.
- For a spread on a specific object inside an interface or union, narrow to
  the matching concrete variant before calling the mapper. A fragment on an
  abstract type exposes only common leaf fields available even on an unknown
  implementation. This also applies to abstract children. Selections with no
  shareable getters produce no interface. Use named fragments on concrete
  types for branch-specific fields.

Getter names follow response keys, including aliases. List and element
nullability, enum types and [custom scalar mappings](scalars.md) follow the
generated models. The generator prefixes a fragment's capitalized name with
`Fragment` and appends capitalized response keys for nested interfaces.
Reserved names and collisions can add numeric suffixes. Inspect the generated
declarations after adding aliases or combining libraries.

The compiler limits each operation to 100,000 expanded selections. It also
allows up to 100,000 selections to build the interfaces that operation uses,
and 1,000,000 to check that fields merge, including in branches that can never
match.
Repeated spreads of a single fragment share its definition. Many wrapper
fragments that each repeat a large shape can reach the interface limit.
