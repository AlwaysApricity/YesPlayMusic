// Audiobookshelf REST client: sign-in, libraries, items, progress and audio URLs.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../music/models.dart';
import '../net/proxy.dart';
import 'models.dart';

enum AbsErrorKind { network, unauthorized, notFound, server, badResponse }

class AbsException implements Exception {
  const AbsException(this.kind, {this.detail = '', this.status = 0});

  final AbsErrorKind kind;

  /// The server's or the operating system's own text, shown as-is.
  final String detail;
  final int status;
}

/// Talks to one Audiobookshelf server with one user's token.
class AbsClient {
  AbsClient({required String server, required this.token})
    : server = normalizeServer(server) {
    // One client for the whole session: keep-alive saves a handshake per file,
    // which matters when a long book needs a hundred transcript chunks.
    _http.connectionTimeout = const Duration(seconds: 15);
    final proxy = systemProxy();
    if (proxy != null) _http.findProxy = proxy.findProxy;
  }

  final String server;
  final String token;

  final HttpClient _http = HttpClient();

  /// Releases the sockets; the client can't be used afterwards. Graceful, so a
  /// progress write already in flight still completes.
  void close() => _http.close();

  static const _timeout = Duration(seconds: 30);
  static const _pageSize = 100;

  /// Adds a scheme when missing and drops trailing slashes.
  static String normalizeServer(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return '';
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(s)) {
      s = 'http://$s';
    }
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  /// Signs in with a user name and password and returns the user's API token.
  static Future<String> login({
    required String server,
    required String username,
    required String password,
  }) async {
    final c = AbsClient(server: server, token: '');
    try {
      final j = await c._request(
        'POST',
        '/login',
        body: {'username': username, 'password': password},
      );
      final m = j is Map
          ? j.cast<String, Object?>()
          : const <String, Object?>{};
      // The token sits on the user object; answers that put it at the top level still work.
      final u = m['user'];
      final um = u is Map
          ? u.cast<String, Object?>()
          : const <String, Object?>{};
      final token =
          '${um['token'] ?? um['accessToken'] ?? m['token'] ?? m['accessToken'] ?? ''}';
      if (token.isEmpty) throw const AbsException(AbsErrorKind.badResponse);
      return token;
    } finally {
      c.close();
    }
  }

  Future<List<AbsLibrary>> libraries() async {
    final j = await _request('GET', '/api/libraries');
    final list = j is Map ? j['libraries'] : j;
    return [
      if (list is List)
        for (final x in list)
          if (x is Map) AbsLibrary.fromJson(x.cast<String, Object?>()),
    ];
  }

  /// Every item of a library, following pages until the server has no more.
  Future<List<Map<String, Object?>>> libraryItems(String libraryId) async {
    final out = <Map<String, Object?>>[];
    // The server counts pages from 0.
    for (var page = 0; page <= 50; page++) {
      final j = await _request(
        'GET',
        '/api/libraries/$libraryId/items',
        query: {
          'limit': '$_pageSize',
          'page': '$page',
          'sort': 'addedAt',
          'desc': '1',
        },
      );
      if (j is! Map) break;
      final results = j['results'];
      if (results is! List || results.isEmpty) break;
      for (final x in results) {
        if (x is Map) out.add(x.cast<String, Object?>());
      }
      final total = j['total'];
      if (total is num && out.length >= total) break;
      if (results.length < _pageSize) break;
    }
    return out;
  }

  /// One item with its files, tracks, chapters and the user's progress.
  Future<Map<String, Object?>> item(String id) async {
    // The server leaves the user's progress out unless it is asked for.
    final j = await _request(
      'GET',
      '/api/items/$id',
      query: {'expanded': '1', 'include': 'progress'},
    );
    if (j is! Map) throw const AbsException(AbsErrorKind.badResponse);
    return j.cast<String, Object?>();
  }

  Future<AbsProgress?> progress(String id) async {
    try {
      final j = await _request('GET', '/api/me/progress/$id');
      return j is Map ? AbsProgress.fromJson(j.cast<String, Object?>()) : null;
    } on AbsException catch (e) {
      if (e.kind == AbsErrorKind.notFound) return null;
      rethrow;
    }
  }

