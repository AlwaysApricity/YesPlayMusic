// The Audiobookshelf connection and shelf preferences, stored next to the app's other settings.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;

import '../state.dart';

class BooksSettings {
  const BooksSettings({
    this.server = '',
    this.token = '',
    this.username = '',
    this.libraryId = '',
    this.layout = 'spine',
    this.sort = 'recent',
    this.showMark = true,
    this.shelfId = '',
  });

  final String server, token, username;

  /// The library shown on the shelf; empty means the first book library.
  final String libraryId;

  /// Shelf layout: `spine` or `grid`.
  final String layout;

  /// Shelf order: `recent`, `title` or `author`.
  final String sort;

  /// Whether the transcript badge is drawn on a book's cover.
  final bool showMark;

  /// The book that was pulled out of the shelf; empty means the first one.
  final String shelfId;

  bool get configured => server.isNotEmpty && token.isNotEmpty;

  BooksSettings copyWith({
    String? server,
    String? token,
    String? username,
    String? libraryId,
    String? layout,
    String? sort,
    bool? showMark,
    String? shelfId,
  }) => BooksSettings(
    server: server ?? this.server,
    token: token ?? this.token,
    username: username ?? this.username,
    libraryId: libraryId ?? this.libraryId,
    layout: layout ?? this.layout,
    sort: sort ?? this.sort,
    showMark: showMark ?? this.showMark,
    shelfId: shelfId ?? this.shelfId,
  );

  Map<String, Object?> toJson() => {
    'server': server,
    'token': token,
    'username': username,
    'libraryId': libraryId,
    'layout': layout,
    'sort': sort,
    'showMark': showMark,
    'shelfId': shelfId,
  };

  factory BooksSettings.fromJson(Object? j) {
    final m = j is Map ? j.cast<String, Object?>() : const <String, Object?>{};
    String s(String k) => m[k] is String ? m[k] as String : '';
    return BooksSettings(
      server: s('server'),
      token: s('token'),
      username: s('username'),
      libraryId: s('libraryId'),
      layout: s('layout').isEmpty ? 'spine' : s('layout'),
      sort: s('sort').isEmpty ? 'recent' : s('sort'),
      showMark: m['showMark'] is bool ? m['showMark'] as bool : true,
      shelfId: s('shelfId'),
    );
  }

  static String get _file => p.join(AppState.supportDir(), 'books.json');

  static Future<BooksSettings> load() async {
    try {
      final f = File(_file);
      if (!await f.exists()) return const BooksSettings();
      return BooksSettings.fromJson(jsonDecode(await f.readAsString()));
    } catch (_) {
      return const BooksSettings();
    }
  }

  /// Best effort: a session must still work when the settings file can't be
  /// written (read-only profile, sandbox, full disk). Persisting is a
  /// convenience, not a requirement for being connected.
  Future<void> save() async {
    try {
      final f = File(_file);
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode(toJson()), flush: true);
    } catch (e) {
      debugPrint('books settings not saved: $e');
    }
  }

  static Future<void> clear() async {
    try {
      final f = File(_file);
      if (await f.exists()) await f.delete();
    } catch (_) {
      // Nothing to clear.
    }
  }
}
