// The record shelf shared by the music library and the books page:
// spines laid out left to right, the centered one pulled out into a card,
// with a timeline of ticks below. Dragging, the wheel, a trackpad, the arrow
// keys and the timeline all move the shelf; whatever the input, it follows
// with one smooth motion and comes to rest on a record.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../cover_color.dart';
import '../l10n/l10n.dart';
import '../theme.dart';
import '../ui.dart';

/// One item on the shelf: what its spine and its pulled-out card show.
class SpineItem {
  const SpineItem({
    required this.id,
    required this.title,
    required this.spine,
    this.subtitle = '',
    this.cover = '',
    this.detail = '',
    this.progress,
    this.badge,
    this.onPlay,
    this.onMenu,
  });

  final String id, title, subtitle, cover;

  /// Spine width in design pixels.
  final double spine;

  /// A second line under the title on the card (release year, duration…).
  final String detail;

  /// 0..1; draws a thin bar beside the card's play button when set.
  final double? progress;

  /// Drawn at the bottom right of the card's cover.
  final Widget? badge;

  /// The card's play button; no button when null.
  final VoidCallback? onPlay;

  /// Right-click on the item and the card's "more" button.
  final void Function(BuildContext context, Offset origin)? onMenu;
}

class SpineShelf extends StatefulWidget {
  const SpineShelf({
    super.key,
    required this.items,
    required this.selectedId,
    required this.onSelect,
    required this.onOpen,
    required this.timeline,
  });

  final List<SpineItem> items;

  /// The item that is currently pulled out.
  final String selectedId;

  /// The centered item changed (drag, wheel, arrows, timeline).
  final ValueChanged<String> onSelect;

  /// The card of the centered item was clicked.
  final ValueChanged<String> onOpen;

  /// The ticks under the shelf, given the items in shelf order, the selected index
  /// and the callback that moves the shelf to an index.
  final Widget Function(
    List<SpineItem> items,
    int selected,
    ValueChanged<int> onPick,
  )
  timeline;

  @override
  State<SpineShelf> createState() => _SpineShelfState();
}

class _SpineShelfState extends State<SpineShelf> with TickerProviderStateMixin {
  final _focus = FocusNode();

  /// The whole shelf is driven by one continuous position [_pos], the selected
  /// index and possibly fractional: a record's place and how far it is pulled
  /// out are functions of it, so dragging, gliding and resting never disagree.
  final _pos = ValueNotifier<double>(0);

  /// Where [_pos] is heading, in the same units; it equals [_pos] at rest.
  double _target = 0;

  /// The record the shelf rests on: what the timeline points at and what is
  /// reported through [SpineShelf.onSelect].
  int _index = -1;

  /// The record last reported through [SpineShelf.onSelect], so a spun wheel
  /// tells the page only about the records it actually passes.
  String? _reported;

  /// Moves [_pos] toward [_target] as one continuous motion. Wheel notches, the
  /// arrows and the timeline only set a target: the motion is never restarted
  /// per event, so a fast wheel glides with the input instead of lagging behind.
  late final Ticker _glide = createTicker(_onGlideFrame);
  Duration _lastFrame = Duration.zero;
  double _glideSpeed = _maxSpeed;
  double _glidePull = _pull;

  /// Top speed toward the target, in records per second, and how hard the shelf
  /// pulls (1/s). A long jump raises the top speed, so it still lands in about a
  /// third of a second instead of crawling through every record in between.
  static const _maxSpeed = 50.0;
  static const _pull = 20.0;

  /// While a pointer drag is down: the position it started from; null otherwise.
  double? _drag;

  /// A trackpad (or a high-resolution wheel) streams many small deltas: the
  /// shelf follows the fingers and settles shortly after the stream stops.
  Timer? _settle;
  bool _following = false;
  double _velocity = 0; // records per second, smoothed over the last events
  Duration _lastInput = Duration.zero;

  /// Width prefix sums: where a record sits is then two lookups instead of a
  /// sum over every spine before it. With a few thousand books that sum on each
  /// frame is what makes dragging and scrolling stutter.
  List<double> _prefix = const [];
  double _prefixWidth = -1;

