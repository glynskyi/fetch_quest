// Keep this file free of dart:io. CI exercises the same generated decoders
// on the VM, JavaScript and Wasm.
import 'dart:convert';

import 'package:test/test.dart';

import '../example/books.g.dart';
import '../example/catalog.g.dart';

const _query = GetBook(id: '42');
const _book = {
  'id': '42',
  'label': 'Dune',
  'status': 'PUBLISHED',
  'subtitle': null,
  'authors': [
    {'name': 'Frank Herbert'},
  ],
};

int? _revision(Object? value) => _query
    .decode({
      'book': {..._book, 'revision': value},
    })
    .book!
    .revision;

void main() {
  test('Int accepts integral JSON numbers within the signed 32-bit range', () {
    for (final (token, expected) in const [
      ('1', 1),
      ('1.0', 1),
      ('1e0', 1),
      ('-0.0', 0),
      ('-2147483648.0', -2147483648),
      ('2147483647.0', 2147483647),
    ]) {
      expect(_revision(jsonDecode(token)), expected, reason: token);
    }
    for (final token in ['1.5', '-2147483649', '2147483648', '"1"', 'true']) {
      expect(
        () => _revision(jsonDecode(token)),
        throwsFormatException,
        reason: token,
      );
    }
    for (final n in [double.nan, double.infinity, double.negativeInfinity]) {
      expect(() => _revision(n), throwsFormatException);
    }
  });

  test('nullable parent, null fragment field and missing key are distinct', () {
    expect(_query.decode({'book': null}).book, isNull);
    expect(() => _query.decode({}), throwsFormatException);
    expect(_revision(null), isNull);
    expect(() => _query.decode({'book': _book}), throwsFormatException);
  });

  test('typed lists preserve equality and hash keys after decoding', () {
    final result = _query.decode({
      'book': {..._book, 'revision': 1},
    });
    final index = {result: 1};
    final authors = result.book!.authors;
    expect(
      () => authors[0] = const GetBookDataBookAuthors(name: 'Changed'),
      throwsUnsupportedError,
    );
    expect(() => authors.clear(), throwsUnsupportedError);
    expect(index[result], 1);
  });

  test('unknown variant data snapshots nested maps and lists', () {
    final credits = [
      {'name': 'Ada'},
    ];
    final data = const Search(details: false).decode({
      'search': [
        {'__typename': 'Magazine', 'credits': credits},
      ],
    });
    final index = {data: 1};
    final variant = data.search.single as SearchDataSearchUnknown;
    credits.single['name'] = 'Changed';
    final saved = variant.rawData['credits']! as List<Object?>;
    final author = saved.single! as Map<String, Object?>;
    expect(author['name'], 'Ada');
    expect(() => author['name'] = 'New', throwsUnsupportedError);
    expect(() => saved[0] = null, throwsUnsupportedError);
    expect(index[data], 1);
  });
}
