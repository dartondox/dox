import 'package:dox_core/openapi/client/client_generator.dart';
import 'package:dox_core/openapi/client/client_language.dart';
import 'package:dox_core/openapi/client/client_model.dart';
import 'package:dox_core/openapi/client/client_reader.dart';
import 'package:dox_core/openapi/client/client_words.dart';
import 'package:dox_core/openapi/client/dart_client_runtime.dart';
import 'package:dox_core/openapi/client/typescript_client_runtime.dart';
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
      has(r'`/api/users/${ApiBase.part(id)}/it\`s-\$x`');
      has('"full-name"?: string | null;');
      has('created_at: string;');
      has('meta?: Record<string, unknown>;');
      has('defaultValue(name: string): Promise<Blob> {');
      has('url?: string;');
    });
  });

  group('ClientGenerator regressions |', _regressions);
}

Map<String, dynamic> _app(
  Map<String, dynamic> paths, [
  Map<String, dynamic> schemas = const <String, dynamic>{},
]) {
  return <String, dynamic>{
    'paths': paths,
    'components': <String, dynamic>{'schemas': schemas},
  };
}

Map<String, dynamic> _get(
  String id,
  Map<String, dynamic> responses, {
  List<dynamic> params = const <dynamic>[],
}) {
  return <String, dynamic>{
    'get': <String, dynamic>{
      'operationId': id,
      'parameters': params,
      'responses': responses,
    },
  };
}

Map<String, dynamic> _obj(Map<String, dynamic> properties) {
  return <String, dynamic>{
    'type': 'object',
    'properties': properties,
    'required': properties.keys.toList(),
  };
}

String _dart(Map<String, dynamic> doc) {
  return ClientGenerator(doc).generate(ClientLanguage.dart);
}

String _ts(Map<String, dynamic> doc) {
  return ClientGenerator(doc).generate(ClientLanguage.typescript);
}

/// the capital words of [code] that are not in comments or strings
Set<String> _capitals(String code) {
  String plain = code
      .replaceAll(RegExp(r"'(?:\\.|[^'\\\n])*'"), "''")
      .replaceAll(RegExp(r'`(?:\\.|[^`\\])*`'), '``')
      .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
      .replaceAll(RegExp(r'//[^\n]*'), '')
      // `http.Client` has its own name space, `T` is a type argument and
      // `Accept` is the key of a header
      .replaceAll(RegExp(r'\bhttp\.[A-Z]\w*|\bAccept\b'), '')
      .replaceAll(RegExp(r'\bT\b'), '');
  return <String>{
    for (RegExpMatch m in RegExp(r'\b[A-Z][A-Za-z0-9_]*').allMatches(plain))
      m.group(0)!,
  };
}

