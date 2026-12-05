import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/books/abs_source.dart';
import 'package:yesplaymusic/books/books_controller.dart';
import 'package:yesplaymusic/books/models.dart';
import 'package:yesplaymusic/music/eq.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/player.dart';
import 'package:yesplaymusic/state.dart';

import 'fake_abs.dart';

/// Fake playback engine recording what was opened and from where.
class _Engine implements PlaybackEngine {
  final opens =
      <({m.AudioStream stream, String key, bool play, Duration? start})>[];
  final seeks = <Duration>[];

  @override
  void Function(Duration)? onPosition, onDuration;
  @override
  void Function(bool)? onPlaying;
  @override
  void Function()? onCompleted;
  @override
  void Function(String)? onError;
  @override
  void Function(String key)? onAdvanced;
  @override
  String? queuedKey;
  @override
  Duration get duration => Duration.zero;

  @override
  Future<void> open(
    m.AudioStream s, {
    required String key,
    bool play = true,
    Duration? start,
    String rg = 'no',
    double gainDb = 0,
  }) async {
    opens.add((stream: s, key: key, play: play, start: start));
  }

  @override
  Future<void> queueNext(
    m.AudioStream s, {
    required String key,
    String rg = 'no',
    double gainDb = 0,
  }) async {}
  @override
  Future<void> dropQueued() async {}
  @override
  Future<void> setReplayGain(String rg, double gainDb) async {}
  @override
  Future<void> setEq(EqSettings s) async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(Duration d) async => seeks.add(d);
  @override
  Future<Duration> readDuration() async => Duration.zero;
  @override
  Future<void> setVolume(double v) async {}
  @override
  Future<void> setFade(double f) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

Future<void> _waitFor(
  bool Function() done, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final end = DateTime.now().add(timeout);
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting for the app');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppState app;
  late FakeAbs abs;
  late _Engine engine;
  late BooksController c;
  HttpOverrides? savedOverrides;
  PlaybackEngine Function()? savedFactory;

  setUp(() async {
    // flutter_test answers every HTTP request with 400; the books code needs the fake server.
    savedOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    savedFactory = AppState.engineFactory;
    engine = _Engine();
    AppState.engineFactory = () => engine;
    final settings = File(p.join(AppState.supportDir(), 'books.json'));
    if (settings.existsSync()) settings.deleteSync();

    abs = await FakeAbs.start();
    app = AppState();
    app.clearQueue();
    c = BooksController.instance;
    c.attach(app);
    expect(await c.connect(server: abs.url, token: 'tk'), isTrue);
    await _waitFor(() => c.books.every((b) => b.detailLoaded));
  });

  tearDown(() async {
    await c.disconnect();
    // Let a pending _sync finish before the state goes away.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    app.dispose();
    await abs.close();
    AppState.engineFactory = savedFactory!;
    HttpOverrides.global = savedOverrides;
  });

  test('connect loads the shelf and fills in the details', () {
    expect(c.connected, isTrue);
    expect([for (final l in c.libraries) l.id], ['lib']);
    expect([for (final b in c.books) b.id], ['item-1', 'item-2']);
    final one = c.book('item-1')!;
    expect(one.title, 'Book One');
    expect(one.tracks.length, 3);
    expect(
      [for (final ch in one.chapters) ch.title],
      ['Chapter 1', 'Chapter 2'],
    );
    expect(one.transcript, TranscriptState.done);
    expect(one.listened, 1500);
    expect(c.book('item-2')!.transcript, TranscriptState.none);
    expect(app.sources[AbsSource.sourceId]!.cachesAudio, isFalse);
  });

  test('the filters keep books by transcript state', () {
    c.setFilter(BooksFilter.done);
    expect([for (final b in c.visibleBooks) b.id], ['item-1']);
    c.setFilter(BooksFilter.todo);
    expect([for (final b in c.visibleBooks) b.id], ['item-2']);
    c.setFilter(BooksFilter.all);
    expect(c.visibleBooks.length, 2);
  });

  test(
    'resume opens the file that holds the saved position, at that offset',
    () async {
      final one = c.book('item-1')!;
      await c.resume(one);
      // 1500 s into the book: the second file (1000–2000), 500 s in.
      expect(app.track.ref!.id, 'item-1:ino-1');
      expect(app.track.ref!.source, AbsSource.sourceId);
      expect(app.position, 500);
      expect(app.queue.length, 3);
      expect(app.queueFrom, 'abs:item-1');

      await _waitFor(() => engine.opens.isNotEmpty);
      final open = engine.opens.last;
      expect(open.key, 'abs:item-1:ino-1');
      expect(open.play, isTrue);
      expect(open.start, const Duration(milliseconds: 500000));
      expect(open.stream.url, '${abs.url}/api/items/item-1/file/ino-1');
      expect(open.stream.type, 'mp3');
      expect(open.stream.headers['Authorization'], 'Bearer tk');
    },
  );

  test('a chapter plays the file it falls into, from that offset', () async {
    final one = c.book('item-1')!;
    await c.playChapter(one, one.chapters.first);
    expect(app.track.ref!.id, 'item-1:ino-0');
    expect(app.position, 0);

    await c.playChapter(one, one.chapters.last);
    expect(app.track.ref!.id, 'item-1:ino-1');
    expect(app.position, 500);
  });

  test('play starts the chosen file at the given offset', () async {
    await c.play(c.book('item-1')!, trackIndex: 2, startAt: 10);
    expect(app.track.ref!.id, 'item-1:ino-2');
    expect(app.position, 10);
    await _waitFor(() => engine.opens.isNotEmpty);
    expect(engine.opens.last.start, const Duration(seconds: 10));
  });

  test(
    'replaying the file already loaded seeks instead of reopening',
    () async {
      await c.play(c.book('item-1')!, trackIndex: 1, startAt: 30);
      await _waitFor(() => engine.opens.isNotEmpty);
      final opens = engine.opens.length;
      await c.play(c.book('item-1')!, trackIndex: 1, startAt: 120);
      expect(engine.opens.length, opens);
      expect(engine.seeks.last, const Duration(seconds: 120));
      expect(app.position, 120);
    },
  );

  test(
    'the position is written back as a position in the whole book',
    () async {
      await c.play(c.book('item-1')!, trackIndex: 2, startAt: 10);
      await _waitFor(() => engine.opens.isNotEmpty);
      app.position = 120;
      await c.flushProgress();

      final patch = abs.of('PATCH').last;
      expect(patch.path, '/api/me/progress/item-1');
      expect(patch.json['currentTime'], closeTo(2120, 1e-6));
      expect(patch.json['duration'], 3000);
      expect(patch.json['progress'], closeTo(2120 / 3000, 1e-6));
      expect(c.book('item-1')!.listened, closeTo(2120, 1e-6));
    },
  );

  test('nothing is written before anything was listened to', () async {
    await c.play(c.book('item-1')!, trackIndex: 0);
    await _waitFor(() => engine.opens.isNotEmpty);
    await c.flushProgress();
    expect(abs.of('PATCH'), isEmpty);
  });

  test('a transcribed book plays with its transcript as lyrics', () async {
    await c.play(c.book('item-1')!, trackIndex: 0);
    await _waitFor(() => app.hasLyrics);
    expect(app.lyricLines.map((l) => l.text), ['First line', 'Second line']);
    expect(app.lyricLines.first.start, 0);
  });

  test('book files are never downloaded into the audio cache', () async {
    await c.play(c.book('item-1')!, trackIndex: 0);
    await _waitFor(() => engine.opens.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    // The fake engine reads nothing, so any request for the audio bytes comes from the cache.
    // Transcript files (the playing book's lyrics) are fetched on purpose.
    const audio = {'ino-0', 'ino-1', 'ino-2'};
    expect([
      for (final r in abs.requests)
        if (audio.any((i) => r.path.endsWith('/file/$i'))) r.path,
    ], isEmpty);
    final dir = Directory(p.join(AppState.supportDir(), 'cache', 'audio'));
    final cached = dir.existsSync()
        ? [
            for (final e in dir.listSync(recursive: true))
              if (e.path.contains('abs@')) e.path,
          ]
        : const <String>[];
    expect(cached, isEmpty);
  });

  test('disconnect forgets the server, its source and the shelf', () async {
    await c.disconnect();
    expect(c.connected, isFalse);
    expect(c.books, isEmpty);
    expect(c.libraries, isEmpty);
    expect(app.sources[AbsSource.sourceId], isNull);
  });
}
