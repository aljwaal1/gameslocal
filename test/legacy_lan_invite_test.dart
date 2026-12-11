import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/network/legacy_lan_invite.dart';

void main() {
  test('each room generates a fresh local, queryless invitation', () {
    final a = LegacyLanInvite(InternetAddress.loopbackIPv4, 28811);
    final b = LegacyLanInvite(InternetAddress.loopbackIPv4, 28811);
    expect(a.url.origin, b.url.origin);
    expect(a.url.path, matches(r'^/play/[a-zA-Z0-9_-]{32}/$'));
    expect(a.url.hasQuery, isFalse);
    expect(a.url.path, isNot(b.url.path));
  });

  test('room page, scoped manifest and same-origin WebSocket work together',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final invite = LegacyLanInvite(server.address, server.port);
    server.listen(
      (request) => invite.handle(
        request,
        html: () => '<html lang="ar"><body>غرفة محلية</body></html>',
        onSocket: (socket) {
          socket.listen((_) {});
          socket.add('joined');
        },
        manifest: () => {'start_url': './', 'scope': './'},
      ),
    );
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final response = await (await client.getUrl(invite.url)).close();
    expect(response.statusCode, HttpStatus.ok);
    expect(response.headers.value('referrer-policy'), 'no-referrer');
    expect(response.headers.value(HttpHeaders.cacheControlHeader), 'no-store');
    expect(
        await response.transform(utf8.decoder).join(), contains('غرفة محلية'));

    final manifest =
        await (await client.getUrl(invite.url.resolve('manifest.json')))
            .close();
    expect(jsonDecode(await manifest.transform(utf8.decoder).join()), {
      'start_url': './',
      'scope': './',
    });

    final socket = await WebSocket.connect(
      invite.url.resolve('ws').replace(scheme: 'ws').toString(),
      headers: {'Origin': invite.url.origin},
    );
    addTearDown(socket.close);
    expect(await socket.first, 'joined');
  });
}