  /// Writes the user's position in a book (seconds from the start of the book).
  Future<void> updateProgress(
    String id, {
    required double currentTime,
    required double duration,
  }) async {
    final progress = duration > 0
        ? (currentTime / duration).clamp(0.0, 1.0)
        : 0.0;
    final body = {
      'currentTime': currentTime,
      'duration': duration,
      'progress': progress,
      'isFinished': duration > 0 && currentTime >= duration - 1,
    };
    try {
      // The server answers with a plain "OK", so the body isn't parsed.
      await _request('PATCH', '/api/me/progress/$id', body: body, parse: false);
    } on AbsException catch (e) {
      // Older servers only accept the position; the stored duration stays as it is.
      if (e.kind != AbsErrorKind.server) rethrow;
      await _request(
        'PATCH',
        '/api/me/progress/$id',
        body: {'currentTime': currentTime},
        parse: false,
      );
    }
  }

  /// Cover URL for the app's image loader, which can't send headers.
  String coverUrl(String id) =>
      '$server/api/items/$id/cover?token=${Uri.encodeQueryComponent(token)}';

  /// One library file as JSON: `transcripts/index.json`, a chunk, and so on.
  Future<Map<String, Object?>> file(String itemId, String ino) async {
    final j = await _request('GET', '/api/items/$itemId/file/$ino');
    if (j is! Map) throw const AbsException(AbsErrorKind.badResponse);
    return j.cast<String, Object?>();
  }

  /// Direct-play URL of one audio file; the player sends the token as a header.
  AudioStream audioStream(String itemId, String ino, {String type = ''}) =>
      AudioStream(
        url: '$server/api/items/$itemId/file/$ino',
        type: type,
        headers: {'Authorization': 'Bearer $token'},
      );

  Uri _uri(String path, Map<String, String>? query) {
    final base = Uri.parse('$server$path');
    if (query == null || query.isEmpty) return base;
    return base.replace(queryParameters: {...base.queryParameters, ...query});
  }

  Future<Object?> _request(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    bool parse = true,
  }) async {
    try {
      final req = await _http
          .openUrl(method, _uri(path, query))
          .timeout(_timeout);
      if (token.isNotEmpty) {
        req.headers.set('Authorization', 'Bearer $token');
      }
      req.headers.set('Accept', 'application/json');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close().timeout(_timeout);
      final text = await res.transform(utf8.decoder).join().timeout(_timeout);
      final status = res.statusCode;
      if (status == 401 || status == 403) {
        throw AbsException(
          AbsErrorKind.unauthorized,
          detail: _serverText(text),
          status: status,
        );
      }
      if (status == 404) {
        throw AbsException(
          AbsErrorKind.notFound,
          detail: _serverText(text),
          status: status,
        );
      }
      if (status < 200 || status >= 300) {
        throw AbsException(
          AbsErrorKind.server,
          detail: _serverText(text),
          status: status,
        );
      }
      if (!parse || text.trim().isEmpty) return null;
      try {
        return jsonDecode(text);
      } catch (_) {
        throw const AbsException(AbsErrorKind.badResponse);
      }
    } on AbsException {
      rethrow;
    } on TimeoutException {
      throw AbsException(AbsErrorKind.network, detail: '$method $path');
    } on SocketException catch (e) {
      throw AbsException(AbsErrorKind.network, detail: e.message);
    } on HttpException catch (e) {
      throw AbsException(AbsErrorKind.network, detail: e.message);
    } on FormatException {
      throw const AbsException(AbsErrorKind.badResponse);
    }
  }

  static String _serverText(String body) {
    try {
      final j = jsonDecode(body);
      if (j is Map) {
        final v = j['error'] ?? j['message'];
        if (v is String && v.isNotEmpty) return v;
      }
    } catch (_) {
      // Not JSON: fall through to the raw text.
    }
    final flat = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    return flat.length > 200 ? '${flat.substring(0, 200)}…' : flat;
  }
}
