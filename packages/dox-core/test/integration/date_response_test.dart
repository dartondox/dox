import 'dart:convert';

import 'package:dox_core/dox_core.dart';
import 'package:dox_http_client/dox_http_client.dart';
import 'package:test/test.dart';

import '../utils/start_http_server.dart';
import 'requirements/config/app.dart';

final DoxHttpClient httpClient = DoxHttpClient();

String get baseUrl => 'http://localhost:${Dox().server.httpServer.port}';

void main() {
  group('Http |', () {
    setUpAll(() async {
      await startHttpServer(config);
    });

    tearDownAll(() async {
      httpClient.close();
      await Dox().server.close();
    });

    test('date response', () async {
      Route.get('/date/response', (DoxRequest req) {
        return DateTime(2023);
      });

      /// response DateTime
      Uri url = Uri.parse('$baseUrl/date/response');
      DoxHttpClientResponse res = await httpClient.get(url);
      expect(res.statusCode, 200);
      expect(res.body, '2023-01-01T00:00:00.000');
    });

    test('date response', () async {
      Route.get('/date/response/json', (DoxRequest req) {
        return <String, dynamic>{'date': DateTime(2023)};
      });

      /// response DateTime in json
      Uri url2 = Uri.parse('$baseUrl/date/response/json');
      DoxHttpClientResponse res2 = await httpClient.get(url2);
      Map<String, dynamic> data = jsonDecode(res2.body);
      expect(res2.statusCode, 200);
      expect(data['date'], '2023-01-01T00:00:00.000');
    });
  });
}
