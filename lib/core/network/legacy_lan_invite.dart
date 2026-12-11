import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// A browser invitation scoped to a fresh, local LAN session.
class LegacyLanInvite {
  LegacyLanInvite(InternetAddress address, int port)
      : url = Uri(
          scheme: 'http',
          host: address.address,
          port: port,
          path: '/play/${_makeToken()}/',
        );

  final Uri url;

  static String _makeToken() {
    final random = Random.secure();
    return base64Url.encode(List<int>.generate(24, (_) => random.nextInt(256)));
  }

  String? _singleHeader(HttpRequest request, String name) {
    final values = request.headers[name];
    return values?.length == 1 ? values!.single : null;
  }

  Future<void> handle(
    HttpRequest request, {
    required String Function() html,
    required void Function(WebSocket) onSocket,
    Map<String, Object> Function()? manifest,
  }) async {
    final response = request.response;
    response.headers
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('X-Frame-Options', 'DENY');
    final path = request.uri.path;
    if (request.method != 'GET' ||
        request.uri.hasQuery ||
        _singleHeader(request, HttpHeaders.hostHeader) != url.authority) {
      response.statusCode = HttpStatus.notFound;
    } else if (path == '${url.path}ws') {
      if (_singleHeader(request, 'origin') != url.origin ||
          !WebSocketTransformer.isUpgradeRequest(request)) {
        response.statusCode = HttpStatus.forbidden;
      } else {
        final WebSocket socket;
        try {
          socket = await WebSocketTransformer.upgrade(request);
        } on Object {
          response.statusCode = HttpStatus.badRequest;
          await response.close();
          return;
        }
        onSocket(socket);
        return;
      }
    } else if (path == url.path) {
      response.headers.contentType = ContentType.html;
      response.write(html());
    } else if (path == '${url.path}manifest.json' && manifest != null) {
      response.headers.contentType =
          ContentType('application', 'manifest+json', charset: 'utf-8');
      response.write(jsonEncode(manifest()));
    } else {
      response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  }
}
