// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'prefixed.dart';

// **************************************************************************
// DoxDtoGenerator
// **************************************************************************

// ignore_for_file: type=lint

/// The checks, the converter and the JSON Schema of [PrefixedAt].
const DtoSchema<PrefixedAt> $PrefixedAtDto = _$PrefixedAtDto();

class _$PrefixedAtDto extends DtoSchema<PrefixedAt>
    implements JsonObjectWriter, JsonObjectReader {
  const _$PrefixedAtDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'home',
    'all',
    'count',
  ]);
  static final JsonRun _homeKey = JsonRun('{"home":');
  static final JsonRun _allKey = JsonRun(',"all":[');
  static final JsonRun _countKey = JsonRun('],"count":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => PrefixedAt;

  @override
  String get name => 'PrefixedAt';

  @override
  bool get hasChecks => true;

  @override
  bool get usesRequiredWhen => false;

  @override
  PrefixedAt? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // home: at.AtCity
    Object? home = state.object(
      state.read(input, 'home'),
      path,
      'home',
      _messages,
    );
    if (home is Map) {
      home =
          at.$AtCityDto.convert(home, state, <Object>[...path, 'home']) ??
          invalid;
    }
    if (home == null || home is Undefined)
      state.required(path, 'home', _messages);
    // all: List<at.AtCity>
    Object? all = state.list(state.read(input, 'all'), path, 'all', _messages);
    if (all is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'all'];
      List<at.AtCity> o0 = <at.AtCity>[];
      for (int i0 = 0; i0 < all.length; i0++) {
        Object? x0 = state.object(all[i0], q0, i0, _messages);
        if (x0 is Map) {
          x0 = at.$AtCityDto.convert(x0, state, <Object>[...q0, i0]) ?? invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as at.AtCity);
        }
      }
      all = state.issues.length != b0 ? invalid : o0;
    }
    if (all == null || all is Undefined || state.emptyList(all)) {
      state.required(path, 'all', _messages);
      all = invalid;
    }
    // count: int
    Object? count = state.integer(
      state.read(input, 'count'),
      path,
      'count',
      _messages,
    );
    if (count == null || count is Undefined)
      state.required(path, 'count', _messages);
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return PrefixedAt(
      home: home as at.AtCity,
      all: all as List<at.AtCity>,
      count: count as int,
    );
  }

  @override
  PrefixedAt? readObject(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? home = undefined;
    Object? all = undefined;
    Object? count = undefined;
    for (
      int $at = $reader.firstKey(_jsonKeys);
      $at != JsonKeys.end;
      $at = $reader.nextKey(_jsonKeys, $at)
    ) {
      switch ($at) {
        case 0:
          home = $reader.startObject()
              ? $reader.object(at.$AtCityDto, state)
              : null;
        case 1:
          if ($reader.startList()) {
            List<at.AtCity> o0 = <at.AtCity>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = $reader.startObject()
                  ? $reader.object(at.$AtCityDto, state)
                  : null;
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as at.AtCity);
            }
            all = o0;
          } else {
            all = null;
          }
        case 2:
          count = state.integer($reader.integer(), path, 'count', _messages);
        default:
          $reader.skip();
      }
    }
    if (home == null || home is Undefined) $reader.giveUp();
    if (all == null || all is Undefined || state.emptyList(all))
      $reader.giveUp();
    if (count == null || count is Undefined) $reader.giveUp();
    $reader.end();
    return PrefixedAt(
      home: home as at.AtCity,
      all: all as List<at.AtCity>,
      count: count as int,
    );
  }

  @override
  void crossCheck(PrefixedAt dtoValue, DtoState state, List<Object> path) {
    dtoValue.validate(DtoErrors(state, path));
  }

  @override
  PrefixedAt fromMap(Map<String, dynamic> map) {
    return PrefixedAt(
      home: at.$AtCityDto.fromMap(map['home'] as Map<String, dynamic>),
      all: <at.AtCity>[
        for (Object? x0 in map['all'] as List<dynamic>)
          at.$AtCityDto.fromMap(x0 as Map<String, dynamic>),
      ],
      count: (map['count'] as num).toInt(),
    );
  }

  @override
  Map<String, dynamic> toMap(PrefixedAt dtoValue) {
    return <String, dynamic>{
      'home': at.$AtCityDto.toMap(dtoValue.home),
      'all': <dynamic>[
        for (at.AtCity x0 in dtoValue.all) at.$AtCityDto.toMap(x0),
      ],
      'count': dtoValue.count,
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writePrefixedAt(object as PrefixedAt, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'PrefixedAt',
      'properties': <String, dynamic>{
        'home': <String, dynamic>{'\$ref': '#/\$defs/AtCity'},
        'all': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'\$ref': '#/\$defs/AtCity'},
        },
        'count': <String, dynamic>{'type': 'integer'},
      },
      'required': <dynamic>['home', 'all', 'count'],
      '\$defs': <String, dynamic>{
        'AtCity': <String, dynamic>{
          'type': 'object',
          'title': 'AtCity',
          'properties': <String, dynamic>{
            'name': <String, dynamic>{'type': 'string'},
          },
          'required': <dynamic>['name'],
        },
      },
    };
  }
}

