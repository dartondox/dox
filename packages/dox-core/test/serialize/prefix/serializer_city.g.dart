// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'serializer_city.dart';

// **************************************************************************
// DoxDtoGenerator
// **************************************************************************

// ignore_for_file: type=lint

/// The checks, the converter and the JSON Schema of [SerializerCity].
const DtoSchema<SerializerCity> $SerializerCityDto = _$SerializerCityDto();

class _$SerializerCityDto extends DtoSchema<SerializerCity>
    implements JsonObjectWriter, JsonObjectReader {
  const _$SerializerCityDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>['name']);
  static final JsonRun _nameKey = JsonRun('{"name":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => SerializerCity;

  @override
  String get name => 'SerializerCity';

  @override
  bool get usesRequiredWhen => false;

  @override
  SerializerCity? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // name: String
    Object? name = state.string(
      state.read(input, 'name'),
      path,
      'name',
      _messages,
    );
    if (name == null || name is Undefined)
      state.required(path, 'name', _messages);
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return SerializerCity(name: name as String);
  }

  @override
  SerializerCity? readObject(JsonBodyReader $reader, DtoState state) {
    String? name;
    int $p = $reader.here;
    int $last = 0;
    inOrder:
    {
      if ($reader.wordAt($p) == 0x203a22656d616e22) {
        $p += 8;
      } else if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a22656d616e22) {
        $p += 7;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
        name = $reader.textAt($p + 1);
        $p = $reader.to;
      } else {
        $reader.here = $p;
        name = _read0($reader, state);
        $p = $reader.here;
      }
      $last = 1;
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make($reader, state, name);
    }
    return _readRest($reader, state, $last, $p, name);
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static SerializerCity? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    String? name,
  ) {
    _$SerializerCityDraft $o = _$SerializerCityDraft()..name = name;
    JsonKeys $keys = _jsonKeys;
    $p = $last == 0 ? $reader.firstAt($p) : $reader.nextAt($p);
    loop:
    while ($p != 0) {
      switch ($keys.after($last)) {
        case 0:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a22656d616e22) {
            int $at = $reader.spaceAt($p + 7);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.name = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 1;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
      }
      int $key = $reader.otherKey($keys, $last, $p);
      switch ($key) {
        case 0:
          $o.name = _read0($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make($reader, state, $o.name);
  }

  static String _read0(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? name;
    name = state.string($reader.string(), path, 'name', _messages);
    if (name == null || name is Undefined) $reader.giveUp();

    return name as String;
  }

  @pragma('vm:prefer-inline')
  static SerializerCity? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? name,
  ) {
    if (name == null) $reader.giveUp();
    $reader.end();
    return SerializerCity(name: name as String);
  }

  @override
  SerializerCity fromMap(Map<String, dynamic> map) {
    return SerializerCity(name: map['name'] as String);
  }

  @override
  Map<String, dynamic> toMap(SerializerCity dto) {
    return <String, dynamic>{'name': dto.name};
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeSerializerCity(object as SerializerCity, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'SerializerCity',
      'properties': <String, dynamic>{
        'name': <String, dynamic>{'type': 'string'},
      },
      'required': <dynamic>['name'],
    };
  }
}

/// Writes the JSON of [SerializerCity], as `toMap()` gives it.
void $writeSerializerCity(SerializerCity dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a22656d616e227b);
    writer.word(at + 8, 0x22);
    at += 9;
    at = writer.putText(at, dto.name);
    writer.word(at, 0x7d22);
    at += 2;
    writer.end(at);
    return;
  }
  writer.run(_$SerializerCityDto._nameKey);
  writer.string(dto.name);
  writer.run(_$SerializerCityDto._end);
}

/// The values of a [SerializerCity] while its JSON is read.
final class _$SerializerCityDraft {
  String? name;
}
