/// Names that the generated code can not use, or uses itself.
class ClientWords {
  const ClientWords._();

  /// Class names of the languages and of the fixed part of the clients.
  static const Set<String> classes = <String>{
    'Api',
    'ApiBase',
    'ApiException',
    'ApiFile',
    'ApiValidationException',
    'ApiValue',
    'Array',
    'Blob',
    'BigInt',
    'Boolean',
    'Date',
    'DateTime',
    'Double',
    'Duration',
    'Enum',
    'Error',
    'Exception',
    'File',
    'FormData',
    'Function',
    'Future',
    'Headers',
    'Int',
    'Iterable',
    'List',
    'Map',
    'Never',
    'Null',
    'Number',
    'Object',
    'Partial',
    'Promise',
    'Record',
    'Request',
    'RequestInit',
    'Response',
    'Set',
    'Stream',
    'String',
    'StringBuffer',
    'Symbol',
    'Type',
    'TypeError',
    'URLSearchParams',
    'Uint8List',
    'Uri',
    'Utf8Decoder',
  };

  /// Fields of the `Api` class.
  static const Set<String> api = <String>{
    ...members,
    'baseUrl',
    'close',
    'headers',
    'send',
    'token',
  };

  /// Names that a field or a method can not have in Dart.
  static const Set<String> members = <String>{
    ..._dart,
    'constructor',
    'fromJson',
    'hashCode',
    'noSuchMethod',
    'runtimeType',
    'toJson',
    'toString',
  };

  /// Names that a value of a Dart enum can not have.
  static const Set<String> choices = <String>{
    ...members,
    'index',
    'name',
    'parse',
    'value',
    'values',
  };

  /// Names that an argument can not have, in both languages.
  static const Set<String> arguments = <String>{
    ..._dart,
    ..._typescript,
    'json',
  };

  static const Set<String> _dart = <String>{
    'assert',
    'await',
    'break',
    'case',
    'catch',
    'class',
    'const',
    'continue',
    'default',
    'do',
    'else',
    'enum',
    'extends',
    'false',
    'final',
    'finally',
    'for',
    'if',
    'in',
    'is',
    'new',
    'null',
    'rethrow',
    'return',
    'super',
    'switch',
    'this',
    'throw',
    'true',
    'try',
    'var',
    'void',
    'while',
    'with',
    'yield',
  };

  static const Set<String> _typescript = <String>{
    'arguments',
    'debugger',
    'delete',
    'eval',
    'export',
    'function',
    'implements',
    'import',
    'instanceof',
    'interface',
    'let',
    'package',
    'private',
    'protected',
    'public',
    'static',
    'typeof',
  };
}