void _regressions() {
  test('TypeScript: a query that is not given may be undefined', () {
    // else the file does not compile with `exactOptionalPropertyTypes`
    String code = ClientGenerator(_document)
        .generate(ClientLanguage.typescript);
    expect(code, contains('query?: object | undefined;'));
  });

  Map<String, dynamic> text200 = _json(_text, 'application/json');

  test('every public member of the runtime is a reserved name', () {
    // a group or a method with such a name would hide a member
    RegExp ts = RegExp(
      r'^  (?! )(?:(?:readonly|async) )*([a-z]\w*)\s*[(<:]',
      multiLine: true,
    );
    RegExp dart = RegExp(
      r'^  (?! )(?:(?:final|late) )*(?:[\w<>?, ]+ )?([a-z]\w*)\s*(?:\(|;| =)',
      multiLine: true,
    );
    String tsBase = typescriptClientRuntime.substring(
      typescriptClientRuntime.indexOf('export class ApiBase'),
    );
    String dartBase = dartClientRuntime.substring(
      dartClientRuntime.indexOf('class ApiBase'),
    );
    for (String code in <String>[tsBase, dartBase]) {
      Pattern pattern = code == tsBase ? ts : dart;
      Set<String> names = <String>{
        for (Match m in pattern.allMatches(code)) m.group(1)!,
      };
      expect(names, isNotEmpty);
      expect(names.difference(ClientWords.api), isEmpty);
    }
  });

  test('a group is never named like a member of the runtime', () {
    Map<String, dynamic> doc = _app(<String, dynamic>{
      '/search': _get('SearchController.index', <String, dynamic>{
        '200': text200,
      }),
      '/form': _get('FormController.index', <String, dynamic>{'200': text200}),
      '/content': _get('ContentController.index', <String, dynamic>{
        '200': text200,
      }),
      '/send': _get('SendController.index', <String, dynamic>{'200': text200}),
    });
    String code = _ts(doc);
    expect(code, contains('readonly search = new SearchApi(this);'));
    expect(code, contains('readonly form = new FormApi(this);'));
    expect(code, contains('readonly content = new ContentApi(this);'));
    expect(code, contains('readonly sendValue = new SendValueApi(this);'));
    expect(code, isNot(contains('private search(')));
    expect(code, isNot(contains('private form(')));
    expect(code, isNot(contains('private content(')));
  });

  test('a field, an argument and a method can not be a type of Dart', () {
    Map<String, dynamic> doc = _app(
      <String, dynamic>{
        '/n': _get(
          'NumController.int',
          <String, dynamic>{
            '200': _json(<String, dynamic>{r'$ref': '${_refs}Holder'}),
          },
          params: <dynamic>[
            _param('bool', 'query', <String, dynamic>{'type': 'boolean'}),
            _param('dynamic', 'query', _text),
          ],
        ),
      },
      <String, dynamic>{
        'Holder': <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{
            'num': <String, dynamic>{'type': 'integer'},
            'int': <String, dynamic>{'type': 'integer'},
            'double': <String, dynamic>{'type': 'number'},
            'bool': <String, dynamic>{'type': 'boolean'},
            'dynamic': _text,
          },
        },
      },
    );
    String code = _dart(doc);
    expect(code, contains('Future<Holder> intValue({'));
    expect(code, contains('bool? boolValue'));
    expect(code, contains('String? dynamicValue'));
    expect(code, contains('final int? numValue;'));
    expect(code, contains('final int? intValue;'));
    expect(code, contains('final double? doubleValue;'));
    expect(code, contains('final bool? boolValue;'));
    expect(code, contains('final String? dynamicValue;'));
  });

  test('null stays when inline objects are merged', () {
    Map<String, dynamic> maybe = <String, dynamic>{
      'type': <String>['object', 'null'],
      'properties': <String, dynamic>{'a': _text},
    };
    Map<String, dynamic> other = _obj(<String, dynamic>{'b': _text});
    Map<String, dynamic> doc = _app(<String, dynamic>{
      '/a': _get('MetaController.one', <String, dynamic>{
        '200': _json(_obj(<String, dynamic>{'meta': maybe})),
        '201': _json(_obj(<String, dynamic>{'meta': other})),
      }),
    });
    expect(_dart(doc), matches(RegExp(r'final \w+\? meta;')));
    expect(_ts(doc), contains('meta: MetaOneResponseMeta | null;'));
    // the other order
    doc = _app(<String, dynamic>{
      '/a': _get('MetaController.one', <String, dynamic>{
        '200': _json(_obj(<String, dynamic>{'meta': other})),
        '201': _json(_obj(<String, dynamic>{'meta': maybe})),
      }),
    });
    expect(_dart(doc), matches(RegExp(r'final \w+\? meta;')));
  });

  test('a nullable map and a map are one nullable map', () {
    Map<String, dynamic> map = <String, dynamic>{
      'type': 'object',
      'additionalProperties': <String, dynamic>{'type': 'integer'},
    };
    Map<String, dynamic> maybe = <String, dynamic>{
      ...map,
      'type': <String>['object', 'null'],
    };
    Map<String, dynamic> doc = _app(<String, dynamic>{
      '/a': _get('MapController.one', <String, dynamic>{
        '200': _json(maybe),
        '201': _json(map),
      }),
    });
    expect(_dart(doc), contains('Future<Map<String, int>?> one()'));
    expect(_ts(doc), contains('Promise<Record<string, number> | null>'));
  });

  test('a text answer is not decoded, and an empty one is a text', () {
    Map<String, dynamic> doc = _app(<String, dynamic>{
      '/t': _get('TextController.one', <String, dynamic>{'200': text200}),
      '/n': _get('TextController.two', <String, dynamic>{
        '200': text200,
        '204': <String, dynamic>{},
      }),
      '/j': _get('TextController.three', <String, dynamic>{
        '200': _json(_obj(<String, dynamic>{'a': _text})),
      }),
    });
    String dart = _dart(doc);
    expect(dart, contains('Future<String> one() async {'));
    expect(dart, contains('return await _api._text(\'GET\', \'/t\');'));
    expect(dart, contains('return await _api._text(\'GET\', \'/n\');'));
    expect(dart, contains('await _api._send(\'GET\', \'/j\');'));
    String ts = _ts(doc);
    expect(ts, contains("'GET', `/t`, { text: true }"));
    expect(ts, contains("'GET', `/n`, { text: true }"));
    expect(ts, isNot(contains('`/j`, { text: true }')));
  });

  test('a 204 has no answer, whatever the document says', () {
    Map<String, dynamic> doc = _app(<String, dynamic>{
      '/a': _get('NoneController.one', <String, dynamic>{
        '204': _json(_obj(<String, dynamic>{'a': _text})),
      }),
    });
    expect(_dart(doc), contains('Future<void> one() async {'));
    expect(_ts(doc), contains('Promise<void>'));
  });

  test('a nested value is sent with bracket keys', () {
    String dart = _dart(_document);
    expect(dart, contains(r"'$key[${item.key}]'"));
    expect(dart, contains(r"'$key[$i]' : '$key[]'"));
    expect(dart, isNot(contains('jsonEncode(part)')));
    String ts = _ts(_document);
    expect(ts, contains(r'`${key}[${name}]`'));
    expect(ts, contains(r'`${key}[${i}]` : `${key}[]`'));
    expect(ts, isNot(contains('JSON.stringify(item)')));
  });

  test('a name of the generated file is a reserved class name', () {
    Map<String, dynamic> schemas = <String, dynamic>{
      for (String name in <String>[
        'Api',
        'ApiCall',
        'ApiOptions',
        'MapEntry',
        'RegExp',
        'FormatException',
      ])
        name: _obj(<String, dynamic>{'id': _text}),
    };
    Map<String, dynamic> doc = _app(<String, dynamic>{
      '/a': _get('AController.one', <String, dynamic>{
        '200': _json(<String, dynamic>{
          'anyOf': <dynamic>[
            for (String name in schemas.keys)
              <String, dynamic>{r'$ref': '$_refs$name'},
          ],
        }),
      }),
    }, schemas);
    String dart = _dart(doc);
    expect(dart, contains('class ApiValueValue {'));
    expect(dart, contains('class ApiCallValue {'));
    expect(dart, contains('class MapEntryValue {'));
    expect(dart, contains('class RegExpValue {'));
    expect(dart, contains('class FormatExceptionValue {'));
    expect(_ts(doc), contains('export interface ApiOptionsValue {'));
  });

  test('every capital word of a client is a name that is not used', () {
    Map<String, dynamic> doc = <String, dynamic>{
      ..._document,
      'paths': <String, dynamic>{
        ...(_document['paths'] as Map<String, dynamic>),
        '/more': <String, dynamic>{
          ..._get('MoreController.one', <String, dynamic>{
            '200': _json(<String, dynamic>{
              'type': 'object',
              'additionalProperties': <String, dynamic>{
                'type': 'array',
                'items': _user,
              },
            }),
            '204': <String, dynamic>{},
          }),
          'post': <String, dynamic>{
            'operationId': 'MoreController.two',
            'requestBody': <String, dynamic>{
              'content': <String, dynamic>{
                'multipart/form-data': <String, dynamic>{
                  'schema': <String, dynamic>{r'$ref': '${_refs}ApiFile'},
                },
              },
            },
            'responses': <String, dynamic>{'200': _json(_text)},
          },
        },
      },
    };
    ClientModel model = ClientReader(doc).read();
    Set<String> own = <String>{
      for (ClientGroup group in model.groups) group.className,
      ...model.objects.keys,
      ...model.choices.keys,
    };
    for (String code in <String>[_dart(doc), _ts(doc)]) {
      Set<String> unknown = _capitals(code)
          .difference(own)
          .difference(ClientWords.classes);
      expect(unknown, isEmpty);
    }
  });

  test('a line end of a text does not end the comment or the string', () {
    Map<String, dynamic> doc = _app(<String, dynamic>{
      '/a': <String, dynamic>{
        'get': <String, dynamic>{
          'operationId': 'LineController.one',
          'summary': 'one\rexit();\u2028two\u2029three',
          'parameters': <dynamic>[
            _param('q', 'query', <String, dynamic>{
              'type': 'string',
              'enum': <String>['a\rb'],
            }),
          ],
          'responses': <String, dynamic>{'200': text200},
        },
      },
    });
    String dart = _dart(doc);
    expect(dart, isNot(contains('\r')));
    expect(dart, contains('/// one\n  /// exit();'));
    expect(dart, contains(r"aB('a\rb')"));
    String ts = _ts(doc);
    expect(ts, isNot(contains('\r')));
    expect(ts, isNot(contains('\u2028')));
    expect(ts, isNot(contains('\u2029')));
    expect(ts, contains('* exit();'));
  });

  test('a path value that is not a part of a path is refused', () {
    expect(dartClientRuntime, contains('throw ArgumentError.value('));
    expect(typescriptClientRuntime, contains("text === '..'"));
    expect(_ts(_document), contains(r'${ApiBase.part(id)}'));
  });

  test('an object with an object with a file has no fromJson', () {
    Map<String, dynamic> doc = _app(
      <String, dynamic>{
        '/a': <String, dynamic>{
          'post': <String, dynamic>{
            'operationId': 'UpController.one',
            'requestBody': <String, dynamic>{
              'content': <String, dynamic>{
                'multipart/form-data': <String, dynamic>{
                  'schema': <String, dynamic>{r'$ref': '${_refs}Outer'},
                },
              },
            },
            'responses': <String, dynamic>{'204': <String, dynamic>{}},
          },
        },
      },
      <String, dynamic>{
        'Outer': _obj(<String, dynamic>{
          'in': <String, dynamic>{r'$ref': '${_refs}In'},
        }),
        // an object that holds itself
        'In': _obj(<String, dynamic>{
          'file': <String, dynamic>{'type': 'string', 'format': 'binary'},
          'back': <String, dynamic>{r'$ref': '${_refs}Outer'},
        }),
      },
    );
    String code = _dart(doc);
    expect(code, contains('class Outer {'));
    expect(code, isNot(contains('.fromJson(')));
  });

  test('a schema that holds itself, and a content with no schema', () {
    Map<String, dynamic> doc = _app(
      <String, dynamic>{
        '/a': _get('LoopController.one', <String, dynamic>{
          '200': _json(<String, dynamic>{r'$ref': '${_refs}Tree'}),
        }),
        '/b': _get('LoopController.two', <String, dynamic>{
          '200': <String, dynamic>{
            'content': <String, dynamic>{
              'application/json': <String, dynamic>{},
            },
          },
        }),
      },
      <String, dynamic>{
        'Tree': <String, dynamic>{
          'type': 'object',
          'additionalProperties': <String, dynamic>{r'$ref': '${_refs}Tree'},
        },
      },
    );
    expect(_dart(doc), contains('Future<Map<String, Object?>> one()'));
    expect(_dart(doc), contains('Future<Object?> two()'));
    expect(_ts(doc), contains('Promise<Record<string, unknown>>'));
  });

  test('a class of an answer keeps the whole JSON', () {
    Map<String, dynamic> doc = _app(
      <String, dynamic>{
        '/a': _get('RawController.one', <String, dynamic>{
          '200': _json(<String, dynamic>{r'$ref': '${_refs}Shown'}),
        }),
        '/b': <String, dynamic>{
          'post': <String, dynamic>{
            'operationId': 'RawController.two',
            'requestBody': <String, dynamic>{
              'content': <String, dynamic>{
                'application/json': <String, dynamic>{
                  'schema': <String, dynamic>{r'$ref': '${_refs}Sent'},
                },
              },
            },
            'responses': <String, dynamic>{'204': <String, dynamic>{}},
          },
        },
      },
      <String, dynamic>{
        // a field `json` keeps working
        'Shown': _obj(<String, dynamic>{'json': _text, 'id': _text}),
        'Sent': _obj(<String, dynamic>{'id': _text}),
      },
    );
    String code = _dart(doc);
    expect(code, contains('this.json = const <String, dynamic>{},'));
    expect(code, contains('final Map<String, dynamic> json;'));
    expect(code, contains('json: json,'));
    expect(code, contains('jsonValue: json[\'json\'] as String,'));
    expect(code, contains('final String jsonValue;'));
    // the raw JSON is not sent
    expect(RegExp(r"'json':").hasMatch(code), isTrue);
    expect(
      code,
      isNot(contains('json: json,\n    );\n  }\n\n  final String id')),
    );
    String sent = code.substring(code.indexOf('class Sent {'));
    expect(
      sent.substring(0, sent.indexOf('\n}\n')),
      isNot(contains('dynamic> json;')),
    );
    // TypeScript objects have every key
    expect(_ts(doc), isNot(contains('this.json')));
  });

  test('an enum value that the client does not know is not an error', () {
    Map<String, dynamic> doc = _app(<String, dynamic>{
      '/a': _get('EnumController.one', <String, dynamic>{
        '200': _json(<String, dynamic>{
          'type': 'string',
          'enum': <String>['red', 'unknown'],
        }),
      }),
    });
    String code = _dart(doc);
    expect(code, contains('unknown2(null);'));
    expect(code, contains('return unknown2;'));
    expect(code, contains('unknown(\'unknown\'),'));
    expect(code, contains('is not sent'));
    expect(code, isNot(contains('throw FormatException')));
    expect(_dart(_document), contains('unknown(null);'));
  });

  test('an enum keeps its name, and all models share it', () {
    Map<String, dynamic> kind = <String, dynamic>{
      'type': 'string',
      'title': 'ItemKind',
      'enum': <String>['book', 'game'],
    };
    Map<String, dynamic> object() {
      return <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{'kind': kind},
      };
    }

    Map<String, dynamic> doc = _app(<String, dynamic>{
      '/a': _get('ItemController.one', <String, dynamic>{
        '200': _json(<String, dynamic>{r'$ref': '${_refs}ItemView'}),
      }),
    });
    doc['components'] = <String, dynamic>{
      'schemas': <String, dynamic>{
        'CreateItem': object(),
        'ItemView': object(),
      },
    };
    String dart = _dart(doc);
    expect(dart, contains('enum ItemKind {'));
    expect(dart, isNot(contains('CreateItemKind')));
    expect(dart, isNot(contains('ItemViewKind')));
    expect(_ts(doc), contains('export type ItemKind ='));
    expect(_ts(doc), isNot(contains('CreateItemKind')));
  });
}
