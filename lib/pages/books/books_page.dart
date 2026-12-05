// The Books shelf: connect to an Audiobookshelf server, browse one library, open a book.
//
// Books are played through the app's player (see books/books_controller.dart), so this page
// only lists them; the player bar and Now Playing are the app's own.

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../books/books_controller.dart';
import '../../books/models.dart';
import '../../l10n/l10n.dart';
import '../../state.dart';
import '../../theme.dart';
import '../../ui.dart';
import '../common.dart';
import '../remote.dart' show Notice;
import 'shared.dart';

/// Height of the header (title and controls); the content starts below it.
const _headerH = 140.0;

/// Width of one book card, the same as the album cards on plugin pages.
const _cardW = 168.0;

/// Height of one grid cell: the cover, the title and the author.
const _cardH = 236.0;

class BooksPage extends StatelessWidget {
  const BooksPage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = BooksController.instance;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) =>
          c.connected ? const _ShelfView() : const _ConnectView(),
    );
  }
}

/// The shelf, with the page title and the filter controls above it.
class _ShelfView extends StatelessWidget {
  const _ShelfView();

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const Positioned.fill(top: _headerH, child: _Shelf()),
        Positioned(
          left: 38,
          top: 72,
          // Line height fixed to Archivo: CJK fallback fonts have different line heights,
          // so the title would jump when switching languages.
          child: CjkText(
            context.l10n.booksTitle,
            maxLines: 1,
            softWrap: false,
            style: ts(44, w: w800, f: F.wide),
            strutStyle: const StrutStyle(
              fontFamily: 'ArchivoWide',
              fontSize: 44,
              forceStrutHeight: true,
            ),
          ),
        ),
        const Positioned(right: 40, top: 84, child: _Controls()),
      ],
    );
  }
}

/// Filter tabs, refresh and disconnect, at the right end of the header.
class _Controls extends StatelessWidget {
  const _Controls();

  @override
  Widget build(BuildContext context) {
    final c = BooksController.instance;
    final l = context.l10n;
    final filters = BooksFilter.values;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextTabs(
          labels: [l.booksFilterAll, l.booksFilterTodo, l.booksFilterDone],
          selected: math.max(0, filters.indexOf(c.filter)),
          onChanged: (i) => c.setFilter(filters[i]),
        ),
        const SizedBox(width: 16),
        IconBtn(
          'refresh',
          size: BtnSize.m,
          tip: l.booksRefresh,
          onTap: c.loading ? null : () => c.refresh(),
        ),
        const SizedBox(width: 8),
        Btn(
          label: l.booksDisconnect,
          size: BtnSize.m,
          onTap: () => c.disconnect(),
        ),
      ],
    );
  }
}

// ───── Shelf ─────

class _Shelf extends StatelessWidget {
  const _Shelf();

  @override
  Widget build(BuildContext context) {
    final c = BooksController.instance;
    final l = context.l10n;
    final books = c.visibleBooks;
    if (books.isEmpty) {
      if (c.loading) return Notice(l.stateLoading);
      final failure = c.failure;
      if (failure != null) {
        return Notice(
          absErrorText(failure),
          action: l.actionRetry,
          onAction: () => c.refresh(),
        );
      }
      return Align(
        alignment: const Alignment(0, -0.3),
        child: EmptyMessage(
          title: c.books.isEmpty ? l.booksEmpty : l.booksFilterEmpty,
        ),
      );
    }
    return ScrollEdgeFade(
      child: CustomScrollView(
        slivers: [
          // A failure that didn't empty the shelf (a refresh that couldn't reach the server).
          if (c.failure != null)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(40, 4, 40, 8),
              sliver: SliverToBoxAdapter(
                child: Notice(
                  absErrorText(c.failure!),
                  action: l.actionRetry,
                  onAction: () => c.refresh(),
                ),
              ),
            ),
          if (c.libraries.length > 1)
            const SliverPadding(
              padding: EdgeInsets.fromLTRB(40, 4, 40, 20),
              sliver: SliverToBoxAdapter(child: _LibraryTags()),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(40, 4, 40, 140),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) {
                const gap = 24.0;
                final cols = math.max(
                  1,
                  ((constraints.crossAxisExtent + gap) / (_cardW + gap))
                      .floor(),
                );
                return SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisSpacing: gap,
                    crossAxisSpacing: gap,
                    mainAxisExtent: _cardH,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => Align(
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: _cardW,
                        child: _BookCard(book: books[i]),
                      ),
                    ),
                    childCount: books.length,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// One library per tag; the shelf shows the selected one.
class _LibraryTags extends StatelessWidget {
  const _LibraryTags();

  @override
  Widget build(BuildContext context) {
    final c = BooksController.instance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        tx(context.l10n.booksLibrary, 13, w: w700, c: P.faint),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final lib in c.libraries)
              UiTag(
                lib.name,
                selected: c.library?.id == lib.id,
                onTap: () => c.selectLibrary(lib.id),
              ),
          ],
        ),
      ],
    );
  }
}

