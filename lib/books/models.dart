// Audiobookshelf data: libraries, books, their audio files, chapters and listening progress.
//
// Audiobookshelf uses seconds for track offsets, chapters and progress. The transcript sidecar files
// next to a book are only counted here; their content is read by the players, not by this app.

/// What a book's `transcripts/` folder looks like.
enum TranscriptState {
  /// Not known yet: the list of library files hasn't been fetched.
  unknown,

  /// No transcript files.
  none,

  /// Some transcript files but no `index.json` (an interrupted run).
  partial,

  /// `transcripts/index.json` exists, so the clients can read the transcript.
  done,
}

class AbsLibrary {
  const AbsLibrary({
    required this.id,
    required this.name,
    required this.mediaType,
  });

  final String id, name, mediaType;

  /// Audiobook libraries only; podcasts are another media type.
  bool get isBook => mediaType == 'book';

  factory AbsLibrary.fromJson(Map<String, Object?> j) => AbsLibrary(
    id: _s(j['id']),
    name: _s(j['name']),
    mediaType: _s(j['mediaType']),
  );
}

/// One audio file of a book.
class AbsTrack {
  const AbsTrack({
    required this.ino,
    required this.startOffset,
    required this.duration,
    required this.title,
    required this.filename,
  });

  /// Inode of the library file; the audio URL is `/api/items/{id}/file/{ino}`.
  final String ino;

  /// Seconds from the start of the book.
  final double startOffset;

  /// Seconds.
  final double duration;
  final String title, filename;

  double get end => startOffset + duration;
}

class AbsChapter {
  const AbsChapter({
    required this.start,
    required this.end,
    required this.title,
  });

  /// Seconds from the start of the book.
  final double start, end;
  final String title;
}

/// The signed-in user's progress on a book.
class AbsProgress {
  const AbsProgress({
    required this.currentTime,
    required this.progress,
    required this.isFinished,
  });

  /// Seconds from the start of the book.
  final double currentTime;

  /// 0..1.
  final double progress;
  final bool isFinished;

  factory AbsProgress.fromJson(Map<String, Object?> j) => AbsProgress(
    currentTime: _d(j['currentTime']),
    progress: _d(j['progress']),
    isFinished: j['isFinished'] == true,
  );
}

class AbsBook {
  const AbsBook({
    required this.id,
    required this.title,
    required this.author,
    required this.narrator,
    required this.series,
    required this.coverUrl,
    required this.duration,
    this.addedAt,
    this.tracks = const [],
    this.chapters = const [],
    this.transcript = TranscriptState.unknown,
    this.transcriptFiles = 0,
    this.transcriptInos = const {},
    this.progress,
    this.detailLoaded = false,
  });

  final String id, title, author, narrator, series, coverUrl;

  /// Seconds.
  final double duration;
  final DateTime? addedAt;

  /// Audio files in playing order; empty until the item is fetched.
  final List<AbsTrack> tracks;
  final List<AbsChapter> chapters;
  final TranscriptState transcript;
  final int transcriptFiles;

  /// Transcript sidecars by relative path (`transcripts/index.json`,
  /// `transcripts/chunks/0000.json`…), mapped to the server's file ids so the
  /// player can fetch them as lyrics. Empty until the item is fetched.
  final Map<String, String> transcriptInos;
  final AbsProgress? progress;

  /// Whether the single-item request (files, chapters, progress) has been made.
  final bool detailLoaded;

  /// Seconds listened.
  double get listened => progress?.currentTime ?? 0;

  /// 0..1.
  double get percent =>
      duration <= 0 ? 0 : (listened / duration).clamp(0.0, 1.0);

  bool get hasProgress => listened > 1;

  AbsBook copyWith({
    String? title,
    String? author,
    String? narrator,
    String? series,
    String? coverUrl,
    double? duration,
    DateTime? addedAt,
    List<AbsTrack>? tracks,
    List<AbsChapter>? chapters,
    TranscriptState? transcript,
    int? transcriptFiles,
    Map<String, String>? transcriptInos,
    AbsProgress? progress,
    bool? detailLoaded,
  }) => AbsBook(
    id: id,
    title: title ?? this.title,
    author: author ?? this.author,
    narrator: narrator ?? this.narrator,
    series: series ?? this.series,
    coverUrl: coverUrl ?? this.coverUrl,
    duration: duration ?? this.duration,
    addedAt: addedAt ?? this.addedAt,
    tracks: tracks ?? this.tracks,
    chapters: chapters ?? this.chapters,
    transcript: transcript ?? this.transcript,
    transcriptFiles: transcriptFiles ?? this.transcriptFiles,
    transcriptInos: transcriptInos ?? this.transcriptInos,
    progress: progress ?? this.progress,
    detailLoaded: detailLoaded ?? this.detailLoaded,
  );

