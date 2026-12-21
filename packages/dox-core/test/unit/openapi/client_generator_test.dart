import 'package:dox_core/openapi/client/client_generator.dart';
import 'package:dox_core/openapi/client/client_language.dart';
import 'package:test/test.dart';

const String _refs = '#/components/schemas/';

Map<String, dynamic> _json(Map<String, dynamic> schema, [String? type]) {
  return <String, dynamic>{
    'description': 'ok',
    'content': <String, dynamic>{
      type ?? 'application/json': <String, dynamic>{'schema': schema},
    },
  };
}

Map<String, dynamic> _param(
  String name,
  String where,
  Map<String, dynamic> schema, {
  bool required = false,
}) {
  return <String, dynamic>{
    'name': name,
    'in': where,
    'required': required,
    'schema': schema,
  };
}

const Map<String, dynamic> _text = <String, dynamic>{'type': 'string'};
const Map<String, dynamic> _maybeText = <String, dynamic>{
  'type': <String>['string', 'null'],
};
const Map<String, dynamic> _user = <String, dynamic>{r'$ref': '${_refs}User'};

final Map<String, dynamic> _document = <String, dynamic>{
  'paths': <String, dynamic>{
    '/api/users': <String, dynamic>{
      'get': <String, dynamic>{
        'operationId': 'UserController.index',
        'summary': 'List users',
        'parameters': <dynamic>[
          _param('per_page', 'query', <String, dynamic>{'type': 'integer'}),
          _param('class', 'query', _text, required: true),
          _param('role', 'query', <String, dynamic>{
            'type': 'array',
            'items': <String, dynamic>{
              'type': 'string',
              'enum': <String>['admin', 'in-active', 'index'],
            },
          }),
        ],
        'responses': <String, dynamic>{
          '200': _json(<String, dynamic>{'type': 'array', 'items': _user}),
        },
      },
      'post': <String, dynamic>{
        'operationId': 'UserController.store',
        'requestBody': <String, dynamic>{
          'content': <String, dynamic>{
            'application/json': <String, dynamic>{
              'schema': <String, dynamic>{r'$ref': '${_refs}CreateUser'},
            },
          },
        },
        'responses': <String, dynamic>{'201': _json(_user)},
      },
    },
    r'/api/users/{id}/it`s-$x': <String, dynamic>{
      'patch': <String, dynamic>{
        'operationId': 'UserController.update',
        'parameters': <dynamic>[
          _param('id', 'path', <String, dynamic>{
            'type': 'integer',
          }, required: true),
        ],
        'requestBody': <String, dynamic>{
          'content': <String, dynamic>{
            'application/json': <String, dynamic>{
              'schema': <String, dynamic>{r'$ref': '${_refs}PatchUser'},
            },
          },
        },
        'responses': <String, dynamic>{'204': <String, dynamic>{}},
      },
    },
    '/files/{name}': <String, dynamic>{
      'get': <String, dynamic>{
        'operationId': 'FileController.default',
        'parameters': <dynamic>[_param('name', 'path', _text, required: true)],
        'responses': <String, dynamic>{
          '200': _json(<String, dynamic>{
            'type': 'string',
            'format': 'binary',
          }, 'application/octet-stream'),
        },
      },
      'post': <String, dynamic>{
        'operationId': 'FileController.upload',
        'parameters': <dynamic>[_param('name', 'path', _text, required: true)],
        'requestBody': <String, dynamic>{
          'content': <String, dynamic>{
            'multipart/form-data': <String, dynamic>{
              'schema': <String, dynamic>{r'$ref': '${_refs}ApiFile'},
            },
          },
        },
        'responses': <String, dynamic>{
          '200': _json(<String, dynamic>{
            'anyOf': <dynamic>[
              <String, dynamic>{
                'type': 'object',
                'properties': <String, dynamic>{'mode': _text, 'id': _text},
                'required': <String>['mode', 'id'],
              },
              <String, dynamic>{
                'type': 'object',
                'properties': <String, dynamic>{'mode': _text, 'url': _text},
                'required': <String>['mode', 'url'],
              },
            ],
          }),
        },
      },
    },
  },
  'components': <String, dynamic>{
    'schemas': <String, dynamic>{
      'User': <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'id': <String, dynamic>{'type': 'integer'},
          'full-name': _maybeText,
          'fullName': _maybeText,
          'hashCode': _maybeText,
          'created_at': <String, dynamic>{
            'type': 'string',
            'format': 'date-time',
          },
          'friends': <String, dynamic>{'type': 'array', 'items': _user},
          'meta': <String, dynamic>{'type': 'object'},
        },
        'required': <String>['id', 'created_at'],
      },
      'CreateUser': <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{'name': _text, 'bio': _maybeText},
        'required': <String>['name'],
      },
      'PatchUser': <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{'bio': _maybeText},
      },
      // the name of a class that the client has itself
      'ApiFile': <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'file': <String, dynamic>{'type': 'string', 'format': 'binary'},
        },
        'required': <String>['file'],
      },
    },
  },
};

void main() {
  group('ClientGenerator |', () {
    test('Dart', () {
      String code = ClientGenerator(_document).generate(ClientLanguage.dart);
      void has(String text) {
        expect(code, contains(text));
      }

      has('late final UsersApi users = UsersApi._(this);');
      has('Future<List<User>> index({int? perPage, required String classValue');
      has("inActive('in-active')");
      has("indexValue('index')");
      has('Future<User> store(CreateUser body) async {');
      has('Future<void> update(int id, PatchUser body) async {');
      has(r"'/api/users/${ApiBase._part(id)}/it`s-\$x'");
      // two keys that give one name, and a name that each class has
      has('final String? fullName;');
      has('final String? fullName2;');
      has('final String? hashCodeValue;');
      has('final DateTime createdAt;');
      has('final Map<String, Object?>? meta;');
      // only a PATCH tells `null` from no value
      has('final String? bio;');
      has('final ApiValue<String?>? bio;');
      has('Future<Uint8List> defaultValue(String name) async {');
      has('Future<FileUploadResponse> upload(String name, ApiFileValue body)');
      // a key that only one of the answers has
      has('required this.mode,');
      has('final String? url;');
    });

    test('TypeScript', () {
      String code = ClientGenerator(_document)
          .generate(ClientLanguage.typescript);
      void has(String text) {
        expect(code, contains(text));
      }

      has('readonly users = new UsersApi(this);');
      has('index(query: { per_page?: number; class: string; ');
      has('"admin" | "in-active" | "index"');
      has('store(body: CreateUser): Promise<User> {');
      has('update(id: number, body: PatchUser): Promise<void> {');
      has(r'`/api/users/${encodeURIComponent(id)}/it\`s-\$x`');
      has('"full-name"?: string | null;');
      has('created_at: string;');
      has('meta?: Record<string, unknown>;');
      has('defaultValue(name: string): Promise<Blob> {');
      has('url?: string;');
    });
  });
}
