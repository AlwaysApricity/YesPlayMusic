// A stand-in Audiobookshelf server for the books tests: one book library with two items,
// recorded requests, and switches to make single requests fail.

import 'dart:convert';
import 'dart:io';

class FakeRequest {
  FakeRequest(
    this.method,
    this.path,
    this.query,
    this.authorization,
    this.body,
  );

  final String method, path;
  final Map<String, String> query;
  final String? authorization;
  final Object? body;

  Map<String, Object?> get json => body is Map
      ? (body as Map).cast<String, Object?>()
      : const <String, Object?>{};
}

class FakeAbs {
  FakeAbs._(this._server);

  final HttpServer _server;

  int get port => _server.port;
  String get url => 'http://127.0.0.1:$port';

  final requests = <FakeRequest>[];

  /// Progress written by PATCH, by item id.
  final progress = <String, Map<String, Object?>>{};

  /// Requests to this path answer [failStatus] with a JSON error; null for no failure.
  String? failPath;
  int failStatus = 500;

  /// Requests to this path answer 200 with a body that isn't JSON.
  String? brokenPath;

  /// A PATCH carrying the full progress body answers 500, like an older server.
  bool rejectFullProgress = false;

  /// Which field of the user object `POST /login` puts the token in.
  String loginField = 'token';

  static Future<FakeAbs> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeAbs._(server);
    server.listen(fake._handle);
    return fake;
  }

  Future<void> close() => _server.close(force: true);

  List<FakeRequest> of(String method) => [
    for (final r in requests)
      if (r.method == method) r,
  ];

  Future<void> _handle(HttpRequest req) async {
    final text = await utf8.decoder.bind(req).join();
    Object? body;
    if (text.trim().isNotEmpty) {
      try {
        body = jsonDecode(text);
      } catch (_) {
        body = text;
      }
    }
    final path = req.uri.path;
    requests.add(
      FakeRequest(
        req.method,
        path,
        req.uri.queryParameters,
        req.headers.value('authorization'),
        body,
      ),
    );

    if (path == brokenPath) {
      req.response.statusCode = 200;
      req.response.write('not json at all');
      return req.response.close();
    }
    if (path == failPath) {
      return _json(req, {'error': 'injected failure'}, status: failStatus);
    }

    if (path == '/login') {
      return _json(req, {
        'user': {'id': 'u1', 'username': 'reader', loginField: 'token-abc'},
      });
    }
    if (path == '/api/libraries') {
      return _json(req, {
        'libraries': [
          {'id': 'lib', 'name': 'Books', 'mediaType': 'book'},
          {'id': 'pod', 'name': 'Podcasts', 'mediaType': 'podcast'},
        ],
      });
    }
    if (path == '/api/libraries/lib/items') {
      // Like the real server, pages count from 0.
      final page = int.tryParse(req.uri.queryParameters['page'] ?? '0') ?? 0;
      return _json(req, {
        'results': page == 0
            ? [
                _listItem('item-1', 'Book One', 3000),
                _listItem('item-2', 'Book Two', 600),
              ]
            : const [],
        'total': 2,
      });
    }
    if (path.startsWith('/api/items/') && path.endsWith('/cover')) {
      req.response.statusCode = 404;
      return req.response.close();
    }
    if (path.startsWith('/api/items/') && path.contains('/file/')) {
      final ino = path.split('/file/').last;
      // The transcript sidecars of item-1 are JSON; everything else is audio bytes.
      if (ino == 'f1') {
        req.response.statusCode = 200;
        req.response.write(
          jsonEncode({
            'chunks': [
              {'file': 'chunk-000.json', 'startMs': 0, 'endMs': 3000},
            ],
          }),
        );
        return req.response.close();
      }
      if (ino == 'f2') {
        req.response.statusCode = 200;
        req.response.write(
          jsonEncode({
            'segments': [
              {'startMs': 0, 'endMs': 900, 'text': 'First line'},
              {'startMs': 1000, 'endMs': 1900, 'text': 'Second line'},
            ],
          }),
        );
        return req.response.close();
      }
      req.response.statusCode = 200;
      req.response.write('audio bytes');
      return req.response.close();
    }
    if (path.startsWith('/api/items/')) {
      final id = path.split('/')[3];
      final item = id == 'item-1' ? _itemOne() : _itemTwo();
      // Like the real server: the user's progress comes only when it is asked for.
      final include = (req.uri.queryParameters['include'] ?? '').split(',');
      if (!include.contains('progress')) item.remove('userMediaProgress');
      return _json(req, item);
    }
    if (path.startsWith('/api/me/progress/')) {
      final id = path.substring('/api/me/progress/'.length);
      if (req.method == 'GET') {
        final p = progress[id];
        if (p == null) {
          req.response.statusCode = 404;
          return req.response.close();
        }
        return _json(req, p);
      }
      final Map<String, Object?> j = body is Map
          ? body.cast<String, Object?>()
          : const <String, Object?>{};
      if (rejectFullProgress && j.containsKey('progress')) {
        return _json(req, {'error': 'unsupported'}, status: 500);
      }
      progress[id] = j;
      // The real server answers a successful write with a plain "OK".
      req.response.statusCode = 200;
      req.response.write('OK');
      return req.response.close();
    }
    req.response.statusCode = 404;
    return req.response.close();
  }

  Future<void> _json(HttpRequest req, Object? body, {int status = 200}) async {
    req.response.statusCode = status;
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(body));
    await req.response.close();
  }
}