  /// Only the records built on the first frame play the entrance rise. Records
  /// built later while swiping in from the sides must appear directly, or the
  /// edges of the shelf would keep fading in during every drag.
  bool _firstFrame = true;

  /// Design size: shelf + timeline in a 760-high area (1440×900 window).
  static const _designH = 760.0;

  /// How far to drag (design pixels) per record, same as Coverflow.
  static const _dragPx = 115.0;

  /// One raw wheel notch (the platform's `WHEEL_DELTA`). Flutter turns a notch
  /// into about 53 logical pixels, so an ordinary event steps exactly one
  /// record and only an event carrying several notches at once steps more.
  static const _notchPx = 120.0;

  /// Gap between records, and how far past the viewport a record is built for
  /// its shadow and the fade at the edge (design pixels).
  static const _gap = 4.0, _overscan = 320.0;

  /// How long a stream of fine scroll events stops before the shelf settles.
  static const _settleDelay = Duration(milliseconds: 110);

  int get _count => widget.items.length;

  int get _selectedIndex {
    final i = widget.items.indexWhere((it) => it.id == widget.selectedId);
    return i < 0 ? 0 : i;
  }

  /// Keeps a rubber band of a third of a record past both ends.
  double _clamp(double pos) =>
      pos.clamp(-0.35, math.max(0.0, _count - 1 + 0.35)).toDouble();

  /// Reports the selection once: a spun wheel passes many records, but the page
  /// only needs to hear about a change.
  void _report(String id) {
    if (_reported == id) return;
    _reported = id;
    widget.onSelect(id);
  }

  /// Stops whatever is moving and forgets its velocity: the start of any input
  /// that moves the shelf directly.
  void _stop() {
    _settle?.cancel();
    _settle = null;
    if (_glide.isActive) {
      _glide.stop();
      _lastFrame = Duration.zero;
    }
    _velocity = 0;
  }

  void _startGlide() {
    if (_glide.isActive) return;
    _lastFrame = Duration.zero;
    _glide.start();
  }

  /// Eases the shelf to record [i]. It does not rebuild on its own — the
  /// position listener repaints, and only a record change needs a rebuild — so
  /// [didUpdateWidget] may call it when the page changed the selection.
  void _easeTo(int i, {bool report = true}) {
    final list = widget.items;
    if (list.isEmpty) return;
    final next = i.clamp(0, list.length - 1).toInt();
    _index = next;
    _target = next.toDouble();
    _following = false;
    final dist = (_target - _pos.value).abs();
    _glideSpeed = math.max(_maxSpeed, dist * 2.5);
    _glidePull = _pull;
    if (dist > 0.0001) _startGlide();
    if (report) _report(list[next].id);
  }

  /// One frame of the glide: pull toward the target, capped in speed, and stop
  /// exactly on it so the resting card is never left a fraction of a record off.
  void _onGlideFrame(Duration elapsed) {
    final dt = _lastFrame == Duration.zero
        ? 1 / 60
        : (elapsed - _lastFrame).inMicroseconds / 1e6;
    _lastFrame = elapsed;
    final diff = _target - _pos.value;
    final step =
        (diff * _glidePull).clamp(-_glideSpeed, _glideSpeed).toDouble() *
        dt.clamp(0.0, 0.05).toDouble();
    var next = _pos.value + step;
    // Land exactly, and never pass the target: a card that overshoots and comes
    // back would read as a stutter. The last few thousandths of a record are
    // snapped too (invisible: a fraction of a pixel), so the ticker cannot end
    // up chasing a difference too small to move.
    if (diff == 0 ||
        (next - _target).sign == diff.sign ||
        (next - _target).abs() < 0.004) {
      next = _target;
    }
    _pos.value = next;
    if (next == _target) {
      _glide.stop();
      _lastFrame = Duration.zero;
      // At rest again: hovering can lift a spine.
      if (mounted) setState(() {});
    }
  }

  /// One wheel notch, or a burst of them: step the resting record and glide, so
  /// however fast the wheel is spun the shelf keeps up and stays smooth.
  void _step(int steps) {
    if (_count == 0 || steps == 0) return;
    _stop();
    _easeTo((_following ? _pos.value.round() : _index) + steps);
    setState(() {});
  }

