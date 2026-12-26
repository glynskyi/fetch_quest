// Run `dart run build_runner build` from this example directory after editing
// the schema or operation, then run `dart run example.dart`.
import 'package:fetch_quest_builder_example/books/api.fetch_quest.dart';

void main() {
  const query = GetBook(key: BookKey.id('42'));

  // Decode the data field of a GraphQL response without a network request.
  final data = query.decode({
    'book': {'title': 'A Small Planet'},
  });
  print(data.book?.title);
}
