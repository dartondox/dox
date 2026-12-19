import 'dart:convert';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/utils/json.dart' show advanceEncode;
import 'package:test/test.dart';

import '../serialize/prefix/at_city.dart';
import '../serialize/prefix/dto_city.dart';
import '../serialize/prefix/items_city.dart';
import '../serialize/prefix/serializer_city.dart';
import '../serialize/prefix/writer_city.dart';
import '../serialize/prefixed.dart';
import '../utils/test_app_key.dart';

void _same(Object value, Object? map) {
  expect(
    utf8.decode(JSON.bytes(value)),
    jsonEncode(map, toEncodable: advanceEncode),
  );
}

/// The generated code of these classes must not hide an import prefix of
/// their file. If it did, this file would not compile.
void main() {
  const AtCity atCity = AtCity(name: 'Yangon');
  const DtoCity dtoCity = DtoCity(name: 'Bago');
  const WriterCity writerCity = WriterCity(name: 'Pyay');

  setUp(() {
    Dox().initialize(
      AppConfig(
        appKey: testAppKey,
        dtos: <DtoSchema<Object>>[
          $AtCityDto,
          $DtoCityDto,
          $ItemsCityDto,
          $SerializerCityDto,
          $WriterCityDto,
          $PrefixedAtDto,
          $PrefixedDtoDto,
          $PrefixedWriterDto,
        ],
        container: (IocContainer c) {
          c.jsonWriter($PrefixedAtSerializerWriter);
          c.jsonWriter($PrefixedItemsWriter);
          c.jsonWriter($PrefixedSerializerWriter);
        },
      ),
    );
  });

  test('a DTO with the prefix at, dto or writer', () {
    const PrefixedAt at = PrefixedAt(
      home: atCity,
      all: <AtCity>[atCity, atCity],
      count: 2,
    );
    _same(at, $PrefixedAtDto.toMap(at));
    const PrefixedDto dto = PrefixedDto(home: dtoCity, all: <DtoCity>[dtoCity]);
    _same(dto, $PrefixedDtoDto.toMap(dto));
    const PrefixedWriter writer = PrefixedWriter(
      home: writerCity,
      all: <WriterCity>[writerCity],
    );
    _same(writer, $PrefixedWriterDto.toMap(writer));
  });

  test('a prefix in the text of an async rule', () async {
    for (String name in <String>['my cities', 'other']) {
      ParseResult<PrefixedRule> result = await $PrefixedRuleDto.safeParseAsync(
        <String, dynamic>{'name': name},
      );
      expect(result.success, name == 'other');
    }
  });

  test('a serializer with such a prefix', () {
    PrefixedAtSerializer at = PrefixedAtSerializer(
      const PrefixedAt(home: atCity, all: <AtCity>[atCity, atCity], count: 2),
    );
    _same(at, at.toJson());
    PrefixedItems items = PrefixedItems(const <ItemsCity>[
      ItemsCity(name: 'a'),
    ]);
    _same(items, items.toJson());
    PrefixedSerializer serializer = PrefixedSerializer(const <SerializerCity>[
      SerializerCity(name: 'b'),
    ], '#');
    _same(serializer, serializer.toJson());
  });
}
