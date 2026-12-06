// The Books feature: the Audiobookshelf connection, the shelf, playback of book files through
// the app's player, and the listening position written back to the server.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data.dart' show Track;
import '../music/models.dart' as m;
import '../state.dart';
import 'abs_client.dart';
import 'abs_source.dart';
import 'covers.dart';
import 'models.dart';
import 'settings.dart';

enum BooksFilter { all, todo, done }

/// How the shelf is laid out.
enum BooksLayout { spine, grid }

/// How the shelf is ordered.
enum BooksSort { recent, title, author }

class BooksController extends ChangeNotifier {
  BooksController._();

  static final instance = BooksController._();

  /// How often the position is written back while playing.
  static const syncEvery = Duration(seconds: 15);

  /// How many books are fetched at a time while filling in details.
  static const _detailWorkers = 6;

  AppState? _app;
  AppState get app => _app!;

  AbsClient? client;
  AbsSource? _source;

  /// Cached transcript index (per book) and parsed chunks (per item+file).
  final Map<String, Map<String, Object?>> _indexCache = {};
  final Map<String, List<_Line>> _lineCache = {};

  BooksSettings settings = const BooksSettings();
  List<AbsLibrary> libraries = const [];
  List<AbsBook> books = const [];
  BooksFilter filter = BooksFilter.all;
  BooksLayout layout = BooksLayout.spine;
  BooksSort sort = BooksSort.recent;
  bool showMark = true;

  /// The book pulled out of the shelf; empty means the first one.
  String shelfId = '';
  bool loading = false;
  bool connecting = false;
  AbsException? failure;

  final Map<String, AbsBook> _byId = {};
  DateTime _lastNotify = DateTime(0);

  /// Pending write of the shelf preferences (see [selectBook]).
  Timer? _saveSoon;

  // ───── Playback position sync ─────
  String _lastKey = '';
  m.Track? _lastRef;
  double _lastPos = 0;
  DateTime _lastSync = DateTime(0);
  double _lastPushed = -1;
  String _lastPushedBook = '';
  Future<void>? _inFlight;

  bool get connected => client != null;

  /// The library shown on the shelf: the chosen one, else the first book library.
  AbsLibrary? get library {
    if (libraries.isEmpty) return null;
    return libraries.where((l) => l.id == settings.libraryId).firstOrNull ??
        libraries.first;
  }

  AbsBook? book(String id) => _byId[id];

  List<AbsBook> get visibleBooks => switch (filter) {
    BooksFilter.all => books,
    BooksFilter.todo => [
      for (final b in books)
        if (b.transcript == TranscriptState.none ||
            b.transcript == TranscriptState.partial)
          b,
    ],
    BooksFilter.done => [
      for (final b in books)
        if (b.transcript == TranscriptState.done) b,
    ],
  };

  /// Binds the controller to the app: registers the source so the player can play book
  /// files, and starts syncing the position. Safe to call more than once.
  void attach(AppState a) {
    if (_app == a) return;
    _app = a;
    a.pos.addListener(_tick);
    a.addListener(_tick);
    unawaited(restore());
  }

  // ───── Connection ─────

  Future<void> restore() async {
    settings = await BooksSettings.load();
    _applyPrefs();
    if (!settings.configured) {
      notifyListeners();
      return;
    }
    await _useClient(AbsClient(server: settings.server, token: settings.token));
    await refresh();
  }

