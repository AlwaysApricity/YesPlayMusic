// The abstract covers a book without artwork gets.
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/books/covers.dart';

void main() {
  test('the same book always gets the same cover', () {
    expect(
      bookCoverAsset('6fd6e367-2025-4da4-807a-2719d6e5d4e6'),
      bookCoverAsset('6fd6e367-2025-4da4-807a-2719d6e5d4e6'),
    );
  });

  test('every pick is one of the bundled assets', () {
    for (var i = 0; i < 500; i++) {
      expect(bookCovers, contains(bookCoverAsset('book-$i')));
    }
  });

  test('ids spread over the set instead of piling on one cover', () {
    final seen = {for (var i = 0; i < 300; i++) bookCoverAsset('book-$i')};
    expect(seen.length, greaterThan(bookCovers.length ~/ 2));
  });
}