/// Writes the JSON of [PrefixedAt], as `toMap()` gives it.
void $writePrefixedAt(PrefixedAt dtoValue, JsonWriter writerValue) {
  if (writerValue is JsonBlockWriter) {
    int atValue = writerValue.begin();
    writerValue.word(atValue, 0x3a22656d6f68227b);
    atValue += 8;
    writerValue.end(atValue);
    at.$writeAtCity(dtoValue.home, writerValue);
    atValue = writerValue.begin();
    writerValue.word(atValue, 0x5b3a226c6c61222c);
    atValue += 8;
    {
      List<at.AtCity> all = dtoValue.all;
      for (int i = 0; i < all.length; i++) {
        writerValue.room(atValue);
        if (i > 0) {
          writerValue.word(atValue, 0x2c);
          atValue += 1;
        }
        writerValue.end(atValue);
        at.$writeAtCity(all[i], writerValue);
        atValue = writerValue.begin();
      }
    }
    writerValue.room(atValue);
    writerValue.word(atValue, 0x746e756f63222c5d);
    writerValue.word(atValue + 8, 0x3a22);
    atValue += 10;
    atValue = writerValue.putInt(atValue, dtoValue.count);
    writerValue.word(atValue, 0x7d);
    atValue += 1;
    writerValue.end(atValue);
    return;
  }
  writerValue.run(_$PrefixedAtDto._homeKey);
  at.$writeAtCity(dtoValue.home, writerValue);
  writerValue.run(_$PrefixedAtDto._allKey);
  {
    List<at.AtCity> all = dtoValue.all;
    for (int i = 0; i < all.length; i++) {
      if (i > 0) writerValue.run(JsonRun.comma);
      at.$writeAtCity(all[i], writerValue);
    }
  }
  writerValue.run(_$PrefixedAtDto._countKey);
  writerValue.integer(dtoValue.count);
  writerValue.run(_$PrefixedAtDto._end);
}

/// The checks, the converter and the JSON Schema of [PrefixedDto].
const DtoSchema<PrefixedDto> $PrefixedDtoDto = _$PrefixedDtoDto();