class _BookCard extends StatelessWidget {
  const _BookCard({required this.book});
  final AbsBook book;

  @override
  Widget build(BuildContext context) {
    final app = context.appRead;
    return Tap(
      onTap: () => app.go('/books/${Uri.encodeComponent(book.id)}'),
      builder: (_, h, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedScale(
            duration: fast,
            scale: h ? 1.03 : 1,
            child: SizedBox(
              width: _cardW,
              height: _cardW,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: BookCover(book: book, size: _cardW),
                  ),
                  if (book.transcript == TranscriptState.done)
                    const Positioned(
                      right: 8,
                      bottom: 8,
                      child: TranscribedMark(),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                tx(
                  book.title,
                  14,
                  w: w700,
                  lines: 2,
                  h: 1.3,
                  c: h ? accent : P.ink,
                ),
                if (book.author.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  tx(book.author, 12, w: w500, c: P.muted),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ───── Connect ─────

/// Signed out: a calm, centered sign-in card — a small glyph, the title, the
/// server field, a segmented token/account switch and one primary button.
class _ConnectView extends StatefulWidget {
  const _ConnectView();

  @override
  State<_ConnectView> createState() => _ConnectViewState();
}

class _ConnectViewState extends State<_ConnectView> {
  final _server = TextEditingController();
  final _token = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _serverFocus = FocusNode();
  final _tokenFocus = FocusNode();
  final _usernameFocus = FocusNode();
  final _passwordFocus = FocusNode();

  /// Sign in with an API token (true) or with a user name and password (false).
  bool _useToken = true;

  @override
  void dispose() {
    _server.dispose();
    _token.dispose();
    _username.dispose();
    _password.dispose();
    _serverFocus.dispose();
    _tokenFocus.dispose();
    _usernameFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _connect() => BooksController.instance.connect(
    server: _server.text,
    token: _useToken ? _token.text : '',
    username: _useToken ? '' : _username.text,
    password: _useToken ? '' : _password.text,
  );

  @override
  Widget build(BuildContext context) {
    final c = BooksController.instance;
    final l = context.l10n;
    final failure = c.failure;
    return ScrollEdgeFade(
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          // 24 above and 140 below: the space the page leaves for the player bar
          padding: const EdgeInsets.fromLTRB(40, 24, 40, 140),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: math.max(0, box.maxHeight - 164),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(child: Ico('headphones', size: 30, color: P.muted)),
                    const SizedBox(height: 14),
                    tx(
                      l.booksConnectTitle,
                      22,
                      w: w700,
                      h: 1.25,
                      align: TextAlign.center,
                    ),
                    const SizedBox(height: 22),
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: squircle(
                        16,
                        color: P.dark ? const Color(0xFF1C1C1E) : white,
                        side: BorderSide(
                          color: P.dark
                              ? const Color(0xFF38383A)
                              : const Color(0xFFE5E5EA),
                        ),
                        shadows: P.dark
                            ? null
                            : [
                                BoxShadow(
                                  color: ba(0.04),
                                  blurRadius: 18,
                                  offset: const Offset(0, 8),
                                  spreadRadius: -6,
                                ),
                              ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _Field(
                            label: l.booksServer,
                            placeholder: l.booksServerHint,
                            controller: _server,
                            focusNode: _serverFocus,
                            onSubmitted: (_) =>
                                (_useToken ? _tokenFocus : _usernameFocus)
                                    .requestFocus(),
                          ),
                          const SizedBox(height: 18),
                          _Segmented(
                            labels: [l.booksUseToken, l.booksUseAccount],
                            selected: _useToken ? 0 : 1,
                            onChanged: (i) =>
                                setState(() => _useToken = i == 0),
                          ),
                          const SizedBox(height: 16),
                          if (_useToken)
                            _Field(
                              label: l.booksToken,
                              controller: _token,
                              focusNode: _tokenFocus,
                              obscure: true,
                              onSubmitted: (_) => _connect(),
                            )
                          else ...[
                            _Field(
                              label: l.booksUsername,
                              controller: _username,
                              focusNode: _usernameFocus,
                              onSubmitted: (_) => _passwordFocus.requestFocus(),
                            ),
                            const SizedBox(height: 14),
                            _Field(
                              label: l.booksPassword,
                              controller: _password,
                              focusNode: _passwordFocus,
                              obscure: true,
                              onSubmitted: (_) => _connect(),
                            ),
                          ],
                          if (failure != null) ...[
                            const SizedBox(height: 16),
                            _ErrorNote(text: absErrorText(failure)),
                          ],
                          const SizedBox(height: 20),
                          _ConnectButton(
                            label: c.connecting
                                ? l.booksConnecting
                                : l.booksConnect,
                            busy: c.connecting,
                            onTap: c.connecting ? null : _connect,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// macOS-style segmented control: a quiet track with a white thumb.
class _Segmented extends StatelessWidget {
  const _Segmented({
    required this.labels,
    required this.selected,
    required this.onChanged,
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final track = P.dark ? const Color(0xFF2C2C2E) : const Color(0xFFE9E9EB);
    final thumb = P.dark ? const Color(0xFF636366) : white;
    return Container(
      height: 32,
      padding: const EdgeInsets.all(2),
      decoration: squircle(9, color: track),
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth / labels.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                left: selected * width,
                top: 0,
                bottom: 0,
                width: width,
                child: DecoratedBox(
                  decoration: squircle(
                    7,
                    color: thumb,
                    shadows: P.dark
                        ? null
                        : [
                            BoxShadow(
                              color: ba(0.12),
                              blurRadius: 3,
                              offset: const Offset(0, 1),
                            ),
                          ],
                  ),
                ),
              ),
              Positioned.fill(
                child: Row(
                  children: [
                    for (var i = 0; i < labels.length; i++)
                      Expanded(
                        child: Tap(
                          onTap: () => onChanged(i),
                          builder: (_, h, _) => Center(
                            child: tx(
                              labels[i],
                              13,
                              w: w600,
                              c: selected == i
                                  ? P.ink
                                  : (h ? P.muted : P.faint),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The one primary action: a filled rounded rectangle, black on light, white on dark.
class _ConnectButton extends StatelessWidget {
  const _ConnectButton({
    required this.label,
    required this.busy,
    required this.onTap,
  });

  final String label;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bg = P.dark ? white : darkInk;
    final fg = P.dark ? darkInk : white;
    final active = !busy && onTap != null;
    return Tap(
      onTap: active ? onTap : null,
      cursor: active ? SystemMouseCursors.click : SystemMouseCursors.basic,
      builder: (_, h, p) => AnimatedContainer(
        duration: fast,
        height: 44,
        alignment: Alignment.center,
        decoration: squircle(
          10,
          color: active
              ? (p
                    ? bg.withValues(alpha: 0.8)
                    : (h ? bg.withValues(alpha: 0.9) : bg))
              : bg.withValues(alpha: 0.35),
        ),
        child: tx(label, 15, w: w600, c: fg),
      ),
    );
  }
}

/// A failed connection attempt, below the fields.
class _ErrorNote extends StatelessWidget {
  const _ErrorNote({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    const red = Color(0xFFE5484D);
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
      decoration: squircle(
        10,
        color: red.withValues(alpha: 0.08),
        side: BorderSide(color: red.withValues(alpha: 0.22)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Ico('warning', size: 15, color: red),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: tx(
              text,
              12,
              w: w500,
              c: P.dark ? const Color(0xFFFFA3A7) : const Color(0xFFB42318),
              h: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}

/// A labelled single-line input; the hairline turns into the accent on focus.
class _Field extends StatefulWidget {
  const _Field({
    required this.label,
    required this.controller,
    required this.focusNode,
    this.placeholder = '',
    this.obscure = false,
    this.onSubmitted,
  });

  final String label, placeholder;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool obscure;
  final ValueChanged<String>? onSubmitted;

  @override
  State<_Field> createState() => _FieldState();
}

class _FieldState extends State<_Field> {
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onFocus);
  }

  @override
  void didUpdateWidget(_Field old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      old.focusNode.removeListener(_onFocus);
      widget.focusNode.addListener(_onFocus);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocus);
    super.dispose();
  }

  void _onFocus() {
    if (mounted) setState(() => _focused = widget.focusNode.hasFocus);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 1, bottom: 6),
          child: tx(widget.label, 12, w: w600, c: P.muted),
        ),
        AnimatedContainer(
          duration: fast,
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: squircle(
            9,
            color: P.dark ? const Color(0xFF2C2C2E) : white,
            side: BorderSide(
              width: _focused ? 1.5 : 1,
              color: _focused
                  ? accent
                  : (P.dark
                        ? const Color(0xFF3A3A3C)
                        : const Color(0xFFD1D1D6)),
            ),
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            child: InputBox(
              controller: widget.controller,
              focusNode: widget.focusNode,
              placeholder: widget.placeholder,
              size: 14,
              weight: w500,
              obscure: widget.obscure,
              onSubmitted: widget.onSubmitted,
            ),
          ),
        ),
      ],
    );
  }
}
