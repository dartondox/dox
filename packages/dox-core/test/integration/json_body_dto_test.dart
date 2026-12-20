import 'dart:convert';

import 'package:dox_core/dox_core.dart';
import 'package:dox_http_client/dox_http_client.dart';
import 'package:test/test.dart';

import '../dtos/body.dto.dart';
import '../dtos/custom.dto.dart';
import '../utils/start_http_server.dart';
import 'requirements/config/app.dart';

final DoxHttpClient httpClient = DoxHttpClient();

const String _valid = '{"name":"Ann","count":2,"price":1,"words":["a"]}';

Future<DoxHttpClientResponse> _post(String path, String body) {
  return httpClient.post(
    Uri.parse('http://localhost:${Dox().server.httpServer.port}$path'),
    headers: <String, String>{'Content-Type': 'application/json'},
    body: body,
  );
}

class _Rename extends IDoxMiddleware {
  @override
  dynamic handle(IDoxRequest req) {
    (req as DoxRequest).body['name'] = 'Changed';
    return req;
  }
}

void main() {
  setUpAll(() async {
    await startHttpServer(config);
    Route.post('/all', (BodyAll dto) => <String, dynamic>{'name': dto.name});
    Route.post('/after', (DoxRequest req, BodyAll dto) async {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      return <String, dynamic>{
        'dto': dto.name,
        'body': req.body['name'],
        'input': req.input('count'),
        'kind': req.requestBody.kind.name,
      };
    });
    Route.post('/changed', <dynamic>[
      _Rename(),
      (BodyAll dto) => <String, dynamic>{'name': dto.name},
    ]);
    Route.post('/input', (DoxRequest req) {
      return <String, dynamic>{
        'input': req.input('name'),
        'has': req.has('count'),
        'all': req.all().length,
      };
    });
    Route.post('/confirmed', (BodyConfirmed dto) => dto.password);
    Route.post('/post', (CreatePost dto) => dto.slug);
  });

  tearDownAll(() async {
    httpClient.close();
    await Dox().server.close();
  });

  test('req.body still works after the DTO read the bytes', () async {
    DoxHttpClientResponse res = await _post('/after', _valid);
    expect(jsonDecode(res.body), <String, dynamic>{
      'dto': 'Ann',
      'body': 'Ann',
      'input': 2,
      'kind': 'json',
    });
  });

  test('the DTO sees a change that a middleware made in req.body', () async {
    DoxHttpClientResponse res = await _post('/changed', _valid);
    expect(jsonDecode(res.body), <String, dynamic>{'name': 'Changed'});
  });

  test('input(), has() and all() parse a body that is not read yet', () async {
    DoxHttpClientResponse res = await _post('/input', _valid);
    expect(jsonDecode(res.body), <String, dynamic>{
      'input': 'Ann',
      'has': true,
      'all': 4,
    });
  });

  test('bad JSON is a 400, also after a right object', () async {
    for (String body in <String>['{"name":', '$_valid x']) {
      DoxHttpClientResponse res = await _post('/all', body);
      expect(res.statusCode, 400);
      expect(res.body, contains('The body is not valid JSON'));
    }
  });

  test('a body that is no object is a 422', () async {
    for (String body in <String>['[]', 'null', '1']) {
      expect((await _post('/all', body)).statusCode, 422);
    }
  });

  test('errors keep the order of the fields, not of the body', () async {
    DoxHttpClientResponse res = await _post(
      '/all',
      '{"tags":[{"children":[]},{"name":"too long"}],"price":"x","name":1}',
    );
    expect(res.statusCode, 422);
    expect(
      (jsonDecode(res.body) as Map<String, dynamic>).entries.map(
        (MapEntry<String, dynamic> e) => '${e.key}: ${e.value}',
      ),
      <String>[
        'name: The name must be a string',
        'count: The total is required',
        'price: The price must be a number',
        'words: The words is required',
        'tags.0.name: Give the tag a name',
        'tags.1.name: The tag name may not be greater than 5 characters',
      ],
    );
  });

  test('a rule of the app runs one time, also when it fails', () async {
    Even.calls = 0;
    expect((await _post('/all', _valid)).statusCode, 200);
    expect(Even.calls, 1);
    DoxHttpClientResponse res = await _post(
      '/all',
      _valid.replaceFirst('2', '3'),
    );
    expect(jsonDecode(res.body), <String, dynamic>{
      'count': 'The total must be even',
    });
    expect(Even.calls, 2);
  });

  test('a rule can read the input of the body', () async {
    String code = _valid.replaceFirst('}', ',"code":"x"}');
    expect((await _post('/all', code)).statusCode, 422);
    code = code.replaceFirst('}', ',"level":"low"}');
    expect((await _post('/all', code)).statusCode, 200);
  });

  test('@Confirmed and async rules', () async {
    expect((await _post('/confirmed', '{"password":"a"}')).statusCode, 422);
    expect(
      (await _post(
        '/confirmed',
        '{"password":"a","password_confirmation":"a"}',
      )).body,
      'a',
    );
    expect((await _post('/post', '{"slug":"a"}')).body, 'a');
    expect(
      jsonDecode(
        (await _post(
          '/post',
          '{"slug":"a","handle":"taken","handles":["b","taken"]}',
        )).body,
      ),
      <String, dynamic>{
        'handle': 'The handle is taken',
        'handles.1': 'The handles is taken',
      },
    );
  });
}