Map<String, Object?> _listItem(String id, String title, double duration) => {
  'id': id,
  'addedAt': 1700000000000,
  'media': {
    'metadata': {'title': title, 'authorName': 'Author $id'},
    'duration': duration,
  },
};

/// Three files of 1000 s each, two chapters (unsorted), a finished transcript and a
/// saved position 1500 s into the book (500 s into the second file).
Map<String, Object?> _itemOne() => {
  'id': 'item-1',
  'addedAt': 1700000000000,
  'media': {
    'metadata': {
      'title': 'Book One',
      'authorName': 'Author One',
      'narratorName': 'Narrator One',
      'seriesName': 'Series One',
    },
    'duration': 3000,
    'tracks': [
      _track('ino-0', 0, 1000, 'part-0.mp3'),
      _track('ino-1', 1000, 1000, 'part-1.mp3'),
      _track('ino-2', 2000, 1000, 'part-2.mp3'),
    ],
    'chapters': [
      {'start': 1500, 'end': 2000, 'title': 'Chapter 2'},
      {'start': 0, 'end': 1000, 'title': 'Chapter 1'},
    ],
  },
  'libraryFiles': [
    {
      'ino': 'ino-0',
      'metadata': {'relPath': 'part-0.mp3'},
    },
    {
      'ino': 'ino-1',
      'metadata': {'relPath': 'part-1.mp3'},
    },
    {
      'ino': 'ino-2',
      'metadata': {'relPath': 'part-2.mp3'},
    },
    {
      'ino': 'f1',
      'metadata': {'relPath': r'transcripts\index.json'},
    },
    {
      'ino': 'f2',
      'metadata': {'relPath': 'transcripts/chunk-000.json'},
    },
  ],
  'userMediaProgress': {
    'currentTime': 1500,
    'progress': 0.5,
    'isFinished': false,
  },
};

/// One file, no chapters, no transcript files and no progress.
Map<String, Object?> _itemTwo() => {
  'id': 'item-2',
  'addedAt': 1700000000000,
  'media': {
    'metadata': {'title': 'Book Two', 'authorName': 'Author Two'},
    'duration': 600,
    'tracks': [_track('ino-9', 0, 600, 'book.m4b')],
  },
  'libraryFiles': [
    {
      'ino': 'ino-9',
      'metadata': {'relPath': 'book.m4b'},
    },
  ],
};

Map<String, Object?> _track(
  String ino,
  double startOffset,
  double duration,
  String filename,
) => {
  'ino': ino,
  'startOffset': startOffset,
  'duration': duration,
  'title': filename,
  'metadata': {'filename': filename, 'duration': duration},
};
