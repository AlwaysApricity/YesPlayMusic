// Temporary: time the real server through the app's AbsClient.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/books/abs_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('timing', (t) async {
    HttpOverrides.global = null;
    await t.runAsync(() async {
      final sw = Stopwatch()..start();
      final token = await AbsClient.login(
        server: 'http://localhost:13378',
        username: 'root',
        password: 'AZXYQ20001107',
      );
      // ignore: avoid_print
      print('login ${sw.elapsedMilliseconds}ms');
      final c = AbsClient(server: 'http://localhost:13378', token: token);
      sw.reset();
      final libs = await c.libraries();
      // ignore: avoid_print
      print('libraries ${libs.length} in ${sw.elapsedMilliseconds}ms');
      sw.reset();
      final items = await c.libraryItems(libs.first.id);
      // ignore: avoid_print
      print('items ${items.length} in ${sw.elapsedMilliseconds}ms');
      sw.reset();
      final first = '${items.first['id']}';
      for (var i = 0; i < 5; i++) {
        final d = await c.item(first);
        if (i == 0) {
          // ignore: avoid_print
          print('item ${d.length} keys in ${sw.elapsedMilliseconds}ms');
        }
      }
      // ignore: avoid_print
      print('5 items in ${sw.elapsedMilliseconds}ms');
    });
  });
}
