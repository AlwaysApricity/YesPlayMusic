// Small pieces shared by the Books pages: error text, durations and the transcript badge.

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../books/abs_client.dart';
import '../../books/covers.dart';
import '../../books/models.dart';
import '../../l10n/l10n.dart';
import '../../theme.dart';
import '../../ui.dart';
import '../remote.dart' show Art;

/// Why an Audiobookshelf request failed, followed by the server's own words when it sent any.
String absErrorText(AbsException e) {
  final base = switch (e.kind) {
    AbsErrorKind.network => L.booksErrNetwork,
    AbsErrorKind.unauthorized => L.booksErrUnauthorized,
    AbsErrorKind.notFound => L.booksErrNotFound,
    AbsErrorKind.server => L.booksErrServer,
    AbsErrorKind.badResponse => L.booksErrBadResponse,
  };
  final detail = e.detail.trim();
  return detail.isEmpty ? base : '$base · $detail';
}

/// A position or a length in seconds: `h:mm:ss` from an hour on, otherwise `m:ss`.
String bookClock(double seconds) {
  final s = seconds.isFinite ? seconds.round().clamp(0, 359999) : 0;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}

/// The transcript state of a book as a badge; [showUnknown] also labels a state that
/// isn't known yet (the files of the book haven't been fetched).
Widget transcriptBadge(
  BuildContext context,
  TranscriptState state, {
  bool showUnknown = false,
}) {
  final l = context.l10n;
  return switch (state) {
    TranscriptState.done => UiBadge(l.booksStateDone, accented: true),
    TranscriptState.partial => UiBadge(l.booksStatePartial),
    TranscriptState.none => UiBadge(l.booksStateNone),
    TranscriptState.unknown =>
      showUnknown ? UiBadge(l.booksStateUnknown) : const SizedBox.shrink(),
  };
}

/// A book's own artwork, or one of the abstract covers when the server has none.
class BookCover extends StatelessWidget {
  const BookCover({super.key, required this.book, required this.size});

  final AbsBook book;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (book.coverUrl.isNotEmpty) return Art(book.coverUrl, size: size);
    return ClipRSuperellipse(
      borderRadius: BorderRadius.circular(size * 0.06 + 4),
      child: Image.asset(
        bookCoverAsset(book.id),
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}

/// The check shown in the corner of the cover of a transcribed book.
///
/// A white chip with a dark glyph so it stays readable on any artwork.
class TranscribedMark extends StatelessWidget {
  const TranscribedMark({super.key, this.size = 26});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.16),
      decoration: BoxDecoration(
        color: white,
        shape: BoxShape.circle,
        border: Border.all(color: ba(0.08)),
        boxShadow: [
          BoxShadow(color: ba(0.24), blurRadius: 6, offset: const Offset(0, 1)),
        ],
      ),
      child: SvgPicture.asset(
        'assets/books/transcribed.svg',
        colorFilter: const ColorFilter.mode(darkInk, BlendMode.srcIn),
      ),
    );
  }
}

/// How much of a book has been listened to, as a thin bar.
class BookProgressBar extends StatelessWidget {
  const BookProgressBar({super.key, required this.percent});

  /// 0..1.
  final double percent;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 4,
    child: Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(decoration: squircle(2, color: P.raised)),
        ),
        if (percent > 0)
          Positioned.fill(
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: percent.clamp(0.0, 1.0),
              child: DecoratedBox(decoration: squircle(2, color: accent)),
            ),
          ),
      ],
    ),
  );
}