  /// A record picked on the timeline.
  void _pick(int i) {
    if (_count == 0) return;
    _stop();
    _easeTo(i);
    setState(() {});
  }

  /// Moves the shelf with the fingers by [records] (positive advances), as a
  /// stream of scroll events does.
  void _follow(double records, Duration time) {
    if (_count == 0 || records == 0) return;
    _settle?.cancel();
    _settle = null;
    if (_glide.isActive) {
      _glide.stop();
      _lastFrame = Duration.zero;
    }
    _velocity = _velocityAt(time, records);
    _following = true;
    _target = _clamp(_pos.value + records);
    _pos.value = _target;
    _settle = Timer(_settleDelay, () {
      _settle = null;
      if (mounted) _settleOnNearest();
    });
  }

  /// Speed of the current stream, smoothed so one jittery event does not decide
  /// where a flick lands.
  double _velocityAt(Duration time, double records) {
    final dt = (time - _lastInput).inMicroseconds / 1e6;
    _lastInput = time;
    if (dt <= 0 || dt > 0.12) {
      _velocity = 0;
      return 0;
    }
    return _velocity = _velocity * 0.55 + records / dt * 0.45;
  }

  /// Ends a finger-driven move: a real flick carries a little further, then the
  /// shelf rests on the nearest record.
  void _settleOnNearest({double velocity = 0}) {
    if (_count == 0) return;
    _settle?.cancel();
    _settle = null;
    final v = velocity != 0 ? velocity : _velocity;
    // Slow movements stop where the fingers stopped; only a flick coasts.
    final kick = v.abs() < 3 ? 0.0 : (v * 0.07).clamp(-2.0, 2.0).toDouble();
    _velocity = 0;
    _following = false;
    _drag = null;
    _easeTo((_pos.value + kick).round());
    setState(() {});
  }

