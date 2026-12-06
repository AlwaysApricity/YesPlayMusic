// The spine shelf's scrolling: a mouse wheel steps a record per notch, a
// trackpad follows the fingers and snaps, and both always settle on a record
// that sits in the center, however fast the input arrives.

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/pages/spine_shelf.dart';
import 'package:yesplaymusic/state.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;

/// A shelf whose selection is kept in the test, so [selected] records what the
/// shelf reported and where it ended up.
class _ShelfApp extends StatefulWidget {
  const _ShelfApp({required this.ids, this.sync = true});
  final List<String> ids;

  /// Whether the page passes the new selection straight back, as the music
  /// library does. The books page keeps it in a controller that doesn't notify,
  /// so its shelf widget can go a while before seeing the new id.
  final bool sync;

  @override
  State<_ShelfApp> createState() => _ShelfAppState();
}

class _ShelfAppState extends State<_ShelfApp> {
  late String _selected = widget.ids.first;
  final List<String> selected = [];

  @override
  Widget build(BuildContext context) => SpineShelf(
    items: [
      for (final id in widget.ids)
        SpineItem(id: id, title: 'Book $id', subtitle: 'Author', spine: 48),
    ],
    selectedId: _selected,
    onSelect: (id) {
      selected.add(id);
      if (widget.sync) setState(() => _selected = id);
    },
    onOpen: (_) {},
    timeline: (_, _, _) => const SizedBox(height: 44),
  );
}

