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
    at.AtCity? home;
    List<at.AtCity>? all;
    int? count;
    int $p = $reader.here;
    int $last = 0;
    inOrder:
    {
      if ($reader.wordAt($p) == 0x203a22656d6f6822) {
        $p += 8;
      } else if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a22656d6f6822) {
        $p += 7;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x7b) {
        $reader.enter($p + 1);
        home = $reader.object(at.$AtCityDto, state) as at.AtCity;
        $p = $reader.here;
      } else {
        $reader.here = $p;
        home = _read0($reader, state);
        $p = $reader.here;
      }
      $last = 1;
      if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a226c6c61222c) {
        $p += 7;
      } else if ($reader.wordAt($p) == 0x3a226c6c6122202c &&
          $reader.wordAt($p + 1) == 0x203a226c6c612220) {
        $p += 9;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x5b) {
        List<at.AtCity> $list = <at.AtCity>[];
        $p = $reader.spaceAt($p + 1);
        if ($reader.byteAt($p) != 0x5d) {
          while (true) {
            if ($reader.byteAt($p) != 0x7b) $reader.giveUp();
            $reader.enter($p + 1);
            $list.add($reader.object(at.$AtCityDto, state) as at.AtCity);
            $p = $reader.spaceAt($reader.here);
            if ($reader.byteAt($p) != 0x2c) break;
            $p = $reader.spaceAt($p + 1);
          }
          if ($reader.byteAt($p) != 0x5d) $reader.giveUp();
        }
        $p++;
        all = $list;
      } else {
        $reader.here = $p;
        all = _read1($reader, state);
        $p = $reader.here;
      }
      $last = 2;
      if ($reader.wordAt($p) == 0x22746e756f63222c &&
          $reader.wordAt($p + 1) == 0x3a22746e756f6322) {
        $p += 9;
      } else if ($reader.wordAt($p) == 0x746e756f6322202c &&
          $reader.wordAt($p + 3) == 0x203a22746e756f63) {
        $p += 11;
      } else {
        break inOrder;
      }
      {
        int $value = $reader.integerAt($p);
        if ($reader.to != 0) {
          count = $value;
          $p = $reader.to;
        } else {
          $reader.here = $p;
          count = _read2($reader, state);
          $p = $reader.here;
        }
      }
      $last = 3;
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make($reader, state, home, all, count);
    }
    return _readRest($reader, state, $last, $p, home, all, count);
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static PrefixedAt? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    at.AtCity? home,
    List<at.AtCity>? all,
    int? count,
  ) {
    _$PrefixedAtDraft $o = _$PrefixedAtDraft()
      ..home = home
      ..all = all
      ..count = count;
    JsonKeys $keys = _jsonKeys;
    $p = $last == 0 ? $reader.firstAt($p) : $reader.nextAt($p);
    loop:
    while ($p != 0) {
      switch ($keys.after($last)) {
        case 0:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a22656d6f6822) {
            int $at = $reader.spaceAt($p + 7);
            if ($reader.byteAt($at) == 0x7b) {
              $reader.enter($at + 1);
              $o.home = $reader.object(at.$AtCityDto, state) as at.AtCity;
              $p = $reader.here;
              $last = 1;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 1:
          if (($reader.wordAt($p) & 0xffffffffffff) == 0x3a226c6c6122) {
            int $at = $reader.spaceAt($p + 6);
            if ($reader.byteAt($at) == 0x5b) {
              List<at.AtCity> $list = <at.AtCity>[];
              $p = $reader.spaceAt($at + 1);
              if ($reader.byteAt($p) != 0x5d) {
                while (true) {
                  if ($reader.byteAt($p) != 0x7b) $reader.giveUp();
                  $reader.enter($p + 1);
                  $list.add($reader.object(at.$AtCityDto, state) as at.AtCity);
                  $p = $reader.spaceAt($reader.here);
                  if ($reader.byteAt($p) != 0x2c) break;
                  $p = $reader.spaceAt($p + 1);
                }
                if ($reader.byteAt($p) != 0x5d) $reader.giveUp();
              }
              $p++;
              $o.all = $list;
              $last = 2;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 2:
          if ($reader.wordAt($p) == 0x3a22746e756f6322) {
            int $at = $reader.spaceAt($p + 8);
            {
              int $value = $reader.integerAt($at);
              if ($reader.to != 0) {
                $o.count = $value;
                $p = $reader.to;
                $last = 3;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              }
            }
          }
      }
      int $key = $reader.otherKey($keys, $last, $p);
      switch ($key) {
        case 0:
          $o.home = _read0($reader, state);
        case 1:
          $o.all = _read1($reader, state);
        case 2:
          $o.count = _read2($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make($reader, state, $o.home, $o.all, $o.count);
  }

  static at.AtCity _read0(JsonBodyReader $reader, DtoState state) {
    Object? home;
    home = $reader.startObject() ? $reader.object(at.$AtCityDto, state) : null;
    if (home == null || home is Undefined) $reader.giveUp();

    return home as at.AtCity;
  }

  static List<at.AtCity> _read1(JsonBodyReader $reader, DtoState state) {
    Object? all;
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
    if (all == null || all is Undefined) $reader.giveUp();

    return all as List<at.AtCity>;
  }

  static int _read2(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? count;
    count = state.integer($reader.integer(), path, 'count', _messages);
    if (count == null || count is Undefined) $reader.giveUp();

    return count as int;
  }

  @pragma('vm:prefer-inline')
  static PrefixedAt? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? home,
    Object? all,
    Object? count,
  ) {
    if (home == null) $reader.giveUp();
    if (all == null || state.emptyList(all)) $reader.giveUp();
    if (count == null) $reader.giveUp();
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

/// The values of a [PrefixedAt] while its JSON is read.
final class _$PrefixedAtDraft {
  at.AtCity? home;
  List<at.AtCity>? all;
  int? count;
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
    List<dto.DtoCity>? all;
    int $p = $reader.here;
    int $last = 0;
    inOrder:
    {
      if ($reader.byteAt($p) == 0x2c) $reader.giveUp();
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x203a22656d6f6822) {
          $p += 8;
        } else if (($reader.wordAt($p) & 0xffffffffffffff) ==
            0x3a22656d6f6822) {
          $p += 7;
        }
        if ($p != $key) {
          if ($reader.byteAt($p) == 0x7b) {
            $reader.enter($p + 1);
            home = $reader.object(dto.$DtoCityDto, state) as dto.DtoCity;
            $p = $reader.here;
          } else {
            $reader.here = $p;
            home = _read0($reader, state);
            $p = $reader.here;
          }
          $last = 1;
        }
      }
      if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a226c6c61222c) {
        $p += 7;
      } else if ($reader.wordAt($p) == 0x3a226c6c6122202c &&
          $reader.wordAt($p + 1) == 0x203a226c6c612220) {
        $p += 9;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x5b) {
        List<dto.DtoCity> $list = <dto.DtoCity>[];
        $p = $reader.spaceAt($p + 1);
        if ($reader.byteAt($p) != 0x5d) {
          while (true) {
            if ($reader.byteAt($p) != 0x7b) $reader.giveUp();
            $reader.enter($p + 1);
            $list.add($reader.object(dto.$DtoCityDto, state) as dto.DtoCity);
            $p = $reader.spaceAt($reader.here);
            if ($reader.byteAt($p) != 0x2c) break;
            $p = $reader.spaceAt($p + 1);
          }
          if ($reader.byteAt($p) != 0x5d) $reader.giveUp();
        }
        $p++;
        all = $list;
      } else {
        $reader.here = $p;
        all = _read1($reader, state);
        $p = $reader.here;
      }
      $last = 2;
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make($reader, state, home, all);
    }
    return _readRest($reader, state, $last, $p, home, all);
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static PrefixedDto? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    Object? home,
    List<dto.DtoCity>? all,
  ) {
    _$PrefixedDtoDraft $o = _$PrefixedDtoDraft()
      ..home = home
      ..all = all;
    JsonKeys $keys = _jsonKeys;
    $p = $last == 0 ? $reader.firstAt($p) : $reader.nextAt($p);
    loop:
    while ($p != 0) {
      switch ($keys.after($last)) {
        case 0:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a22656d6f6822) {
            int $at = $reader.spaceAt($p + 7);
            if ($reader.byteAt($at) == 0x7b) {
              $reader.enter($at + 1);
              $o.home = $reader.object(dto.$DtoCityDto, state) as dto.DtoCity;
              $p = $reader.here;
              $last = 1;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            } else {
              $reader.here = $at;
              $o.home = _read0($reader, state);
              $p = $reader.here;
              $last = 1;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 1:
          if (($reader.wordAt($p) & 0xffffffffffff) == 0x3a226c6c6122) {
            int $at = $reader.spaceAt($p + 6);
            if ($reader.byteAt($at) == 0x5b) {
              List<dto.DtoCity> $list = <dto.DtoCity>[];
              $p = $reader.spaceAt($at + 1);
              if ($reader.byteAt($p) != 0x5d) {
                while (true) {
                  if ($reader.byteAt($p) != 0x7b) $reader.giveUp();
                  $reader.enter($p + 1);
                  $list.add(
                    $reader.object(dto.$DtoCityDto, state) as dto.DtoCity,
                  );
                  $p = $reader.spaceAt($reader.here);
                  if ($reader.byteAt($p) != 0x2c) break;
                  $p = $reader.spaceAt($p + 1);
                }
                if ($reader.byteAt($p) != 0x5d) $reader.giveUp();
              }
              $p++;
              $o.all = $list;
              $last = 2;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
      }
      int $key = $reader.otherKey($keys, $last, $p);
      switch ($key) {
        case 0:
          $o.home = _read0($reader, state);
        case 1:
          $o.all = _read1($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make($reader, state, $o.home, $o.all);
  }

  static Object? _read0(JsonBodyReader $reader, DtoState state) {
    Object? home;
    home = $reader.startObject()
        ? $reader.object(dto.$DtoCityDto, state)
        : null;

    return home;
  }

  static List<dto.DtoCity> _read1(JsonBodyReader $reader, DtoState state) {
    Object? all;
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
    if (all == null || all is Undefined) $reader.giveUp();

    return all as List<dto.DtoCity>;
  }

  @pragma('vm:prefer-inline')
  static PrefixedDto? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? home,
    Object? all,
  ) {
    if (all == null || state.emptyList(all)) $reader.giveUp();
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

/// The values of a [PrefixedDto] while its JSON is read.
final class _$PrefixedDtoDraft {
  Object? home = undefined;
  List<dto.DtoCity>? all;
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
  static PrefixedRule? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    String? name,
  ) {
    _$PrefixedRuleDraft $o = _$PrefixedRuleDraft()..name = name;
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
  static PrefixedRule? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? name,
  ) {
    if (name == null) $reader.giveUp();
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

/// The values of a [PrefixedRule] while its JSON is read.
final class _$PrefixedRuleDraft {
  String? name;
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
    writer.WriterCity? home;
    List<writer.WriterCity>? all;
    int $p = $reader.here;
    int $last = 0;
    inOrder:
    {
      if ($reader.wordAt($p) == 0x203a22656d6f6822) {
        $p += 8;
      } else if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a22656d6f6822) {
        $p += 7;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x7b) {
        $reader.enter($p + 1);
        home =
            $reader.object(writer.$WriterCityDto, state) as writer.WriterCity;
        $p = $reader.here;
      } else {
        $reader.here = $p;
        home = _read0($reader, state);
        $p = $reader.here;
      }
      $last = 1;
      if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a226c6c61222c) {
        $p += 7;
      } else if ($reader.wordAt($p) == 0x3a226c6c6122202c &&
          $reader.wordAt($p + 1) == 0x203a226c6c612220) {
        $p += 9;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x5b) {
        List<writer.WriterCity> $list = <writer.WriterCity>[];
        $p = $reader.spaceAt($p + 1);
        if ($reader.byteAt($p) != 0x5d) {
          while (true) {
            if ($reader.byteAt($p) != 0x7b) $reader.giveUp();
            $reader.enter($p + 1);
            $list.add(
              $reader.object(writer.$WriterCityDto, state) as writer.WriterCity,
            );
            $p = $reader.spaceAt($reader.here);
            if ($reader.byteAt($p) != 0x2c) break;
            $p = $reader.spaceAt($p + 1);
          }
          if ($reader.byteAt($p) != 0x5d) $reader.giveUp();
        }
        $p++;
        all = $list;
      } else {
        $reader.here = $p;
        all = _read1($reader, state);
        $p = $reader.here;
      }
      $last = 2;
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make($reader, state, home, all);
    }
    return _readRest($reader, state, $last, $p, home, all);
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static PrefixedWriter? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    writer.WriterCity? home,
    List<writer.WriterCity>? all,
  ) {
    _$PrefixedWriterDraft $o = _$PrefixedWriterDraft()
      ..home = home
      ..all = all;
    JsonKeys $keys = _jsonKeys;
    $p = $last == 0 ? $reader.firstAt($p) : $reader.nextAt($p);
    loop:
    while ($p != 0) {
      switch ($keys.after($last)) {
        case 0:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a22656d6f6822) {
            int $at = $reader.spaceAt($p + 7);
            if ($reader.byteAt($at) == 0x7b) {
              $reader.enter($at + 1);
              $o.home = $reader.object(
                writer.$WriterCityDto,
                state,
              ) as writer.WriterCity;
              $p = $reader.here;
              $last = 1;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 1:
          if (($reader.wordAt($p) & 0xffffffffffff) == 0x3a226c6c6122) {
            int $at = $reader.spaceAt($p + 6);
            if ($reader.byteAt($at) == 0x5b) {
              List<writer.WriterCity> $list = <writer.WriterCity>[];
              $p = $reader.spaceAt($at + 1);
              if ($reader.byteAt($p) != 0x5d) {
                while (true) {
                  if ($reader.byteAt($p) != 0x7b) $reader.giveUp();
                  $reader.enter($p + 1);
                  $list.add(
                    $reader.object(writer.$WriterCityDto, state)
                        as writer.WriterCity,
                  );
                  $p = $reader.spaceAt($reader.here);
                  if ($reader.byteAt($p) != 0x2c) break;
                  $p = $reader.spaceAt($p + 1);
                }
                if ($reader.byteAt($p) != 0x5d) $reader.giveUp();
              }
              $p++;
              $o.all = $list;
              $last = 2;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
      }
      int $key = $reader.otherKey($keys, $last, $p);
      switch ($key) {
        case 0:
          $o.home = _read0($reader, state);
        case 1:
          $o.all = _read1($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make($reader, state, $o.home, $o.all);
  }

  static writer.WriterCity _read0(JsonBodyReader $reader, DtoState state) {
    Object? home;
    home = $reader.startObject()
        ? $reader.object(writer.$WriterCityDto, state)
        : null;
    if (home == null || home is Undefined) $reader.giveUp();

    return home as writer.WriterCity;
  }

  static List<writer.WriterCity> _read1(
    JsonBodyReader $reader,
    DtoState state,
  ) {
    Object? all;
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
    if (all == null || all is Undefined) $reader.giveUp();

    return all as List<writer.WriterCity>;
  }

  @pragma('vm:prefer-inline')
  static PrefixedWriter? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? home,
    Object? all,
  ) {
    if (home == null) $reader.giveUp();
    if (all == null || state.emptyList(all)) $reader.giveUp();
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

/// The values of a [PrefixedWriter] while its JSON is read.
final class _$PrefixedWriterDraft {
  writer.WriterCity? home;
  List<writer.WriterCity>? all;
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