class _$PrefixedDtoDto extends DtoSchema<PrefixedDto>
    implements JsonObjectWriter, JsonObjectReader {
  const _$PrefixedDtoDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>['home', 'all']);
  static final JsonRun _homeKey = JsonRun('{"home":');
  static final JsonRun _allKey = JsonRun(',"all":[');
  static final JsonRun _end = JsonRun(']}');

  @override
  Type get type => PrefixedDto;

  @override
  String get name => 'PrefixedDto';

  @override
  bool get hasChecks => true;

  @override
  bool get usesRequiredWhen => false;

  @override
  PrefixedDto? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // home: dto.DtoCity?
    Object? home = state.object(
      state.read(input, 'home'),
      path,
      'home',
      _messages,
    );
    if (home is Map) {
      home =
          dto.$DtoCityDto.convert(home, state, <Object>[...path, 'home']) ??
          invalid;
    }
    // all: List<dto.DtoCity>
    Object? all = state.list(state.read(input, 'all'), path, 'all', _messages);
    if (all is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'all'];
      List<dto.DtoCity> o0 = <dto.DtoCity>[];
      for (int i0 = 0; i0 < all.length; i0++) {
        Object? x0 = state.object(all[i0], q0, i0, _messages);
        if (x0 is Map) {
          x0 =
              dto.$DtoCityDto.convert(x0, state, <Object>[...q0, i0]) ??
              invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as dto.DtoCity);
        }
      }
      all = state.issues.length != b0 ? invalid : o0;
    }
    if (all == null || all is Undefined || state.emptyList(all)) {
      state.required(path, 'all', _messages);
      all = invalid;
    }
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return PrefixedDto(
      home: home is Undefined ? null : home as dto.DtoCity?,
      all: all as List<dto.DtoCity>,
    );
  }

  @override
  PrefixedDto? readObject(JsonBodyReader $reader, DtoState state) {
    Object? home = undefined;
    Object? all = undefined;
    for (
      int $at = $reader.firstKey(_jsonKeys);
      $at != JsonKeys.end;
      $at = $reader.nextKey(_jsonKeys, $at)
    ) {
      switch ($at) {
        case 0:
          home = $reader.startObject()
              ? $reader.object(dto.$DtoCityDto, state)
              : null;
        case 1:
          if ($reader.startList()) {
            List<dto.DtoCity> o0 = <dto.DtoCity>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = $reader.startObject()
                  ? $reader.object(dto.$DtoCityDto, state)
                  : null;
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as dto.DtoCity);
            }
            all = o0;
          } else {
            all = null;
          }
        default:
          $reader.skip();
      }
    }
    if (all == null || all is Undefined || state.emptyList(all))
      $reader.giveUp();
    $reader.end();
    return PrefixedDto(
      home: home is Undefined ? null : home as dto.DtoCity?,
      all: all as List<dto.DtoCity>,
    );
  }

  @override
  void crossCheck(PrefixedDto dtoValue, DtoState state, List<Object> path) {
    dtoValue.validate(DtoErrors(state, path));
  }

  @override
  PrefixedDto fromMap(Map<String, dynamic> map) {
    return PrefixedDto(
      home: map['home'] == null
          ? null
          : (dto.$DtoCityDto.fromMap(map['home'] as Map<String, dynamic>)),
      all: <dto.DtoCity>[
        for (Object? x0 in map['all'] as List<dynamic>)
          dto.$DtoCityDto.fromMap(x0 as Map<String, dynamic>),
      ],
    );
  }

  @override
  Map<String, dynamic> toMap(PrefixedDto dtoValue) {
    dto.DtoCity? home = dtoValue.home;
    return <String, dynamic>{
      'home': home == null ? null : dto.$DtoCityDto.toMap(home),
      'all': <dynamic>[
        for (dto.DtoCity x0 in dtoValue.all) dto.$DtoCityDto.toMap(x0),
      ],
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writePrefixedDto(object as PrefixedDto, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'PrefixedDto',
      'properties': <String, dynamic>{
        'home': <String, dynamic>{
          'anyOf': <dynamic>[
            <String, dynamic>{'\$ref': '#/\$defs/DtoCity'},
            <String, dynamic>{'type': 'null'},
          ],
        },
        'all': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'\$ref': '#/\$defs/DtoCity'},
        },
      },
      'required': <dynamic>['all'],
      '\$defs': <String, dynamic>{
        'DtoCity': <String, dynamic>{
          'type': 'object',
          'title': 'DtoCity',
          'properties': <String, dynamic>{
            'name': <String, dynamic>{'type': 'string'},
          },
          'required': <dynamic>['name'],
        },
      },
    };
  }
}

