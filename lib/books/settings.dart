// The Audiobookshelf connection, stored next to the app's other settings.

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
  });

  final String server, token, username;

  /// The library shown on the shelf; empty means the first book library.
  final String libraryId;

  bool get configured => server.isNotEmpty && token.isNotEmpty;

  Map<String, Object?> toJson() => {
    'server': server,
    'token': token,
    'username': username,
    'libraryId': libraryId,
  };

  factory BooksSettings.fromJson(Object? j) {
    final m = j is Map ? j.cast<String, Object?>() : const <String, Object?>{};
    String s(String k) => m[k] is String ? m[k] as String : '';
    return BooksSettings(
      server: s('server'),
      token: s('token'),
      username: s('username'),
      libraryId: s('libraryId'),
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