Future<void> _openShelf(WidgetTester t, int count, {bool sync = true}) async {
  t.view.physicalSize = const Size(1440, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final app = AppState();
  addTearDown(app.dispose);
  await t.pumpWidget(
    appFor(
      app,
      child: _ShelfApp(
        ids: [for (var i = 0; i < count; i++) 'b$i'],
        sync: sync,
      ),
    ),
  );
  await t.pumpAndSettle();
}

_ShelfAppState _state(WidgetTester t) =>
    t.state<_ShelfAppState>(find.byType(_ShelfApp));

/// The record whose center is closest to the shelf's center: what the user sees
/// pulled out, independent of what the shelf has already reported.
String? _centered(WidgetTester t, int count) {
  final mid = t.getRect(find.byType(SpineShelf)).center.dx;
  String? best;
  var bestDistance = double.infinity;
  for (var i = 0; i < count; i++) {
    final finder = find.byKey(ValueKey('b$i'));
    if (finder.evaluate().isEmpty) continue;
    final distance = (t.getCenter(finder).dx - mid).abs();
    if (distance < bestDistance) {
      bestDistance = distance;
      best = 'b$i';
    }
  }
  return best;
}

/// One mouse wheel notch at the shelf's center; a notch is what a wheel reports.
Future<void> _notch(
  WidgetTester t, {
  int notches = 1,
  int gap = 80,
  double dy = 53,
}) async {
  final pointer = TestPointer(1, PointerDeviceKind.mouse);
  pointer.hover(const Offset(720, 300));
  for (var i = 0; i < notches; i++) {
    t.binding.handlePointerEvent(pointer.scroll(Offset(0, dy)));
    await t.pump(Duration(milliseconds: gap));
  }
}

void main() {
  setUpAll(prepareEnv);

  testWidgets('鼠标滚轮每格移动一本，停下后整本居中', (t) async {
    await _openShelf(t, 20);
    final app = _state(t);
    expect(_centered(t, 20), 'b0');

    await _notch(t, notches: 3);
    await t.pumpAndSettle();

    // Every notch moved the shelf, and it rests exactly on the last one.
    expect(app.selected, ['b1', 'b2', 'b3']);
    expect(_centered(t, 20), 'b3');
    expect(
      (t.getCenter(find.byKey(const ValueKey('b3'))).dx -
              t.getRect(find.byType(SpineShelf)).center.dx)
          .abs(),
      lessThan(2),
    );
  });

  testWidgets('快速连续滚轮不落后：滚动过程中书架就跟上目标', (t) async {
    await _openShelf(t, 20);
    final app = _state(t);

    // Eight notches 16 ms apart: faster than the shelf can move, so it must
    // still be well past the first records by the end of the burst, not sitting
    // at b0 until the wheel stops.
    await _notch(t, notches: 8, gap: 16);
    final during = _centered(t, 20);
    expect(during, isNotNull);
    expect(
      int.parse(during!.substring(1)),
      greaterThanOrEqualTo(3),
      reason: 'the shelf should follow the wheel instead of lagging behind it',
    );

    await t.pumpAndSettle();
    expect(app.selected.last, 'b8');
    expect(_centered(t, 20), 'b8');
  });

  testWidgets('触控板双指滑动跟手，松手后吸附到一本', (t) async {
    await _openShelf(t, 20);
    final app = _state(t);

    final pointer = TestPointer(2, PointerDeviceKind.trackpad);
    pointer.hover(const Offset(720, 300));
    t.binding.handlePointerEvent(pointer.panZoomStart(const Offset(720, 300)));
    // 8 × 16 px of finger travel: about one record.
    for (var i = 1; i <= 8; i++) {
      t.binding.handlePointerEvent(
        pointer.panZoomUpdate(
          const Offset(720, 300),
          pan: Offset(-16.0 * i, 0),
        ),
      );
      await t.pump(const Duration(milliseconds: 16));
    }
    t.binding.handlePointerEvent(pointer.panZoomEnd());
    await t.pumpAndSettle();

    expect(app.selected, ['b1']);
    expect(_centered(t, 20), 'b1');
  });

  testWidgets('触控板滚轮事件（逐像素）方向与鼠标一致，并吸附', (t) async {
    await _openShelf(t, 20);
    final app = _state(t);

    // A trackpad reports pixels instead of notches; 120 px is about one record.
    final pointer = TestPointer(3, PointerDeviceKind.trackpad);
    pointer.hover(const Offset(720, 300));
    for (var i = 0; i < 10; i++) {
      t.binding.handlePointerEvent(pointer.scroll(const Offset(0, 12)));
      await t.pump(const Duration(milliseconds: 16));
    }
    // A trackpad stream has no end event: it settles once it stops.
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpAndSettle();

    expect(app.selected, ['b1']);
    expect(_centered(t, 20), 'b1');

    // The other way goes back, one record at a time.
    for (var i = 0; i < 10; i++) {
      t.binding.handlePointerEvent(pointer.scroll(const Offset(0, -12)));
      await t.pump(const Duration(milliseconds: 16));
    }
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpAndSettle();
    expect(app.selected.last, 'b0');
    expect(_centered(t, 20), 'b0');
  });

  testWidgets('一开始就停在选中的一本；书架很大时也不会散架', (t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    // 400 books: only the records around the center are built, and the prefix
    // sums must keep every one of them in its place.
    await t.pumpWidget(
      appFor(app, child: _ShelfApp(ids: [for (var i = 0; i < 400; i++) 'b$i'])),
    );
    await t.pumpAndSettle();
    expect(_centered(t, 400), 'b0');

    await _notch(t, notches: 20, gap: 40);
    await t.pumpAndSettle();
    expect(_centered(t, 400), 'b20');
    expect(_state(t).selected.last, 'b20');
    expect(t.takeException(), isNull);
  });

  testWidgets('页面不立刻回传选中时，书架也不会自己弹回去', (t) async {
    // The books page stores the selection in a controller that doesn't notify,
    // so the shelf widget still holds the old id for a while: scrolling must
    // still stick, not slide back to the record the page last saw.
    await _openShelf(t, 20, sync: false);
    await _notch(t, notches: 2);
    await t.pumpAndSettle();
    expect(_state(t).selected, ['b1', 'b2']);
    expect(_centered(t, 20), 'b2');
  });

  testWidgets('页面换了排序后，书架滑到同一本的新位置', (t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final app = AppState();
    addTearDown(app.dispose);
    final ids = [for (var i = 0; i < 20; i++) 'b$i'];
    await t.pumpWidget(appFor(app, child: _ShelfApp(ids: ids)));
    await t.pumpAndSettle();
    expect(_centered(t, 20), 'b0');

    // The page sorts the other way round; the selected record is now last, so
    // the shelf has to slide over to where the page says it is.
    await t.pumpWidget(
      appFor(app, child: _ShelfApp(ids: ids.reversed.toList())),
    );
    await t.pumpAndSettle();
    expect(_centered(t, 20), 'b0');
    expect(t.takeException(), isNull);
  });

  testWidgets('到头了再滚不会翻出书架', (t) async {
    await _openShelf(t, 3);
    await _notch(t, notches: 6);
    await t.pumpAndSettle();
    expect(_centered(t, 3), 'b2');
    expect(_state(t).selected.last, 'b2');

    await _notch(t, notches: 6, dy: -53);
    await t.pumpAndSettle();
    expect(_centered(t, 3), 'b0');
    expect(t.takeException(), isNull);
  });
}
