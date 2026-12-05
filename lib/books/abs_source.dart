// Audiobookshelf as a music source. The Books pages do their own browsing, so the player
// needs playback (stream) from it, and the transcript of the playing book as lyrics.

import '../l10n/l10n.dart';
import '../music/models.dart';
import '../music/source.dart';
import 'abs_client.dart';

class AbsSource extends Source {
  AbsSource(this.client, this.typeOf, this.lyricsFor);

  /// The source id ([Source.id]); a static, since `Source` already has an instance `id`.
  static const sourceId = 'abs';

  final AbsClient client;

  /// File extension (mp3, m4b…) of one book file, used as the stream type.
  final String Function(String itemId, String ino) typeOf;

  /// The transcript of a book, already shifted to the time of the given file.
  final Future<Lyrics> Function(String itemId, String ino) lyricsFor;

  @override
  SourceInfo get info => const SourceInfo(id: sourceId, name: 'Audiobookshelf');

  @override
  Set<String> get ops => const {Op.stream, Op.lyrics};

  /// Book files are huge and already on the server's disk: never download them into the
  /// audio cache, which is meant for songs.
  @override
  bool get cachesAudio => false;

  /// [id] is `<item id>:<file inode>`.
  @override
  Future<AudioStream> stream(String id, {String quality = 'high'}) async {
    final i = id.lastIndexOf(':');
    if (i <= 0) {
      throw SourceError(SourceErrorKind.unavailable, L.booksErrBadTrack);
    }
    final itemId = id.substring(0, i), ino = id.substring(i + 1);
    return client.audioStream(itemId, ino, type: typeOf(itemId, ino));
  }

  @override
  Future<Lyrics> lyrics(String id) async {
    final i = id.lastIndexOf(':');
    if (i <= 0) return const Lyrics();
    return lyricsFor(id.substring(0, i), id.substring(i + 1));
  }
}
