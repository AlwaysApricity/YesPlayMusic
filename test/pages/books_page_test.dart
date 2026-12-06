// Books pages: the connection form before a server is set, the shelf once connected,
// and opening a book from the shelf.

import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/books/books_controller.dart';
import 'package:yesplaymusic/l10n/l10n.dart';
import 'package:yesplaymusic/pages/books/books_page.dart';
import 'package:yesplaymusic/pages/books/shared.dart';
import 'package:yesplaymusic/pages/spine_shelf.dart';
import 'package:yesplaymusic/state.dart';

import '../books/fake_abs.dart';
import 'pages_smoke_test.dart' show appFor, prepareEnv;

/// Pages have spinners and entrance animations that pumpAndSettle never finishes,
/// so pump a fixed number of frames.
Future<void> _frames(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _waitFor(
  bool Function() done, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final end = DateTime.now().add(timeout);
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting for the shelf');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppState app;
  HttpOverrides? savedOverrides;

  setUpAll(prepareEnv);

  setUp(() {
    // flutter_test answers every HTTP request with 400; the books code needs the fake server.
    savedOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    app = AppState();
    app.clearQueue();
  });

  tearDown(() async {
    await BooksController.instance.disconnect();
    app.dispose();
    HttpOverrides.global = savedOverrides;
  });

  testWidgets('未连接时显示连接表单，可切换令牌与账号登录', (t) async {
    await t.pumpWidget(appFor(app, child: const BooksPage()));
    await _frames(t);
    expect(find.text(L.booksConnectTitle), findsOneWidget);
    expect(find.text(L.booksServer), findsOneWidget);
    expect(find.text(L.booksToken), findsOneWidget);
    expect(find.text(L.booksConnect), findsOneWidget);

    await t.tap(find.text(L.booksUseAccount));
    await _frames(t);
    expect(find.text(L.booksUsername), findsOneWidget);
    expect(find.text(L.booksPassword), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('连接表单在窄窗口居中且不溢出', (t) async {
    t.view.physicalSize = const Size(900, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(appFor(app, child: const BooksPage()));
    await _frames(t);
    expect(t.takeException(), isNull);
    final title = t.getRect(find.text(L.booksConnectTitle));
    expect((title.center.dx - 450).abs(), lessThan(2));
  });

  testWidgets('连接后显示书架，点开进入书籍页', (t) async {
    final c = BooksController.instance;
    late FakeAbs abs;
    // Real HTTP can't progress while the test binding drives the clock: the fake server
    // and the client both have to live in the real zone.
    await t.runAsync(() async {
      abs = await FakeAbs.start();
      c.attach(app);
      final connected = await c.connect(server: abs.url, token: 'tk');
      expect(
        connected,
        isTrue,
        reason: 'connect failed: ${c.failure?.kind} ${c.failure?.detail}',
      );
      await _waitFor(() => c.books.every((b) => b.detailLoaded));
    });
    addTearDown(abs.close);

    app.open('/books');
    await t.pumpWidget(appFor(app));
    await _frames(t);
    expect(find.text('Book One'), findsOneWidget);
    expect(find.text('Book Two'), findsOneWidget);
    // The filter tabs carry the same wording as the badges.
    expect(find.text(L.booksStateDone), findsAtLeastNWidgets(1));
    expect(find.text(L.booksStateNone), findsAtLeastNWidgets(1));
    // Only the transcribed book gets the check on its cover.
    expect(find.byType(TranscribedMark), findsOneWidget);
    expect(t.takeException(), isNull);

    // Shelf settings apply immediately, without leaving the page.
    expect(find.byType(SpineShelf), findsOneWidget);
    c.setLayout(BooksLayout.grid);
    await _frames(t);
    expect(find.byType(SpineShelf), findsNothing);
    c.setLayout(BooksLayout.spine);
    await _frames(t);
    expect(find.byType(SpineShelf), findsOneWidget);
    c.setShowMark(false);
    await _frames(t);
    expect(find.byType(TranscribedMark), findsNothing);
    c.setShowMark(true);
    await _frames(t);
    expect(find.byType(TranscribedMark), findsOneWidget);

    await t.tap(find.text('Book One'));
    await _frames(t);
    expect(app.path, '/books/item-1');
    expect(find.text(L.booksChapters), findsOneWidget);
    expect(find.text('Chapter 1'), findsOneWidget);
    expect(find.text('Chapter 2'), findsOneWidget);
    expect(find.text(L.booksFiles), findsOneWidget);
    expect(find.text(L.booksContinue), findsOneWidget);
    // The detail page doesn't restate the transcript state as a banner.
    expect(find.text(L.booksStateDone), findsNothing);
    expect(find.text(L.booksStatePartial), findsNothing);
    expect(t.takeException(), isNull);
  });
}
