// shelf on DoxHttpServer: bind the server, then give it to
// shelf_io.serveRequests. The shelf handlers and middleware do not change.
//
//   dart run example/shelf.dart
//   curl http://127.0.0.1:3000/hello/dox
import 'package:dox_http_server/dox_http_server.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

Future<void> main() async {
  DoxHttpServer server = await DoxHttpServer.bind(3000);
  Handler handler = const Pipeline()
      .addMiddleware(logRequests())
      .addHandler(hello);
  shelf_io.serveRequests(server, handler);
  print('Listening on http://127.0.0.1:${server.port}');
}

Response hello(Request request) {
  List<String> parts = request.url.pathSegments;
  String name = parts.length == 2 && parts.first == 'hello'
      ? parts.last
      : 'world';
  return Response.ok('Hello, $name');
}
