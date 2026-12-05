import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/books/models.dart';

Map<String, Object?> _item({
  List<Map<String, Object?>>? tracks,
  List<Map<String, Object?>>? chapters,
  List<Map<String, Object?>>? files,
  Map<String, Object?>? userProgress,
  Map<String, Object?>? mediaProgress,
  double? duration,
}) => {
  'id': 'item-1',
  'media': {
    'metadata': {
      'title': 'Book One',
      'authorName': 'Author',
      'narratorName': 'Narrator',
      'seriesName': 'Series',
    },
    'duration': ?duration,
    'tracks': ?tracks,
    'chapters': ?chapters,
  },
  'libraryFiles': ?files,
  'userMediaProgress': ?userProgress,
  'mediaProgress': ?mediaProgress,
};

Map<String, Object?> _track(String ino, Object? startOffset, double duration) =>
    {
      'ino': ino,
      'startOffset': ?startOffset,
      'duration': duration,
      'metadata': {'filename': '$ino.mp3'},
    };

Map<String, Object?> _file(String relPath) => {
  'metadata': {'relPath': relPath},
};

AbsBook _book(Map<String, Object?> j) =>
    AbsBook.fromJson(j, coverUrl: 'http://x/cover');

void main() {
  test('keeps the server offsets when they never decrease', () {
    final b = _book(
      _item(
        tracks: [
          _track('a', 0, 100),
          _track('b', 100, 50),
          _track('c', 150, 25),
        ],
      ),
    );
    expect([for (final t in b.tracks) t.startOffset], [0, 100, 150]);
    expect([for (final t in b.tracks) t.duration], [100, 50, 25]);
    expect(b.tracks[1].end, 150);
    expect(b.tracks[2].title, 'c.mp3');
  });

  test('lays files end to end when the server sends no offsets', () {
    final b = _book(
      _item(tracks: [_track('a', null, 100), _track('b', null, 50)]),
    );
    expect([for (final t in b.tracks) t.startOffset], [0, 100]);
  });

  test('lays files end to end when the offsets decrease', () {
    final b = _book(
      _item(tracks: [_track('a', 500, 100), _track('b', 100, 50)]),
    );
    expect([for (final t in b.tracks) t.startOffset], [0, 100]);
  });

  test('takes the duration from the file metadata when the track has none', () {
    final b = _book(
      _item(
        tracks: [
          {
            'ino': 'a',
            'startOffset': 0,
            'metadata': {'filename': 'a.mp3', 'duration': 120},
          },
        ],
      ),
    );
    expect(b.tracks.single.duration, 120);
  });

  test('reads chapters in seconds or milliseconds, sorted by start', () {
    final b = _book(
      _item(
        chapters: [
          {'start': 90, 'end': 120, 'title': 'Second'},
          {'startMs': 0, 'endMs': 90000, 'title': 'First'},
        ],
      ),
    );
    expect([for (final c in b.chapters) c.title], ['First', 'Second']);
    expect([for (final c in b.chapters) c.start], [0, 90]);
    expect(b.chapters.first.end, 90);
  });

  test('transcript state comes from the transcript sidecar files', () {
    TranscriptState state(List<Map<String, Object?>> files) =>
        _book(_item(files: files)).transcript;

    expect(
      state([_file('book.mp3'), _file('transcripts/index.json')]),
      TranscriptState.done,
    );
    // Windows separators count too.
    expect(state([_file(r'transcripts\index.json')]), TranscriptState.done);
    expect(
      state([_file('transcripts/chunk-000.json')]),
      TranscriptState.partial,
    );
    expect(state([_file('book.mp3')]), TranscriptState.none);
    // The list of library files hasn't been fetched yet.
    expect(_book(_item()).transcript, TranscriptState.unknown);
  });

  test('counts the transcript files', () {
    final b = _book(
      _item(
        files: [
          _file('book.mp3'),
          _file('transcripts/index.json'),
          _file('transcripts/chunk-000.json'),
        ],
      ),
    );
    expect(b.transcriptFiles, 2);
  });

  test('progress comes from the user, then from the shared media progress', () {
    final user = _book(
      _item(
        duration: 300,
        userProgress: {'currentTime': 120, 'progress': 0.4},
        mediaProgress: {'currentTime': 999, 'progress': 1},
      ),
    );
    expect(user.listened, 120);
    expect(user.percent, closeTo(0.4, 1e-9));
    expect(user.hasProgress, isTrue);

    final shared = _book(
      _item(duration: 300, mediaProgress: {'currentTime': 999, 'progress': 1}),
    );
    expect(shared.listened, 999);
    expect(shared.percent, 1);

    final none = _book(_item(duration: 300));
    expect(none.progress, isNull);
    expect(none.listened, 0);
    expect(none.percent, 0);
    expect(none.hasProgress, isFalse);
  });

  test(
    'duration falls back to the sum of the files and clamps the percent',
    () {
      final b = _book(
        _item(
          tracks: [_track('a', 0, 100), _track('b', 100, 100)],
          userProgress: {'currentTime': 500, 'progress': 1},
        ),
      );
      expect(b.duration, 200);
      expect(b.percent, 1);
    },
  );

  test('copyWith keeps the id and replaces what it is given', () {
    final b = _book(_item(userProgress: {'currentTime': 10, 'progress': 0.1}));
    final next = b.copyWith(
      progress: const AbsProgress(
        currentTime: 50,
        progress: 0.5,
        isFinished: false,
      ),
      detailLoaded: true,
    );
    expect(next.id, b.id);
    expect(next.title, b.title);
    expect(next.listened, 50);
    expect(next.detailLoaded, isTrue);
  });
}