  /// Signs in (with a token, or with a user name and password) and loads the shelf.
  /// Returns false and sets [failure] when the server can't be reached.
  Future<bool> connect({
    required String server,
    String token = '',
    String username = '',
    String password = '',
  }) async {
    connecting = true;
    failure = null;
    notifyListeners();
    try {
      final normalized = AbsClient.normalizeServer(server);
      if (normalized.isEmpty) {
        throw const AbsException(AbsErrorKind.badResponse);
      }
      var tk = token.trim();
      if (tk.isEmpty) {
        if (username.trim().isEmpty || password.isEmpty) {
          throw const AbsException(AbsErrorKind.unauthorized);
        }
        tk = await AbsClient.login(
          server: normalized,
          username: username.trim(),
          password: password,
        );
      }
      final c = AbsClient(server: normalized, token: tk);
      final libs = await c.libraries();
      await _useClient(c);
      libraries = [
        for (final l in libs)
          if (l.isBook) l,
      ];
      settings = settings.copyWith(
        server: normalized,
        token: tk,
        username: username.trim(),
        // A new sign-in may not have the previously chosen library.
        libraryId: '',
      );
      await settings.save();
      connecting = false;
      await refresh();
      return true;
    } on AbsException catch (e) {
      failure = e;
      connecting = false;
      notifyListeners();
      return false;
    } catch (e) {
      failure = AbsException(AbsErrorKind.network, detail: '$e');
      connecting = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> disconnect() async {
    final old = _source;
    _saveSoon?.cancel();
    _saveSoon = null;
    _source = null;
    client?.close();
    client = null;
    libraries = const [];
    books = const [];
    _byId.clear();
    _indexCache.clear();
    _lineCache.clear();
    settings = const BooksSettings();
    layout = BooksLayout.spine;
    sort = BooksSort.recent;
    showMark = true;
    shelfId = '';
    await BooksSettings.clear();
    if (old != null) await app.sources.remove(old.id);
    notifyListeners();
  }

  Future<void> selectLibrary(String id) async {
    if (settings.libraryId == id) return;
    settings = settings.copyWith(libraryId: id);
    await settings.save();
    books = const [];
    _byId.clear();
    await refresh();
  }

  void setFilter(BooksFilter f) {
    if (filter == f) return;
    filter = f;
    notifyListeners();
  }

  void setLayout(BooksLayout v) {
    if (layout == v) return;
    layout = v;
    unawaited(_savePrefs());
    notifyListeners();
  }

  void setSort(BooksSort v) {
    if (sort == v) return;
    sort = v;
    unawaited(_savePrefs());
    notifyListeners();
  }

  void setShowMark(bool v) {
    if (showMark == v) return;
    showMark = v;
    unawaited(_savePrefs());
    notifyListeners();
  }

  /// Remembers which book the shelf is showing. The shelf animates on its own,
  /// so this doesn't need to rebuild the page, and the file is written once the
  /// shelf stops instead of on every record it passes while scrolling.
  void selectBook(String id) {
    if (shelfId == id) return;
    shelfId = id;
    _saveSoon?.cancel();
    _saveSoon = Timer(const Duration(milliseconds: 400), () {
      _saveSoon = null;
      unawaited(_savePrefs());
    });
  }

  void _applyPrefs() {
    layout = BooksLayout.values.firstWhere(
      (v) => v.name == settings.layout,
      orElse: () => BooksLayout.spine,
    );
    sort = BooksSort.values.firstWhere(
      (v) => v.name == settings.sort,
      orElse: () => BooksSort.recent,
    );
    showMark = settings.showMark;
    shelfId = settings.shelfId;
  }

  Future<void> _savePrefs() async {
    settings = settings.copyWith(
      layout: layout.name,
      sort: sort.name,
      showMark: showMark,
      shelfId: shelfId,
    );
    await settings.save();
  }

  // ───── Shelf ─────

  Future<void> refresh() async {
    final c = client;
    if (c == null) return;
    // A rescan may have produced new transcripts; drop what we cached.
    _indexCache.clear();
    _lineCache.clear();
    loading = true;
    failure = null;
    notifyListeners();
    try {
      if (libraries.isEmpty) {
        libraries = [
          for (final l in await c.libraries())
            if (l.isBook) l,
        ];
      }
      final lib = library;
      if (lib == null) {
        books = const [];
        _byId.clear();
        loading = false;
        notifyListeners();
        return;
      }
      final next = <AbsBook>[];
      for (final j in await c.libraryItems(lib.id)) {
        final id = '${j['id'] ?? ''}';
        if (id.isEmpty) continue;
        final fresh = AbsBook.fromJson(j, coverUrl: c.coverUrl(id));
        final old = _byId[id];
        // A book whose details are already loaded keeps them; the list has no files or chapters.
        next.add(old != null && old.detailLoaded ? old : fresh);
      }
      books = next;
      _byId
        ..clear()
        ..addEntries([for (final b in next) MapEntry(b.id, b)]);
      loading = false;
      notifyListeners();
      unawaited(_loadDetails());
    } on AbsException catch (e) {
      failure = e;
      loading = false;
      notifyListeners();
    } catch (e) {
      failure = AbsException(AbsErrorKind.network, detail: '$e');
      loading = false;
      notifyListeners();
    }
  }

  /// Fetches files, chapters, progress and the transcript state of every book that only
  /// came from the list, a few at a time.
  Future<void> _loadDetails() async {
    final c = client;
    if (c == null) return;
    final todo = [
      for (final b in books)
        if (!b.detailLoaded) b.id,
    ];
    var next = 0;
    Future<void> worker() async {
      while (next < todo.length) {
        final id = todo[next++];
        if (client != c) return; // disconnected meanwhile
        try {
          _put(
            AbsBook.fromJson(
              await c.item(id),
              coverUrl: c.coverUrl(id),
              detailLoaded: true,
            ),
            quiet: true,
          );
        } on AbsException {
          // The list entry stays; its badge stays unknown.
        } catch (e) {
          debugPrint('books: $id: $e');
        }
      }
    }

    await Future.wait([for (var i = 0; i < _detailWorkers; i++) worker()]);
    notifyListeners();
  }

  void _put(AbsBook b, {bool quiet = false}) {
    _byId[b.id] = b;
    final i = books.indexWhere((x) => x.id == b.id);
    if (i >= 0) books[i] = b;
    if (quiet) {
      final now = DateTime.now();
      if (now.difference(_lastNotify) < const Duration(milliseconds: 200)) {
        return;
      }
      _lastNotify = now;
    }
    notifyListeners();
  }

  Future<AbsBook?> _detail(AbsBook book) async {
    if (book.detailLoaded) return book;
    final c = client;
    if (c == null) return null;
    try {
      final b = AbsBook.fromJson(
        await c.item(book.id),
        coverUrl: c.coverUrl(book.id),
        detailLoaded: true,
      );
      _put(b);
      return b;
    } on AbsException catch (e) {
      failure = e;
      notifyListeners();
      return null;
    } catch (e) {
      failure = AbsException(AbsErrorKind.network, detail: '$e');
      notifyListeners();
      return null;
    }
  }

  // ───── Playback ─────

  /// Plays a book from file [trackIndex], [startAt] seconds into that file.
  Future<void> play(
    AbsBook book, {
    int trackIndex = 0,
    double startAt = 0,
  }) async {
    final b = await _detail(book);
    if (b == null || b.tracks.isEmpty) return;
    final entries = [for (final t in b.tracks) Track.of(_trackModel(b, t))];
    app.playList(
      entries,
      start: trackIndex.clamp(0, entries.length - 1),
      from: 'abs:${b.id}',
      name: b.title,
      startAt: startAt,
    );
    _lastKey = app.track.key;
    _lastRef = app.track.ref;
    _lastPos = app.position;
    _lastSync = DateTime.now();
  }

  /// Continues where the server says the user left off.
  Future<void> resume(AbsBook book) async {
    final b = await _detail(book);
    if (b == null) return;
    final (i, at) = _locate(b, b.listened);
    await play(b, trackIndex: i, startAt: at);
  }

  Future<void> playChapter(AbsBook book, AbsChapter chapter) async {
    final b = await _detail(book);
    if (b == null) return;
    final (i, at) = _locate(b, chapter.start);
    await play(b, trackIndex: i, startAt: at);
  }

  /// The file and the offset inside it for a position in the whole book.
  (int, double) _locate(AbsBook b, double seconds) {
    if (b.tracks.isEmpty) return (0, 0);
    for (var i = 0; i < b.tracks.length; i++) {
      final t = b.tracks[i];
      if (seconds < t.end || i == b.tracks.length - 1) {
        return (i, (seconds - t.startOffset).clamp(0.0, t.duration));
      }
    }
    return (0, 0);
  }

  m.Track _trackModel(AbsBook b, AbsTrack t) => m.Track(
    id: '${b.id}:${t.ino}',
    source: AbsSource.sourceId,
    name: t.title,
    artists: [if (b.author.isNotEmpty) m.Artist(id: b.author, name: b.author)],
    album: m.Album(
      id: b.id,
      name: b.title,
      // A book without artwork shows the same abstract cover in the player as on the shelf.
      imageUrl: b.coverUrl.isNotEmpty ? b.coverUrl : bookCoverAsset(b.id),
    ),
    duration: (t.duration * 1000).round(),
    added: b.addedAt?.toUtc().toIso8601String() ?? '',
  );

  String _typeOf(String itemId, String ino) {
    final b = _byId[itemId];
    final name =
        b?.tracks.where((x) => x.ino == ino).firstOrNull?.filename ?? '';
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  // ───── Transcript as lyrics ─────

  /// The book's transcript, shifted so 0 is the start of file [ino].
  ///
  /// The transcript is written on the book's whole timeline while the player
  /// plays one file at a time, so lines outside that file are dropped. Only the
  /// chunks covering the file are downloaded; both the index and each chunk are
  /// cached until the next refresh.
  Future<m.Lyrics> _lyricsFor(String itemId, String ino) async {
    final c = client;
    final b = _byId[itemId];
    if (c == null || b == null) return const m.Lyrics();
    final indexIno = b.transcriptInos['transcripts/index.json'];
    if (indexIno == null) return const m.Lyrics();
    final track = b.tracks.where((t) => t.ino == ino).firstOrNull;
    if (track == null) return const m.Lyrics();
    try {
      final index = _indexCache[itemId] ??= await c.file(itemId, indexIno);
      final chunks = (index['chunks'] as List?) ?? const [];
      final fromMs = (track.startOffset * 1000).round();
      final toMs = fromMs + (track.duration * 1000).round();
      final wanted = <String>[];
      for (final raw in chunks) {
        if (raw is! Map) continue;
        final start = (raw['startMs'] as num?)?.toDouble() ?? 0;
        final end = (raw['endMs'] as num?)?.toDouble() ?? 0;
        if (end < fromMs - 60000 || start > toMs + 60000) continue;
        var rel = '${raw['file'] ?? ''}'.replaceAll(r'\', '/');
        if (rel.startsWith('/')) rel = rel.substring(1);
        if (!rel.startsWith('transcripts/')) rel = 'transcripts/$rel';
        final chunkIno = b.transcriptInos[rel];
        if (chunkIno != null) wanted.add(chunkIno);
      }
      if (wanted.isEmpty) return const m.Lyrics();

      // A long single-file book covers every chunk: fetch them a few at a time
      // instead of one round trip after another.
      final fetched = List<List<_Line>?>.filled(wanted.length, null);
      var next = 0;
      Future<void> worker() async {
        while (next < wanted.length) {
          final i = next++;
          final chunkIno = wanted[i];
          final key = '$itemId/$chunkIno';
          var cached = _lineCache[key];
          if (cached == null) {
            final payload = await c.file(itemId, chunkIno);
            cached = [
              for (final seg in (payload['segments'] as List?) ?? const [])
                if (seg is Map)
                  _Line(
                    ((seg['startMs'] as num?) ?? 0).toInt(),
                    ((seg['endMs'] as num?) ?? 0).toInt(),
                    '${seg['text'] ?? ''}'.trim(),
                  ),
            ];
            _lineCache[key] = cached;
          }
          fetched[i] = cached;
        }
      }

      await Future.wait([
        for (var i = 0; i < 6 && i < wanted.length; i++) worker(),
      ]);

      final lines = <_Line>[for (final part in fetched) ...?part];
      if (lines.isEmpty) return const m.Lyrics();
      lines.sort((a, b) => a.start.compareTo(b.start));
      final out = <m.LyricLine>[];
      for (final line in lines) {
        // A chunk can run past the end of this file; keep only this file's lines.
        if (line.start > toMs) break;
        final start = line.start - fromMs;
        if (start < -2000 || line.text.isEmpty) continue;
        out.add(
          m.LyricLine(
            start: start < 0 ? 0 : start,
            end: line.end > line.start ? line.end - fromMs : 0,
            text: line.text,
          ),
        );
      }
      return m.Lyrics(lines: out);
    } on AbsException catch (e) {
      debugPrint('books: lyrics $itemId: ${e.kind}');
      return const m.Lyrics();
    } catch (e) {
      debugPrint('books: lyrics $itemId: $e');
      return const m.Lyrics();
    }
  }

  // ───── Position sync ─────

  /// Called on every position update and every app state change.
  void _tick() {
    final a = _app;
    if (a == null || client == null) return;
    final ref = a.track.ref;
    final key = ref != null && ref.source == AbsSource.sourceId
        ? a.track.key
        : '';
    if (key != _lastKey) {
      // The song changed: write where the previous one was left.
      _pushFor(_lastRef, _lastPos);
      _lastKey = key;
      _lastRef = ref;
      _lastPos = a.position;
      _lastSync = DateTime.now();
      return;
    }
    _lastPos = a.position;
    if (key.isEmpty) return;
    if (!a.playing) {
      _pushFor(_lastRef, _lastPos);
      return;
    }
    if (DateTime.now().difference(_lastSync) < syncEvery) return;
    _lastSync = DateTime.now();
    _pushFor(_lastRef, _lastPos);
  }

  void _pushFor(m.Track? ref, double position, {bool force = false}) {
    final c = client;
    if (c == null || ref == null || ref.source != AbsSource.sourceId) return;
    final i = ref.id.lastIndexOf(':');
    if (i <= 0) return;
    final bookId = ref.id.substring(0, i), ino = ref.id.substring(i + 1);
    final b = _byId[bookId];
    if (b == null) return;
    final track = b.tracks.where((t) => t.ino == ino).firstOrNull;
    if (track == null) return;
    final seconds = track.startOffset + position;
    if (seconds <= 0.5) return;
    if (!force &&
        _lastPushedBook == bookId &&
        (seconds - _lastPushed).abs() < 1) {
      return;
    }
    _lastPushed = seconds;
    _lastPushedBook = bookId;
    _inFlight = _push(c, b, seconds);
  }

  Future<void> _push(AbsClient c, AbsBook b, double seconds) async {
    try {
      await c.updateProgress(b.id, currentTime: seconds, duration: b.duration);
      _put(
        b.copyWith(
          progress: AbsProgress(
            currentTime: seconds,
            progress: b.duration > 0
                ? (seconds / b.duration).clamp(0.0, 1.0)
                : 0,
            isFinished: b.duration > 0 && seconds >= b.duration - 1,
          ),
        ),
        quiet: true,
      );
    } catch (e) {
      debugPrint('books: progress: $e');
    }
  }

  /// Writes the current position right away; called when the app is closing.
  Future<void> flushProgress() async {
    final a = _app;
    if (a == null || client == null) return;
    _pushFor(a.track.ref, a.position, force: true);
    final f = _inFlight;
    if (f != null) {
      await f.timeout(const Duration(seconds: 2), onTimeout: () {});
    }
  }

  // ───── Source registration ─────

  Future<void> _useClient(AbsClient c) async {
    final old = _source;
    final previous = client;
    final s = AbsSource(c, _typeOf, _lyricsFor);
    client = c;
    if (previous != null && previous != c) previous.close();
    _source = s;
    if (old != null) await app.sources.remove(old.id);
    try {
      app.sources.add(s);
    } on StateError {
      // Registered under the same id already (e.g. after a failed reconnect): swap it.
      await app.sources.remove(s.id);
      app.sources.add(s);
    }
  }
}

/// One transcript sentence on the book's timeline, in milliseconds.
class _Line {
  const _Line(this.start, this.end, this.text);
  final int start, end;
  final String text;
}