/// Writes the JSON of [PrefixedDto], as `toMap()` gives it.
void $writePrefixedDto(PrefixedDto dtoValue, JsonWriter writerValue) {
  if (writerValue is JsonBlockWriter) {
    int atValue = writerValue.begin();
    writerValue.word(atValue, 0x3a22656d6f68227b);
    atValue += 8;
    writerValue.end(atValue);
    if (dtoValue.home case final $v?) {
      dto.$writeDtoCity($v, writerValue);
    } else {
      writerValue.value(null);
    }
    atValue = writerValue.begin();
    writerValue.word(atValue, 0x5b3a226c6c61222c);
    atValue += 8;
    {
      List<dto.DtoCity> all = dtoValue.all;
      for (int i = 0; i < all.length; i++) {
        writerValue.room(atValue);
        if (i > 0) {
          writerValue.word(atValue, 0x2c);
          atValue += 1;
        }
        writerValue.end(atValue);
        dto.$writeDtoCity(all[i], writerValue);
        atValue = writerValue.begin();
      }
    }
    writerValue.room(atValue);
    writerValue.word(atValue, 0x7d5d);
    atValue += 2;
    writerValue.end(atValue);
    return;
  }
  writerValue.run(_$PrefixedDtoDto._homeKey);
  if (dtoValue.home case final $v?) {
    dto.$writeDtoCity($v, writerValue);
  } else {
    writerValue.value(null);
  }
  writerValue.run(_$PrefixedDtoDto._allKey);
  {
    List<dto.DtoCity> all = dtoValue.all;
    for (int i = 0; i < all.length; i++) {
      if (i > 0) writerValue.run(JsonRun.comma);
      dto.$writeDtoCity(all[i], writerValue);
    }
  }
  writerValue.run(_$PrefixedDtoDto._end);
}

/// The checks, the converter and the JSON Schema of [PrefixedRule].
const DtoSchema<PrefixedRule> $PrefixedRuleDto = _$PrefixedRuleDto();