  /// One scroll event: a mouse wheel is notchy, a trackpad is a stream of pixels.
  void _onSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || _count == 0) return;
    final d = e.scrollDelta.dx.abs() > e.scrollDelta.dy.abs()
        ? e.scrollDelta.dx
        : e.scrollDelta.dy;
    if (d.abs() < 2) return;
    // A mouse wheel reports notches: one notch moves exactly one record, which
    // is what makes it feel like scrolling a list. A trackpad reports pixels:
    // the shelf follows the fingers and snaps when they stop.
    if (e.kind != PointerDeviceKind.trackpad) {
      final steps = math.max(1, (d.abs() / _notchPx).round());
      _step(d.sign > 0 ? steps : -steps);
      return;
    }
    _follow(d / _dragPx, e.timeStamp);
  }

  void _onDragStart(DragStartDetails d) {
    if (_count == 0) return;
    _stop();
    _drag = _pos.value;
    _following = true;
    setState(() {});
  }

  void _onDragUpdate(DragUpdateDetails d) {
    if (_drag == null) return;
    // Drag left to reach the next record.
    _target = _clamp(_pos.value - d.delta.dx / _dragPx);
    _pos.value = _target;
  }

  void _onDragEnd(DragEndDetails d) {
    if (_drag == null) return;
    // Carry the release velocity, like a flick on a trackpad.
    _settleOnNearest(velocity: -d.velocity.pixelsPerSecond.dx / _dragPx);
  }

  void _onDragCancel() {
    if (_drag == null) return;
    _settleOnNearest();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _firstFrame = false);
  }

  @override
  void didUpdateWidget(SpineShelf old) {
    super.didUpdateWidget(old);
    // Order, count and spine widths can all change (another sort, a filter,
    // details arriving): the prefix sums must be rebuilt before the next frame.
    _prefixWidth = -1;
    if (widget.items.isEmpty) return;
    final want = _selectedIndex;
    if (want != _index && !_following && _drag == null) {
      // The page picked another record: a menu, a sort, a filter, another view.
      // A page that only rebuilds (details arriving, say) reports back what the
      // shelf last told it, so this can never fight the shelf's own scrolling.
      _easeTo(want, report: false);
    }
    if (widget.selectedId != old.selectedId) _reported = widget.selectedId;
  }

  @override
  void dispose() {
    _settle?.cancel();
    _glide
      ..stop()
      ..dispose();
    _pos.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.items;
    if (list.isEmpty) return const SizedBox();
    final sel = _selectedIndex;
    if (_index < 0) {
      // First display: stop right at the selected record. Selection changes
      // after that come through [didUpdateWidget], or from the shelf itself.
      _index = sel;
      _target = sel.toDouble();
      _pos.value = sel.toDouble();
      _reported = list[sel].id;
    }
    final timeline = widget.timeline(list, math.max(0, _index), _pick);
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        if (e.logicalKey == LogicalKeyboardKey.arrowRight) {
          _step(1);
          return KeyEventResult.handled;
        }
        if (e.logicalKey == LogicalKeyboardKey.arrowLeft) {
          _step(-1);
          return KeyEventResult.handled;
        }
        if (e.logicalKey == LogicalKeyboardKey.enter && _index >= 0) {
          widget.onOpen(list[_index.clamp(0, list.length - 1).toInt()].id);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      // The whole block scales with window height, with width converted proportionally, so proportions stay the same at any window size
      child: LayoutBuilder(
        builder: (context, box) {
          final s = (box.maxHeight / _designH).clamp(0.55, 2.0);
          return FittedBox(
            fit: BoxFit.contain,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: box.maxWidth / s,
              height: box.maxHeight / s,
              child: Column(
                children: [
                  const SizedBox(height: 4),
                  SizedBox(
                    height: 548,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragStart: _onDragStart,
                      onHorizontalDragUpdate: _onDragUpdate,
                      onHorizontalDragEnd: _onDragEnd,
                      onHorizontalDragCancel: _onDragCancel,
                      child: Listener(
                        onPointerSignal: _onSignal,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: LayoutBuilder(
                                builder: (context, shelf) =>
                                    ValueListenableBuilder<double>(
                                      valueListenable: _pos,
                                      builder: (_, pos, _) => _shelfItems(
                                        list,
                                        pos,
                                        shelf.maxWidth,
                                        !_glide.isActive &&
                                            !_following &&
                                            _drag == null,
                                        sel,
                                      ),
                                    ),
                              ),
                            ),
                            // Fade out on both edges
                            for (final left in [true, false])
                              Positioned(
                                left: left ? 0 : null,
                                right: left ? null : 0,
                                top: 0,
                                bottom: 0,
                                width: 120,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: left
                                            ? Alignment.centerRight
                                            : Alignment.centerLeft,
                                        end: left
                                            ? Alignment.centerLeft
                                            : Alignment.centerRight,
                                        colors: [
                                          P.ground.withValues(alpha: 0),
                                          P.ground,
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // 12 from the shelf bottom to the timeline top (final · Library · Albums v16)
                  const SizedBox(height: 12),
                  timeline,
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// Width prefix sums for [viewW]: `_prefix[i]` is where record [i] starts with
  /// every record closed. Built once per item list and window width, so placing
  /// the shelf costs nothing per frame even with thousands of books.
  List<double> _prefixFor(double viewW) {
    final n = widget.items.length;
    if (_prefixWidth == viewW && _prefix.length == n + 1) return _prefix;
    final prefix = List<double>.filled(n + 1, 0);
    var x = 0.0;
    for (var i = 0; i < n; i++) {
      prefix[i] = x;
      x += _openWidth(widget.items[i], 0, viewW) + _gap;
    }
    prefix[n] = x;
    _prefixWidth = viewW;
    return _prefix = prefix;
  }

  /// Positions the records near [pos] and builds only those: with many books,
  /// laying out every spine on each frame is what makes dragging stutter.
  Widget _shelfItems(
    List<SpineItem> list,
    double pos,
    double viewW,
    bool still,
    int sel,
  ) {
    final n = list.length;
    final prefix = _prefixFor(viewW);
    final lo = n > 1 ? pos.floor().clamp(0, n - 2).toInt() : 0;
    // The slot the position is in is what sits at the center; only the two
    // slots around it are pulled out, so only their widths depend on the
    // position, and the other positions come straight from the prefix sums.
    final wLo = _openWidth(list[lo], _shelfOpen(lo, pos), viewW);
    var anchor = prefix[lo] + wLo / 2;
    if (n == 1) {
      anchor += pos * 48;
    } else {
      final wNext = _openWidth(list[lo + 1], _shelfOpen(lo + 1, pos), viewW);
      final cNext = prefix[lo] + wLo + _gap + wNext / 2;
      anchor += (cNext - anchor) * (pos - lo);
    }
    final shift = viewW / 2 - anchor;

    // Start just left of the visible edge (walking the prefix sums, not the
    // records), then place only what can be seen.
    var first = lo;
    while (first > 0 && shift + prefix[first] > -_overscan) {
      first--;
    }
    final children = <Widget>[];
    var left = shift + prefix[first];
    for (var i = first; i < n; i++) {
      if (left > viewW + _overscan) break;
      final item = list[i];
      final o = _shelfOpen(i, pos);
      final w = _openWidth(item, o, viewW);
      if (left + w >= -_overscan) {
        final hgt = 512 + 36 * o;
        children.add(
          Positioned(
            // Keep the element for a record when the built window shifts, or
            // every visible spine would be rebuilt on each drag frame.
            key: ValueKey(item.id),
            left: left,
            top: 548 - hgt,
            width: w,
            height: hgt,
            child: _ShelfEntrance(
              animate: _firstFrame,
              delay: math.min((i - sel).abs() * 25, 400),
              child: _ShelfItem(
                item: item,
                open: o,
                still: still,
                onTap: () => i == _index ? widget.onOpen(item.id) : _pick(i),
              ),
            ),
          ),
        );
      }
      left += w + _gap;
    }
    return ClipRect(
      child: Stack(clipBehavior: Clip.hardEdge, children: children),
    );
  }

  /// Width of one record including its side margin, for the layout above.
  double _openWidth(SpineItem item, double open, double viewW) {
    final w = item.spine + (420 - item.spine) * open;
    return math.min(math.max(w, 1) + 16 * open, viewW);
  }
}

/// How far record [i] is pulled out at continuous position [pos]: 1 at the center, back to a spine one slot away.
/// Like the front cover in Coverflow turning to the side, it depends only on the distance from the current position.
double _shelfOpen(int i, double pos) => (1 - (i - pos).abs()).clamp(0.0, 1.0);

/// Plays the shelf's entrance rise once per record; records built later while
/// the visible window shifts appear directly instead of fading in again.
class _ShelfEntrance extends StatefulWidget {
  const _ShelfEntrance({
    required this.animate,
    required this.delay,
    required this.child,
  });
  final bool animate;
  final int delay;
  final Widget child;

  @override
  State<_ShelfEntrance> createState() => _ShelfEntranceState();
}

class _ShelfEntranceState extends State<_ShelfEntrance> {
  late final bool _animate = widget.animate;

  @override
  Widget build(BuildContext context) => _animate
      ? FadeIn(delay: widget.delay, dy: 24, child: widget.child)
      : widget.child;
}

class _ShelfItem extends StatelessWidget {
  const _ShelfItem({
    required this.item,
    required this.open,
    required this.still,
    required this.onTap,
  });
  final SpineItem item;

  /// How far it's pulled out, 0–1, computed directly from the shelf's continuous position (see [_shelfOpen]).
  final double open;

  /// The shelf is at rest; only at rest does hovering lift the spine.
  final bool still;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: CoverColors.instance,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final al = item;
    // Spines and cards use colors extracted from the cover
    final pal = al.cover.isEmpty
        ? CoverPalette.fallback
        : (CoverColors.instance.peek(al.cover) ?? CoverPalette.fallback);
    final bg = pal.card;
    final fg = pal.onCard;
    return Tap(
      onTap: onTap,
      onMenu: item.onMenu == null ? null : (p) => item.onMenu!(context, p),
      builder: (_, h, _) => Builder(
        builder: (context) {
          final o = open;
          final w = al.spine + (420 - al.spine) * o;
          final hgt = 512 + 36 * o;
          return AnimatedSlide(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            offset: Offset(0, h && still && o == 0 ? -10 / hgt : 0),
            child: Container(
              width: math.max(w, 1),
              height: hgt,
              margin: EdgeInsets.symmetric(horizontal: 8 * o),
              decoration: squircle(
                8 + 10 * o,
                color: bg,
                shadows: o > 0.01
                    ? [
                        BoxShadow(
                          color: ba(0.67 * o),
                          blurRadius: 48,
                          offset: Offset(0, 24 * o),
                          spreadRadius: -8,
                        ),
                      ]
                    : null,
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  // Spine
                  if (o < 0.6)
                    Positioned.fill(
                      child: Opacity(
                        opacity: (1 - o / 0.6).clamp(0.0, 1.0),
                        child: OverflowBox(
                          alignment: Alignment.topLeft,
                          maxWidth: al.spine,
                          minWidth: al.spine,
                          child: Stack(
                            children: [
                              Positioned(
                                top: 18,
                                left: 0,
                                right: 0,
                                height: hgt - al.spine - 30,
                                child: RotatedBox(
                                  quarterTurns: 1,
                                  // Align loosens the cross-axis constraint so text centers within the spine width
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.baseline,
                                      textBaseline: TextBaseline.alphabetic,
                                      children: [
                                        Flexible(
                                          flex: 2,
                                          child: tx(
                                            al.title,
                                            15,
                                            w: w800,
                                            f: F.semi,
                                            c: fg,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Flexible(
                                          child: tx(
                                            al.subtitle,
                                            11,
                                            w: w600,
                                            c: fg.withValues(alpha: 0.7),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                left: 6,
                                bottom: 6,
                                child: Cover(
                                  al.cover,
                                  w: al.spine - 12,
                                  h: al.spine - 12,
                                  r: 4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  // The pulled-out card
                  if (o > 0.4)
                    Positioned(
                      left: 20,
                      top: 20,
                      child: Opacity(
                        opacity: ((o - 0.4) / 0.6).clamp(0.0, 1.0),
                        // Constrain width only: fallback fonts for CJK titles have taller line heights, so a fixed height would overflow
                        child: SizedBox(
                          width: 380,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 380,
                                height: 380,
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    Cover(al.cover, w: 380, h: 380, r: 10),
                                    if (item.badge != null)
                                      Positioned(
                                        right: 12,
                                        bottom: 12,
                                        child: item.badge!,
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),
                              tx(al.title, 30, w: w900, f: F.wide, c: fg),
                              const SizedBox(height: 6),
                              Padding(
                                padding: const EdgeInsets.only(left: 2),
                                // Leave a gap between artist and release year, with the year a bit fainter
                                child: Row(
                                  children: [
                                    Flexible(
                                      child: tx(
                                        al.subtitle,
                                        13,
                                        w: w600,
                                        c: fg.withValues(alpha: 0.75),
                                      ),
                                    ),
                                    if (al.detail.isNotEmpty) ...[
                                      const SizedBox(width: 12),
                                      tx(
                                        al.detail,
                                        13,
                                        w: w600,
                                        c: fg.withValues(alpha: 0.5),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  if (item.onPlay != null)
                                    Tap(
                                      tip: context.l10n.actionPlay,
                                      onTap: item.onPlay,
                                      builder: (_, h, p) => PressScale(
                                        pressed: p,
                                        hover: h,
                                        up: 1.06,
                                        child: Container(
                                          width: 56,
                                          height: 56,
                                          decoration: const BoxDecoration(
                                            color: white,
                                            shape: BoxShape.circle,
                                          ),
                                          alignment: Alignment.center,
                                          // The icon's triangle is already placed at its visual center; no extra shift right
                                          child: const Ico(
                                            'play',
                                            size: 24,
                                            color: darkInk,
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (item.progress != null) ...[
                                    if (item.onPlay != null)
                                      const SizedBox(width: 12),
                                    Expanded(
                                      child: _ProgressBar(
                                        value: item.progress!,
                                        color: fg,
                                      ),
                                    ),
                                  ],
                                  if (item.onMenu != null) ...[
                                    if (item.onPlay != null ||
                                        item.progress != null)
                                      const SizedBox(width: 12),
                                    Builder(
                                      builder: (ctx) => IconBtn(
                                        'more',
                                        size: BtnSize.m,
                                        onCover: true,
                                        onLightCover: pal.darkText,
                                        tip: context.l10n.actionMore,
                                        onTap: () {
                                          final box =
                                              ctx.findRenderObject()
                                                  as RenderBox;
                                          item.onMenu!(
                                            ctx,
                                            box.localToGlobal(
                                              Offset(0, box.size.height + 6),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// A thin bar under the card's title row: how much of the item has been read.
class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.value, required this.color});

  final double value;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 4,
    child: Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: squircle(2, color: color.withValues(alpha: 0.2)),
          ),
        ),
        if (value > 0)
          Positioned.fill(
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: value.clamp(0.0, 1.0),
              child: DecoratedBox(
                decoration: squircle(2, color: color.withValues(alpha: 0.9)),
              ),
            ),
          ),
      ],
    ),
  );
}

/// The "water column" ticks below the shelf:
/// the bulge follows only the current record; the column under the cursor becomes a
/// white 60% pointer, with its label above.
class SpineTimeline extends StatefulWidget {
  const SpineTimeline({
    super.key,
    required this.positions,
    required this.current,
    required this.onPick,
    required this.hoverLabel,
    this.from = 2019,
    this.to = 2026,
    this.marks,
  });
  final List<double> positions;

  /// Start and end of the ticks (years when sorted by release time, item index when sorted by title).
  final double from, to;
  final int current;
  final ValueChanged<int> onPick;

  /// Text above the pointer: arguments are the tick value at the cursor and the nearest record.
  final String Function(double pos, int nearest) hoverLabel;

  /// Tick labels at the bottom; labelled by year when empty.
  final List<TickMark>? marks;

  @override
  State<SpineTimeline> createState() => _SpineTimelineState();
}

class _SpineTimelineState extends State<SpineTimeline> {
  double? _hx;
  // Kept after leaving so the pointer is drawn in place while fading out
  double _lastHx = 0;

  int _nearest(double pos) {
    var best = 0;
    var bd = double.infinity;
    for (var i = 0; i < widget.positions.length; i++) {
      final dd = (widget.positions[i] - pos).abs();
      if (dd < bd) {
        bd = dd;
        best = i;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final from = widget.from, to = widget.to;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 40),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final span = (w - 3) / (to - from);
          final curX = (widget.positions[widget.current] - from) * span;
          // Snap the pointer to the nearest tick
          final n = ((w - 3) / TicksPainter.step).floor();
          final hi = (_lastHx / TicksPainter.step).round().clamp(0, n);
          final hpos = from + hi * TicksPainter.step / span;
          return MouseRegion(
            cursor: SystemMouseCursors.click,
            onHover: (e) => setState(() => _hx = _lastHx = e.localPosition.dx),
            onExit: (_) => setState(() => _hx = null),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) =>
                  widget.onPick(_nearest(from + d.localPosition.dx / span)),
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: curX),
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutCubic,
                builder: (_, cx, _) => TweenAnimationBuilder<double>(
                  tween: Tween(end: _hx != null ? 1 : 0),
                  duration: const Duration(milliseconds: 120),
                  curve: Curves.easeOut,
                  builder: (_, t, _) => CustomPaint(
                    size: Size(w, TicksPainter.height),
                    painter: TicksPainter(
                      curX: cx,
                      hover: hi,
                      hoverT: t,
                      hoverLabel: t > 0
                          ? widget.hoverLabel(hpos, _nearest(hpos))
                          : '',
                      from: from,
                      to: to,
                      marks: widget.marks,
                      ink: P.dark ? white : darkInk,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Tick labels: [pos] is in the same unit as the timeline's tick values.
/// When space is short, keep [strong] first, then by [level] from high to low, and by order within a level.
typedef TickMark = ({double pos, String text, bool strong, int level});

/// Horizontal ticks.
class TicksPainter extends CustomPainter {
  TicksPainter({
    required this.curX,
    required this.from,
    required this.to,
    required this.ink,
    this.hover = -1,
    this.hoverT = 0,
    this.hoverLabel = '',
    this.marks,
  });
  final double curX, from, to, hoverT;
  final int hover;
  final String hoverLabel;
  final List<TickMark>? marks;
  final Color ink;

  static const step = 11.5;

  /// Matches the final Shelf Timeline (relative to the column bottom [base]):
  /// hover text 0–12, triangle 12–18, a 6 gap, current column 24–44, tick labels from 54.
  static const label = 12.0, arrow = 6.0, gap = 6.0, column = 20.0;
  static const base = label + arrow + gap + column, height = base + 24;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final strong = Paint()..color = ink;
    // Snap the current position to the nearest tick; the white column, triangle and bulge all follow it
    final n = ((w - 3) / step).floor();
    final ci = (curX / step).round().clamp(0, n);
    final cx = ci * step;
    for (var i = 0; i <= n; i++) {
      final x = i * step;
      final d = x - curX;
      var h = 5 + 15 * math.exp(-(d * d) / (2 * 34 * 34));
      var a = 0.28;
      if (i == hover && i != ci) {
        h += (20 - h) * hoverT;
        a += (0.6 - a) * hoverT;
      }
      canvas.drawRSuperellipse(
        RSuperellipse.fromRectAndRadius(
          Rect.fromLTWH(x, base - (i == ci ? 20 : h), 3, i == ci ? 20 : h),
          const Radius.circular(1.5),
        ),
        i == ci ? strong : (Paint()..color = ink.withValues(alpha: a)),
      );
    }
    // Triangle 10×6, its tip [gap] above the top of the current column
    const triTip = base - column - gap;
    final tri = Path()
      ..moveTo(cx - 3.5, triTip - arrow)
      ..lineTo(cx + 6.5, triTip - arrow)
      ..lineTo(cx + 1.5, triTip)
      ..close();
    canvas.drawPath(tri, strong);
    // Time / item name above the pointer, on the line above the triangle
    if (hoverT > 0 && hover != ci && hoverLabel.isNotEmpty) {
      final tp = TextPainter(
        text: cjkSpan(
          hoverLabel,
          ts(
            11,
            w: w600,
            h: 12 / 11,
            c: ink.withValues(alpha: 0.9 * hoverT),
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: 240);
      final hx = hover * step + 1.5;
      final lx = (hx - tp.width / 2)
          .clamp(0.0, math.max(0.0, w - tp.width))
          .toDouble();
      tp.paint(canvas, Offset(lx, label - tp.height));
    }
    final ms =
        marks ??
        [
          for (var y = from.ceil(); y <= to; y++)
            (pos: y.toDouble(), text: '$y', strong: false, level: 0),
        ];
    // Lay out every label's position first, then place them by priority, skipping any that collide with ones already placed
    final laid = <(TickMark, TextPainter, double)>[];
    for (final (i, m) in ms.indexed) {
      final x = (m.pos - from) / (to - from) * (w - 3);
      final tp = TextPainter(
        text: cjkSpan(
          m.text,
          ts(
            11,
            w: m.strong ? w700 : w600,
            h: 12 / 11,
            c: ink.withValues(alpha: m.strong ? 1 : 0.4),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      var lx = x - tp.width / 2 + 1.5;
      if (marks == null && i == 0) lx = 0;
      if (marks == null && i == ms.length - 1) lx = w - tp.width;
      laid.add((m, tp, lx.clamp(0.0, math.max(0.0, w - tp.width)).toDouble()));
    }
    final order = [for (var i = 0; i < laid.length; i++) i]
      ..sort((a, b) {
        final x = laid[a].$1, y = laid[b].$1;
        if (x.strong != y.strong) return x.strong ? -1 : 1;
        if (x.level != y.level) return y.level - x.level;
        return a - b;
      });
    const minGap = 10.0;
    final placed = <(double, double)>[];
    for (final k in order) {
      final (_, tp, lx) = laid[k];
      final rx = lx + tp.width;
      if (placed.any((p) => lx < p.$2 + minGap && rx > p.$1 - minGap)) {
        continue;
      }
      placed.add((lx, rx));
      tp.paint(canvas, Offset(lx, base + 10));
    }
  }

  @override
  bool shouldRepaint(TicksPainter old) =>
      old.curX != curX ||
      old.hover != hover ||
      old.hoverT != hoverT ||
      old.hoverLabel != hoverLabel ||
      old.marks != marks ||
      old.ink != ink;
}
