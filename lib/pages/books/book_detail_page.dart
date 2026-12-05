// One book: cover, listening progress, continue or play from the start, chapters and files.
//
// Chapters are offsets inside the book's audio files, so tapping one plays that file from
// that offset (see BooksController.playChapter).

import 'package:flutter/widgets.dart';

import '../../books/books_controller.dart';
import '../../books/models.dart';
import '../../l10n/l10n.dart';
import '../../state.dart';
import '../../theme.dart';
import '../../ui.dart';
import '../remote.dart' show Notice;
import 'shared.dart';

class BookDetailPage extends StatelessWidget {
  const BookDetailPage({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context) {
    final c = BooksController.instance;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final app = context.appRead;
        final l = context.l10n;
        final book = c.book(id);
        if (book == null) {
          return _Scroll(
            children: [
              BackBtn(onTap: app.back),
              Notice(l.booksNotFound),
            ],
          );
        }
        return _Scroll(
          children: [
            BackBtn(onTap: app.back),
            const SizedBox(height: 36),
            _Head(book: book),
            const SizedBox(height: 36),
            // The files and chapters come from the single-item request, which the shelf
            // fills in for every book in the background.
            if (!book.detailLoaded)
              tx(l.stateLoadingShort, 13, w: w600, c: P.faint)
            else ...[
              _heading(l.booksChapters),
              if (book.chapters.isEmpty)
                tx(l.booksNoChapters, 14, w: w500, c: P.faint)
              else
                for (final (i, ch) in book.chapters.indexed)
                  _Row(
                    n: i + 1,
                    title: ch.title,
                    trailing: bookClock(ch.start),
                    onTap: () => c.playChapter(book, ch),
                  ),
              const SizedBox(height: 28),
              _heading(l.booksFiles),
              for (final (i, t) in book.tracks.indexed)
                _Row(
                  n: i + 1,
                  title: t.title,
                  trailing: bookClock(t.duration),
                  onTap: () => c.play(book, trackIndex: i),
                ),
            ],
          ],
        );
      },
    );
  }
}

class _Scroll extends StatelessWidget {
  const _Scroll({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ScrollEdgeFade(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(40, 20, 40, 140),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    ),
  );
}

Widget _heading(String s) => Padding(
  padding: const EdgeInsets.only(bottom: 10),
  child: tx(s, 20, w: w700, f: F.semi),
);

class _Head extends StatelessWidget {
  const _Head({required this.book});
  final AbsBook book;

  @override
  Widget build(BuildContext context) {
    final c = BooksController.instance;
    final l = context.l10n;
    final joiner = listJoiner(Localizations.localeOf(context));
    final more = [
      if (book.narrator.isNotEmpty) book.narrator,
      if (book.series.isNotEmpty) book.series,
    ].join(joiner);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 240,
          height: 240,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(child: BookCover(book: book, size: 240)),
              if (book.transcript == TranscriptState.done)
                const Positioned(
                  right: 12,
                  bottom: 12,
                  child: TranscribedMark(size: 32),
                ),
            ],
          ),
        ),
        const SizedBox(width: 32),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              tx(book.title, 30, w: w900, f: F.wide, lines: 3, h: 1.15),
              if (book.author.isNotEmpty) ...[
                const SizedBox(height: 8),
                tx(book.author, 15, w: w600, c: P.muted, lines: 2),
              ],
              if (more.isNotEmpty) ...[
                const SizedBox(height: 3),
                tx(more, 13, w: w500, c: P.faint, lines: 2),
              ],
              const SizedBox(height: 14),
              tx(
                l.booksProgress(
                  bookClock(book.listened),
                  bookClock(book.duration),
                ),
                13,
                w: w600,
                c: P.faint,
                tnum: true,
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: 320,
                child: BookProgressBar(percent: book.percent),
              ),
              const SizedBox(height: 20),
              // Wrapped so long labels (German, Russian) go to a second line.
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (book.hasProgress) ...[
                    Btn(
                      label: l.booksContinue,
                      icon: 'play',
                      kind: BtnKind.primary,
                      size: BtnSize.l,
                      onTap: () => c.resume(book),
                    ),
                    Btn(
                      label: l.booksPlayFromStart,
                      icon: 'play',
                      size: BtnSize.l,
                      onTap: () => c.play(book),
                    ),
                  ] else
                    Btn(
                      label: l.booksPlayFromStart,
                      icon: 'play',
                      kind: BtnKind.primary,
                      size: BtnSize.l,
                      onTap: () => c.play(book),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              transcriptBadge(context, book.transcript, showUnknown: true),
            ],
          ),
        ),
      ],
    );
  }
}

/// One chapter or one file: number, title, and where it starts or how long it is.
class _Row extends StatelessWidget {
  const _Row({
    required this.n,
    required this.title,
    required this.trailing,
    required this.onTap,
  });

  final int n;
  final String title, trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tap(
    onTap: onTap,
    builder: (_, h, _) => AnimatedContainer(
      duration: fast,
      height: 44,
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: squircle(
        10,
        color: h ? (P.dark ? wa(0.05) : ba(0.03)) : const Color(0x00000000),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 28,
            child: tx('$n', 13, w: w600, c: P.faint, tnum: true),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: tx(title, 14, w: w600, c: h ? accent : P.ink),
          ),
          const SizedBox(width: 12),
          tx(trailing, 13, w: w600, c: P.faint, tnum: true),
        ],
      ),
    ),
  );
}
