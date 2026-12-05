import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/books/abs_client.dart';

import 'fake_abs.dart';

void main() {
  late FakeAbs abs;
  late AbsClient client;

  setUp(() async {
    abs = await FakeAbs.start();
    client = AbsClient(server: abs.url, token: 'tk');
  });

  tearDown(() => abs.close());

  Matcher failsWith(AbsErrorKind kind) =>
      throwsA(isA<AbsException>().having((e) => e.kind, 'kind', kind));

  test('normalizeServer adds a scheme and drops trailing slashes', () {
    expect(AbsClient.normalizeServer('example.com'), 'http://example.com');
    expect(AbsClient.normalizeServer('  https://a.b/  '), 'https://a.b');
    expect(
      AbsClient.normalizeServer('http://192.168.1.10:13378//'),
      'http://192.168.1.10:13378',
    );
    expect(AbsClient.normalizeServer('HTTPS://a.b'), 'HTTPS://a.b');
    expect(AbsClient.normalizeServer('   '), '');
  });

  test('login returns the token, whichever field the server uses', () async {
    expect(
      await AbsClient.login(
        server: abs.url,
        username: 'reader',
        password: 'pw',
      ),
      'token-abc',
    );
    final body = abs.of('POST').single.json;
    expect(body['username'], 'reader');
    expect(body['password'], 'pw');

    abs.loginField = 'accessToken';
    expect(
      await AbsClient.login(
        server: abs.url,
        username: 'reader',
        password: 'pw',
      ),
      'token-abc',
    );
  });

  test('login fails when the answer carries no token', () async {
    abs.loginField = 'nothing';
    await expectLater(
      AbsClient.login(server: abs.url, username: 'reader', password: 'pw'),
      failsWith(AbsErrorKind.badResponse),
    );
  });

  test('libraries keeps every media type', () async {
    final libs = await client.libraries();
    expect([for (final l in libs) l.id], ['lib', 'pod']);
    expect(libs.first.isBook, isTrue);
    expect(libs.last.isBook, isFalse);
    expect(abs.of('GET').single.authorization, 'Bearer tk');
  });

  test('libraryItems follows pages until the server has no more', () async {
    final items = await client.libraryItems('lib');
    expect([for (final i in items) i['id']], ['item-1', 'item-2']);
    final reqs = abs.of('GET');
    expect(reqs.length, 1);
    // Pages count from 0 on the server; starting at 1 would skip the first hundred books.
    expect(reqs.single.query['page'], '0');
    expect(reqs.single.query['limit'], '100');
    expect(reqs.single.query['sort'], 'addedAt');
    expect(reqs.single.query['desc'], '1');
  });

  test('item asks for the expanded item and the user progress', () async {
    final j = await client.item('item-1');
    expect(j['id'], 'item-1');
    expect(abs.of('GET').single.query['expanded'], '1');
    expect(abs.of('GET').single.query['include'], 'progress');
    expect(j['userMediaProgress'], isNotNull);
  });

  test('progress is null when the user has none', () async {
    expect(await client.progress('item-1'), isNull);
  });

  test('progress reads what was written', () async {
    await client.updateProgress('item-1', currentTime: 42, duration: 100);
    final p = await client.progress('item-1');
    expect(p, isNotNull);
    expect(p!.currentTime, 42);
    expect(p.progress, closeTo(0.42, 1e-9));
    expect(p.isFinished, isFalse);
  });

  test('updateProgress sends the whole body', () async {
    await client.updateProgress('item-1', currentTime: 90, duration: 100);
    final body = abs.of('PATCH').single.json;
    expect(body['currentTime'], 90);
    expect(body['duration'], 100);
    expect(body['progress'], closeTo(0.9, 1e-9));
    expect(body['isFinished'], isFalse);
  });

  test(
    'updateProgress falls back to the position alone on older servers',
    () async {
      abs.rejectFullProgress = true;
      await client.updateProgress('item-1', currentTime: 90, duration: 100);
      final patches = abs.of('PATCH');
      expect(patches.length, 2);
      expect(patches.first.json.containsKey('progress'), isTrue);
      expect(patches.last.json, {'currentTime': 90});
    },
  );

  test('marks a book finished at its end', () async {
    await client.updateProgress('item-1', currentTime: 99.5, duration: 100);
    expect(abs.of('PATCH').single.json['isFinished'], isTrue);
  });

  test('maps the status codes to error kinds', () async {
    abs.failPath = '/api/libraries';
    abs.failStatus = 401;
    await expectLater(client.libraries(), failsWith(AbsErrorKind.unauthorized));
    abs.failStatus = 403;
    await expectLater(client.libraries(), failsWith(AbsErrorKind.unauthorized));
    abs.failStatus = 404;
    await expectLater(client.libraries(), failsWith(AbsErrorKind.notFound));
    abs.failStatus = 500;
    await expectLater(client.libraries(), failsWith(AbsErrorKind.server));
  });

  test('keeps the server message as the detail', () async {
    abs.failPath = '/api/libraries';
    abs.failStatus = 401;
    await expectLater(
      client.libraries(),
      throwsA(
        isA<AbsException>()
            .having((e) => e.kind, 'kind', AbsErrorKind.unauthorized)
            .having((e) => e.detail, 'detail', 'injected failure')
            .having((e) => e.status, 'status', 401),
      ),
    );
  });

  test('an answer that is not JSON is a bad response', () async {
    abs.brokenPath = '/api/libraries';
    await expectLater(client.libraries(), failsWith(AbsErrorKind.badResponse));
  });

  test('an unreachable server is a network error', () async {
    final dead = AbsClient(server: 'http://127.0.0.1:1', token: 'tk');
    await expectLater(dead.libraries(), failsWith(AbsErrorKind.network));
  });

  test('the cover URL carries the token, the audio stream a header', () {
    expect(
      client.coverUrl('item-1'),
      '${abs.url}/api/items/item-1/cover?token=tk',
    );
    final s = client.audioStream('item-1', 'ino-0', type: 'mp3');
    expect(s.url, '${abs.url}/api/items/item-1/file/ino-0');
    expect(s.type, 'mp3');
    expect(s.headers['Authorization'], 'Bearer tk');
  });

  test('the cover URL escapes a token that needs it', () {
    final odd = AbsClient(server: abs.url, token: 'a b&c');
    expect(odd.coverUrl('x'), '${abs.url}/api/items/x/cover?token=a+b%26c');
  });
}