class _$PrefixedRuleDto extends DtoSchema<PrefixedRule>
    implements JsonObjectWriter, JsonObjectReader {
  const _$PrefixedRuleDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>['name']);
  static final JsonRun _nameKey = JsonRun('{"name":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => PrefixedRule;

  @override
  String get name => 'PrefixedRule';

  @override
  bool get usesRequiredWhen => false;

  @override
  bool get isAsync => true;

  @override
  PrefixedRule? convert(Object? input, DtoState state, List<Object> path) {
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
    return PrefixedRule(name: name as String);
  }

  @override
  PrefixedRule? readObject(JsonBodyReader $reader, DtoState state) {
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
    return PrefixedRule(name: name as String);
  }

  @override
  Future<void> checkAsync(
    PrefixedRule dtoValue,
    DtoState state,
    List<Object> path,
  ) async {
    {
      String value = dtoValue.name;
      await state.asyncRule(
        const Taken('my ${dto.table}'),
        value,
        path,
        'name',
        _messages,
      );
    }
  }

  @override
  PrefixedRule fromMap(Map<String, dynamic> map) {
    return PrefixedRule(name: map['name'] as String);
  }

  @override
  Map<String, dynamic> toMap(PrefixedRule dtoValue) {
    return <String, dynamic>{'name': dtoValue.name};
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writePrefixedRule(object as PrefixedRule, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    Map<String, dynamic> schema = <String, dynamic>{
      'type': 'object',
      'title': 'PrefixedRule',
      'properties': <String, dynamic>{
        'name': <String, dynamic>{'type': 'string'},
      },
      'required': <dynamic>['name'],
    };
    JsonSchemaTools.merge(schema, <String>[
      'properties',
      'name',
    ], const Taken('my ${dto.table}').toJsonSchema());
    return schema;
  }
}

/// Writes the JSON of [PrefixedRule], as `toMap()` gives it.
void $writePrefixedRule(PrefixedRule dtoValue, JsonWriter writerValue) {
  if (writerValue is JsonBlockWriter) {
    int atValue = writerValue.begin();
    writerValue.word(atValue, 0x3a22656d616e227b);
    writerValue.word(atValue + 8, 0x22);
    atValue += 9;
    atValue = writerValue.putText(atValue, dtoValue.name);
    writerValue.word(atValue, 0x7d22);
    atValue += 2;
    writerValue.end(atValue);
    return;
  }
  writerValue.run(_$PrefixedRuleDto._nameKey);
  writerValue.string(dtoValue.name);
  writerValue.run(_$PrefixedRuleDto._end);
}

/// The checks, the converter and the JSON Schema of [PrefixedWriter].
const DtoSchema<PrefixedWriter> $PrefixedWriterDto = _$PrefixedWriterDto();

class _$PrefixedWriterDto extends DtoSchema<PrefixedWriter>
    implements JsonObjectWriter, JsonObjectReader {
  const _$PrefixedWriterDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>['home', 'all']);
  static final JsonRun _homeKey = JsonRun('{"home":');
  static final JsonRun _allKey = JsonRun(',"all":[');
  static final JsonRun _end = JsonRun(']}');

  @override
  Type get type => PrefixedWriter;

  @override
  String get name => 'PrefixedWriter';

  @override
  bool get usesRequiredWhen => false;

  @override
  PrefixedWriter? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // home: writer.WriterCity
    Object? home = state.object(
      state.read(input, 'home'),
      path,
      'home',
      _messages,
    );
    if (home is Map) {
      home =
          writer.$WriterCityDto.convert(home, state, <Object>[
            ...path,
            'home',
          ]) ??
          invalid;
    }
    if (home == null || home is Undefined)
      state.required(path, 'home', _messages);
    // all: List<writer.WriterCity>
    Object? all = state.list(state.read(input, 'all'), path, 'all', _messages);
    if (all is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'all'];
      List<writer.WriterCity> o0 = <writer.WriterCity>[];
      for (int i0 = 0; i0 < all.length; i0++) {
        Object? x0 = state.object(all[i0], q0, i0, _messages);
        if (x0 is Map) {
          x0 =
              writer.$WriterCityDto.convert(x0, state, <Object>[...q0, i0]) ??
              invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as writer.WriterCity);
        }
      }
      all = state.issues.length != b0 ? invalid : o0;
    }
    if (all == null || all is Undefined || state.emptyList(all)) {
      state.required(path, 'all', _messages);
      all = invalid;
    }
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return PrefixedWriter(
      home: home as writer.WriterCity,
      all: all as List<writer.WriterCity>,
    );
  }

  @override
  PrefixedWriter? readObject(JsonBodyReader $reader, DtoState state) {
    Object? home = undefined;
    Object? all = undefined;
    for (
      int $at = $reader.firstKey(_jsonKeys);
      $at != JsonKeys.end;
      $at = $reader.nextKey(_jsonKeys, $at)
    ) {
      switch ($at) {
        case 0:
          home = $reader.startObject()
              ? $reader.object(writer.$WriterCityDto, state)
              : null;
        case 1:
          if ($reader.startList()) {
            List<writer.WriterCity> o0 = <writer.WriterCity>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = $reader.startObject()
                  ? $reader.object(writer.$WriterCityDto, state)
                  : null;
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as writer.WriterCity);
            }
            all = o0;
          } else {
            all = null;
          }
        default:
          $reader.skip();
      }
    }
    if (home == null || home is Undefined) $reader.giveUp();
    if (all == null || all is Undefined || state.emptyList(all))
      $reader.giveUp();
    $reader.end();
    return PrefixedWriter(
      home: home as writer.WriterCity,
      all: all as List<writer.WriterCity>,
    );
  }

  @override
  PrefixedWriter fromMap(Map<String, dynamic> map) {
    return PrefixedWriter(
      home: writer.$WriterCityDto.fromMap(map['home'] as Map<String, dynamic>),
      all: <writer.WriterCity>[
        for (Object? x0 in map['all'] as List<dynamic>)
          writer.$WriterCityDto.fromMap(x0 as Map<String, dynamic>),
      ],
    );
  }

  @override
  Map<String, dynamic> toMap(PrefixedWriter dtoValue) {
    return <String, dynamic>{
      'home': writer.$WriterCityDto.toMap(dtoValue.home),
      'all': <dynamic>[
        for (writer.WriterCity x0 in dtoValue.all)
          writer.$WriterCityDto.toMap(x0),
      ],
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writePrefixedWriter(object as PrefixedWriter, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'PrefixedWriter',
      'properties': <String, dynamic>{
        'home': <String, dynamic>{'\$ref': '#/\$defs/WriterCity'},
        'all': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'\$ref': '#/\$defs/WriterCity'},
        },
      },
      'required': <dynamic>['home', 'all'],
      '\$defs': <String, dynamic>{
        'WriterCity': <String, dynamic>{
          'type': 'object',
          'title': 'WriterCity',
          'properties': <String, dynamic>{
            'name': <String, dynamic>{'type': 'string'},
          },
          'required': <dynamic>['name'],
        },
      },
    };
  }
}

