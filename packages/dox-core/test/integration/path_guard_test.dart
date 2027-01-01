import 'dart:convert';
import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:test/test.dart';

import '../utils/start_http_server.dart';
import '../utils/test_app_key.dart';

/// protects the admin area with a `pathIs` wildcard
dynamic adminGuard(DoxRequest req) {
  if (req.pathIs('admin/*')) return response('no entry').statusCode(401);
  return req;
}

String secret(DoxRequest req) => 'secret';

Future<void> secretMount(HttpRequest req) async {
  req.response.write('secret');
  await req.response.close();
}

class AdminRouter extends Router {
  @override
  void register() {
    Route.get('/admin/user/{name}', secret);
    Route.get('/open/{name}', secret);
    Route.group('/admin', () {
      Route.fallback(secret);
    });
    Route.mount('/admin/mount', secretMount, middleware: true);
  }
}

/// a raw request, because an HTTP client can change the path
Future<String> send(String path) async {
  Socket socket = await Socket.connect(
    'localhost',
    Dox().server.httpServer.port,
  );
  socket.write('GET $path HTTP/1.1\r\nhost: x\r\nconnection: close\r\n\r\n');
  await socket.flush();
  String answer = await utf8.decodeStream(socket);
  socket.destroy();
  return answer;
}

void main() {
  setUpAll(() async {
    await startHttpServer(
      AppConfig(
        appKey: testAppKey,
        serverPort: 0,
        totalIsolate: 1,
        globalMiddleware: <dynamic>[adminGuard],
        routers: <Router>[AdminRouter()],
      ),
    );
  });

  tearDownAll(() async {
    Route.unmount('/admin/mount');
    await Dox().server.close();
  });

  test('the routes answer when the guard does not stop them', () async {
    expect(await send('/open/a'), contains('secret'));
  });

  for (String end in <String>[
    'a',
    '%0a',
    '%0d',
    '%e2%80%a8',
    '%e2%80%a9',
    '%ff',
    'a%ffb',
    '%c3',
    '%0a%ff',
    '%',
    '%zz',
    '%ff/b/c',
  ]) {
    for (String start in <String>[
      '/admin/user/',
      '/admin/other/',
      '/admin/',
      '/admin/mount/',
      '//admin//',
      '/%61dmin/',
    ]) {
      test('$start$end does not get past the guard', () async {
        String answer = await send('$start$end');
        expect(answer, isNot(contains('secret')));
        expect(answer, startsWith('HTTP/1.1 4'));
      });
    }
  }
}