  factory AbsBook.fromJson(
    Map<String, Object?> j, {
    required String coverUrl,
    bool detailLoaded = false,
  }) {
    final media = _map(j['media']);
    final meta = _map(media['metadata']);
    // The list carries the same coverPath as the detail response; null means the
    // book has no artwork at all, and the UI then shows one of the abstract covers.
    final coverPath = _s(media['coverPath']);
    final tracks = _tracks(media['tracks']);
    final chapters = [
      for (final c in _list(media['chapters']))
        AbsChapter(
          start: c['start'] is num ? _d(c['start']) : _d(c['startMs']) / 1000,
          end: c['end'] is num ? _d(c['end']) : _d(c['endMs']) / 1000,
          title: _s(c['title']),
        ),
    ]..sort((a, b) => a.start.compareTo(b.start));

    // Transcript sidecars live in the book's folder as transcripts/...; only their names are needed.
    final files = _list(j['libraryFiles']);
    var transcriptFiles = 0;
    var hasIndex = false;
    final transcriptInos = <String, String>{};
    for (final f in files) {
      final rel = _s(_map(f['metadata'])['relPath']).replaceAll(r'\', '/');
      if (!rel.startsWith('transcripts/')) continue;
      transcriptFiles++;
      final ino = _s(f['ino']);
      if (ino.isNotEmpty) transcriptInos[rel] = ino;
      if (rel == 'transcripts/index.json') hasIndex = true;
    }

    final mediaDuration = _d(media['duration']);
    final duration = mediaDuration > 0
        ? mediaDuration
        : tracks.fold<double>(0, (sum, t) => sum + t.duration);

    final userProgress = _map(j['userMediaProgress']);
    final mediaProgress = _map(j['mediaProgress']);
    final progress = userProgress.isNotEmpty
        ? AbsProgress.fromJson(userProgress)
        : (mediaProgress.isNotEmpty
              ? AbsProgress.fromJson(mediaProgress)
              : null);

    return AbsBook(
      id: _s(j['id']),
      title: _s(meta['title']).isNotEmpty
          ? _s(meta['title'])
          : _s(j['relPath']),
      author: _s(meta['authorName']),
      narrator: _s(meta['narratorName']),
      series: _s(meta['seriesName']),
      coverUrl: coverPath.isEmpty ? '' : coverUrl,
      duration: duration,
      addedAt: j['addedAt'] is num
          ? DateTime.fromMillisecondsSinceEpoch((j['addedAt'] as num).toInt())
          : null,
      tracks: tracks,
      chapters: chapters,
      transcript: files.isEmpty
          ? TranscriptState.unknown
          : (hasIndex
                ? TranscriptState.done
                : (transcriptFiles > 0
                      ? TranscriptState.partial
                      : TranscriptState.none)),
      transcriptFiles: transcriptFiles,
      transcriptInos: transcriptInos,
      progress: progress,
      detailLoaded: detailLoaded,
    );
  }
}

/// Audio files in playing order. Offsets come from the server when they are usable
/// (present and never decreasing); otherwise they are the running sum of the durations.
List<AbsTrack> _tracks(Object? raw) {
  final out = <AbsTrack>[];
  var cumulative = 0.0;
  var usable = true;
  for (final t in _list(raw)) {
    final md = _map(t['metadata']);
    final duration = _d(t['duration']) > 0
        ? _d(t['duration'])
        : _d(md['duration']);
    final offset = t['startOffset'];
    if (offset is! num) usable = false;
    final start = offset is num ? offset.toDouble() : cumulative;
    final filename = _s(md['filename']);
    out.add(
      AbsTrack(
        ino: _s(t['ino']),
        startOffset: start,
        duration: duration,
        title: _s(t['title']).isNotEmpty ? _s(t['title']) : filename,
        filename: filename,
      ),
    );
    cumulative = start + duration;
  }
  for (var i = 1; i < out.length; i++) {
    if (out[i].startOffset < out[i - 1].startOffset) usable = false;
  }
  if (usable) return out;
  final fixed = <AbsTrack>[];
  var at = 0.0;
  for (final t in out) {
    fixed.add(
      AbsTrack(
        ino: t.ino,
        startOffset: at,
        duration: t.duration,
        title: t.title,
        filename: t.filename,
      ),
    );
    at += t.duration;
  }
  return fixed;
}

String _s(Object? v) => v == null ? '' : '$v';

double _d(Object? v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

Map<String, Object?> _map(Object? v) =>
    v is Map ? v.cast<String, Object?>() : const {};

List<Map<String, Object?>> _list(Object? v) => [
  if (v is List)
    for (final x in v)
      if (x is Map) x.cast<String, Object?>(),
];