/// Writes the JSON of [PrefixedWriter], as `toMap()` gives it.
void $writePrefixedWriter(PrefixedWriter dtoValue, JsonWriter writerValue) {
  if (writerValue is JsonBlockWriter) {
    int atValue = writerValue.begin();
    writerValue.word(atValue, 0x3a22656d6f68227b);
    atValue += 8;
    writerValue.end(atValue);
    writer.$writeWriterCity(dtoValue.home, writerValue);
    atValue = writerValue.begin();
    writerValue.word(atValue, 0x5b3a226c6c61222c);
    atValue += 8;
    {
      List<writer.WriterCity> all = dtoValue.all;
      for (int i = 0; i < all.length; i++) {
        writerValue.room(atValue);
        if (i > 0) {
          writerValue.word(atValue, 0x2c);
          atValue += 1;
        }
        writerValue.end(atValue);
        writer.$writeWriterCity(all[i], writerValue);
        atValue = writerValue.begin();
      }
    }
    writerValue.room(atValue);
    writerValue.word(atValue, 0x7d5d);
    atValue += 2;
    writerValue.end(atValue);
    return;
  }
  writerValue.run(_$PrefixedWriterDto._homeKey);
  writer.$writeWriterCity(dtoValue.home, writerValue);
  writerValue.run(_$PrefixedWriterDto._allKey);
  {
    List<writer.WriterCity> all = dtoValue.all;
    for (int i = 0; i < all.length; i++) {
      if (i > 0) writerValue.run(JsonRun.comma);
      writer.$writeWriterCity(all[i], writerValue);
    }
  }
  writerValue.run(_$PrefixedWriterDto._end);
}

// **************************************************************************
// DoxSerializeGenerator
// **************************************************************************

// ignore_for_file: type=lint, unnecessary_null_comparison

/// The JSON writer of [PrefixedAtSerializer]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $PrefixedAtSerializerWriter =
    _$PrefixedAtSerializerWriter();

class _$PrefixedAtSerializerWriter implements SerializeWriter {
  const _$PrefixedAtSerializerWriter();

  static final JsonRun _homeKey = JsonRun('{"home":');
  static final JsonRun _allKey = JsonRun(',"all":');
  static final JsonRun _countKey = JsonRun(',"count":');
  static final JsonRun _end = JsonRun('}');
  static final JsonRun _listStart = JsonRun('[');
  static final JsonRun _listEnd = JsonRun(']');

  @override
  Type get type => PrefixedAtSerializer;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writePrefixedAtSerializer(object as PrefixedAtSerializer, writer);

  @override
  Object? toJsonValue(Object object) =>
      (object as PrefixedAtSerializer).toJson();
}

