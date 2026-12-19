// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'items_city.dart';

// **************************************************************************
// DoxDtoGenerator
// **************************************************************************

// ignore_for_file: type=lint

/// The checks, the converter and the JSON Schema of [ItemsCity].
const DtoSchema<ItemsCity> $ItemsCityDto = _$ItemsCityDto();

class _$ItemsCityDto extends DtoSchema<ItemsCity>
    implements JsonObjectWriter, JsonObjectReader {
  const _$ItemsCityDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>['name']);
  static final JsonRun _nameKey = JsonRun('{"name":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => ItemsCity;

  @override
  String get name => 'ItemsCity';

  @override
  bool get usesRequiredWhen => false;

  @override
  ItemsCity? convert(Object? input, DtoState state, List<Object> path) {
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
    return ItemsCity(name: name as String);
  }

  @override
  ItemsCity? readObject(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? name = undefined;
    for (
      int $at = $reader.firstKey(_jsonKeys);
      $at != JsonKeys.end;
      $at = $reader.nextKey(_jsonKeys, $at)
    ) {
      switch ($at) {
        case 0:
          name = state.string($reader.string(), path, 'name', _messages);
        default:
          $reader.skip();
      }
    }
    if (name == null || name is Undefined) $reader.giveUp();
    $reader.end();
    return ItemsCity(name: name as String);
  }

  @override
  ItemsCity fromMap(Map<String, dynamic> map) {
    return ItemsCity(name: map['name'] as String);
  }

  @override
  Map<String, dynamic> toMap(ItemsCity dto) {
    return <String, dynamic>{'name': dto.name};
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeItemsCity(object as ItemsCity, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'ItemsCity',
      'properties': <String, dynamic>{
        'name': <String, dynamic>{'type': 'string'},
      },
      'required': <dynamic>['name'],
    };
  }
}

/// Writes the JSON of [ItemsCity], as `toMap()` gives it.
void $writeItemsCity(ItemsCity dto, JsonWriter writer) {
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
  writer.run(_$ItemsCityDto._nameKey);
  writer.string(dto.name);
  writer.run(_$ItemsCityDto._end);
}