/// Writes the JSON of [PrefixedAtSerializer], as `toJson()` gives it.
void $writePrefixedAtSerializer(
  PrefixedAtSerializer serializerValue,
  JsonWriter writerValue,
) {
  List<PrefixedAt>? itemsValue = Serializer.listOf(serializerValue);
  if (itemsValue == null) {
    if (Serializer.hasItem(serializerValue)) {
      $writePrefixedAtSerializer$item(
        Serializer.itemOf(serializerValue),
        writerValue,
      );
    } else {
      writerValue.value(null);
    }
    return;
  }
  writerValue.run(_$PrefixedAtSerializerWriter._listStart);
  for (int i = 0; i < itemsValue.length; i++) {
    if (i > 0) writerValue.run(JsonRun.comma);
    $writePrefixedAtSerializer$item(itemsValue[i], writerValue);
  }
  writerValue.run(_$PrefixedAtSerializerWriter._listEnd);
}

/// Writes the map of `convert()` of [PrefixedAtSerializer].
void $writePrefixedAtSerializer$item(PrefixedAt m, JsonWriter writerValue) {
  if (writerValue is JsonBlockWriter) {
    int atValue = writerValue.begin();
    writerValue.word(atValue, 0x3a22656d6f68227b);
    atValue += 8;
    writerValue.end(atValue);
    writerValue.value(m.home);
    atValue = writerValue.begin();
    writerValue.word(atValue, 0x3a226c6c61222c);
    atValue += 7;
    writerValue.end(atValue);
    writerValue.value(m.all);
    atValue = writerValue.begin();
    writerValue.word(atValue, 0x22746e756f63222c);
    writerValue.word(atValue + 8, 0x3a);
    atValue += 9;
    atValue = writerValue.putInt(atValue, m.count);
    writerValue.word(atValue, 0x7d);
    atValue += 1;
    writerValue.end(atValue);
    return;
  }
  writerValue.run(_$PrefixedAtSerializerWriter._homeKey);
  writerValue.value(m.home);
  writerValue.run(_$PrefixedAtSerializerWriter._allKey);
  writerValue.value(m.all);
  writerValue.run(_$PrefixedAtSerializerWriter._countKey);
  writerValue.integer(m.count);
  writerValue.run(_$PrefixedAtSerializerWriter._end);
}

/// The JSON writer of [PrefixedItems]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $PrefixedItemsWriter = _$PrefixedItemsWriter();

class _$PrefixedItemsWriter implements SerializeWriter {
  const _$PrefixedItemsWriter();

  static final JsonRun _nameKey = JsonRun('{"name":');
  static final JsonRun _selfKey = JsonRun(',"self":');
  static final JsonRun _end = JsonRun('}');
  static final JsonRun _listStart = JsonRun('[');
  static final JsonRun _listEnd = JsonRun(']');

  @override
  Type get type => PrefixedItems;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writePrefixedItems(object as PrefixedItems, writer);

  @override
  Object? toJsonValue(Object object) => (object as PrefixedItems).toJson();
}

/// Writes the JSON of [PrefixedItems], as `toJson()` gives it.
void $writePrefixedItems(
  PrefixedItems serializerValue,
  JsonWriter writerValue,
) {
  List<items.ItemsCity>? itemsValue = Serializer.listOf(serializerValue);
  if (itemsValue == null) {
    if (Serializer.hasItem(serializerValue)) {
      $writePrefixedItems$item(Serializer.itemOf(serializerValue), writerValue);
    } else {
      writerValue.value(null);
    }
    return;
  }
  writerValue.run(_$PrefixedItemsWriter._listStart);
  for (int i = 0; i < itemsValue.length; i++) {
    if (i > 0) writerValue.run(JsonRun.comma);
    $writePrefixedItems$item(itemsValue[i], writerValue);
  }
  writerValue.run(_$PrefixedItemsWriter._listEnd);
}

/// Writes the map of `convert()` of [PrefixedItems].
void $writePrefixedItems$item(items.ItemsCity m, JsonWriter writerValue) {
  if (writerValue is JsonBlockWriter) {
    int atValue = writerValue.begin();
    writerValue.word(atValue, 0x3a22656d616e227b);
    writerValue.word(atValue + 8, 0x22);
    atValue += 9;
    atValue = writerValue.putText(atValue, m.name);
    writerValue.word(atValue, 0x22666c6573222c22);
    writerValue.word(atValue + 8, 0x3a);
    atValue += 9;
    writerValue.end(atValue);
    writerValue.value(m);
    atValue = writerValue.begin();
    writerValue.word(atValue, 0x7d);
    atValue += 1;
    writerValue.end(atValue);
    return;
  }
  writerValue.run(_$PrefixedItemsWriter._nameKey);
  writerValue.string(m.name);
  writerValue.run(_$PrefixedItemsWriter._selfKey);
  writerValue.value(m);
  writerValue.run(_$PrefixedItemsWriter._end);
}

/// The JSON writer of [PrefixedSerializer]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $PrefixedSerializerWriter = _$PrefixedSerializerWriter();

class _$PrefixedSerializerWriter implements SerializeWriter {
  const _$PrefixedSerializerWriter();

  static final JsonRun _nameKey = JsonRun('{"name":');
  static final JsonRun _selfKey = JsonRun(',"self":');
  static final JsonRun _end = JsonRun('}');
  static final JsonRun _listStart = JsonRun('[');
  static final JsonRun _listEnd = JsonRun(']');

  @override
  Type get type => PrefixedSerializer;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writePrefixedSerializer(object as PrefixedSerializer, writer);

  @override
  Object? toJsonValue(Object object) => (object as PrefixedSerializer).toJson();
}

/// Writes the JSON of [PrefixedSerializer], as `toJson()` gives it.
void $writePrefixedSerializer(
  PrefixedSerializer serializerValue,
  JsonWriter writerValue,
) {
  List<serializer.SerializerCity>? itemsValue = Serializer.listOf(
    serializerValue,
  );
  if (itemsValue == null) {
    if (Serializer.hasItem(serializerValue)) {
      _$writePrefixedSerializer$item(
        serializerValue,
        Serializer.itemOf(serializerValue),
        writerValue,
      );
    } else {
      writerValue.value(null);
    }
    return;
  }
  writerValue.run(_$PrefixedSerializerWriter._listStart);
  for (int i = 0; i < itemsValue.length; i++) {
    if (i > 0) writerValue.run(JsonRun.comma);
    _$writePrefixedSerializer$item(serializerValue, itemsValue[i], writerValue);
  }
  writerValue.run(_$PrefixedSerializerWriter._listEnd);
}

/// Writes the map of `convert()` of [PrefixedSerializer].
void _$writePrefixedSerializer$item(
  PrefixedSerializer serializerValue,
  serializer.SerializerCity m,
  JsonWriter writerValue,
) {
  if (writerValue is JsonBlockWriter) {
    int atValue = writerValue.begin();
    writerValue.word(atValue, 0x3a22656d616e227b);
    writerValue.word(atValue + 8, 0x22);
    atValue += 9;
    atValue = writerValue.putText(atValue, '${serializerValue.mark}${m.name}');
    writerValue.word(atValue, 0x22666c6573222c22);
    writerValue.word(atValue + 8, 0x3a);
    atValue += 9;
    writerValue.end(atValue);
    writerValue.value(m);
    atValue = writerValue.begin();
    writerValue.word(atValue, 0x7d);
    atValue += 1;
    writerValue.end(atValue);
    return;
  }
  writerValue.run(_$PrefixedSerializerWriter._nameKey);
  writerValue.string('${serializerValue.mark}${m.name}');
  writerValue.run(_$PrefixedSerializerWriter._selfKey);
  writerValue.value(m);
  writerValue.run(_$PrefixedSerializerWriter._end);
}
