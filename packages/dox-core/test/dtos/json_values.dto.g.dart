// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'json_values.dto.dart';

// **************************************************************************
// DoxDtoGenerator
// **************************************************************************

// ignore_for_file: type=lint

/// The checks, the converter and the JSON Schema of [JsonValues].
const DtoSchema<JsonValues> $JsonValuesDto = _$JsonValuesDto();

class _$JsonValuesDto extends DtoSchema<JsonValues>
    implements JsonObjectWriter, JsonObjectReader {
  const _$JsonValuesDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'text',
    'whole',
    'number',
    'decimal',
    'yes',
    'any',
    'texts',
    'wholes',
    'list',
    'map',
    'inner',
    'inners',
  ]);
  static final JsonRun _textKey = JsonRun('{"text":');
  static final JsonRun _wholeKey = JsonRun(',"whole":');
  static final JsonRun _numberKey = JsonRun(',"number":');
  static final JsonRun _decimalKey = JsonRun(',"decimal":');
  static final JsonRun _yesKey = JsonRun(',"yes":');
  static final JsonRun _anyKey = JsonRun(',"any":');
  static final JsonRun _textsKey = JsonRun(',"texts":');
  static final JsonRun _wholesKey = JsonRun(',"wholes":');
  static final JsonRun _listKey = JsonRun(',"list":');
  static final JsonRun _mapKey = JsonRun(',"map":');
  static final JsonRun _innerKey = JsonRun(',"inner":');
  static final JsonRun _innersKey = JsonRun(',"inners":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => JsonValues;

  @override
  String get name => 'JsonValues';

  @override
  JsonValues? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // text: String?
    Object? text = state.string(
      state.read(input, 'text'),
      path,
      'text',
      _messages,
    );
    // whole: int?
    Object? whole = state.integer(
      state.read(input, 'whole'),
      path,
      'whole',
      _messages,
    );
    // number: num?
    Object? number = state.number(
      state.read(input, 'number'),
      path,
      'number',
      _messages,
    );
    // decimal: double?
    Object? decimal = state.decimal(
      state.read(input, 'decimal'),
      path,
      'decimal',
      _messages,
    );
    // yes: bool?
    Object? yes = state.boolean(
      state.read(input, 'yes'),
      path,
      'yes',
      _messages,
    );
    // any: Object?
    Object? any = state.read(input, 'any');
    // texts: List<String>?
    Object? texts = state.list(
      state.read(input, 'texts'),
      path,
      'texts',
      _messages,
    );
    if (texts is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'texts'];
      List<String> o0 = <String>[];
      for (int i0 = 0; i0 < texts.length; i0++) {
        Object? x0 = state.string(texts[i0], q0, i0, _messages);
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as String);
        }
      }
      texts = state.issues.length != b0 ? invalid : o0;
    }
    // wholes: List<int>?
    Object? wholes = state.list(
      state.read(input, 'wholes'),
      path,
      'wholes',
      _messages,
    );
    if (wholes is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'wholes'];
      List<int> o0 = <int>[];
      for (int i0 = 0; i0 < wholes.length; i0++) {
        Object? x0 = state.integer(wholes[i0], q0, i0, _messages);
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as int);
        }
      }
      wholes = state.issues.length != b0 ? invalid : o0;
    }
    // list: List<dynamic>?
    Object? list = state.list(
      state.read(input, 'list'),
      path,
      'list',
      _messages,
    );
    if (list is List) {
      int b0 = state.issues.length;
      List<dynamic> o0 = <dynamic>[];
      for (int i0 = 0; i0 < list.length; i0++) {
        Object? x0 = list[i0];
        if (x0 == null || x0 is Undefined) {
          o0.add(null);
        } else if (x0 is! Invalid) {
          o0.add(x0 as dynamic);
        }
      }
      list = state.issues.length != b0 ? invalid : o0;
    }
    // map: Map<String, dynamic>?
    Object? map = state.object(
      state.read(input, 'map'),
      path,
      'map',
      _messages,
    );
    // inner: JsonValues?
    Object? inner = state.object(
      state.read(input, 'inner'),
      path,
      'inner',
      _messages,
    );
    if (inner is Map) {
      inner =
          $JsonValuesDto.convert(inner, state, <Object>[...path, 'inner']) ??
          invalid;
    }
    // inners: List<JsonValues>?
    Object? inners = state.list(
      state.read(input, 'inners'),
      path,
      'inners',
      _messages,
    );
    if (inners is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'inners'];
      List<JsonValues> o0 = <JsonValues>[];
      for (int i0 = 0; i0 < inners.length; i0++) {
        Object? x0 = state.object(inners[i0], q0, i0, _messages);
        if (x0 is Map) {
          x0 =
              $JsonValuesDto.convert(x0, state, <Object>[...q0, i0]) ?? invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as JsonValues);
        }
      }
      inners = state.issues.length != b0 ? invalid : o0;
    }
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return JsonValues(
      text: text is Undefined ? null : text as String?,
      whole: whole is Undefined ? null : whole as int?,
      number: number is Undefined ? null : number as num?,
      decimal: decimal is Undefined ? null : decimal as double?,
      yes: yes is Undefined ? null : yes as bool?,
      any: any is Undefined ? null : any,
      texts: texts is Undefined ? null : texts as List<String>?,
      wholes: wholes is Undefined ? null : wholes as List<int>?,
      list: list is Undefined ? null : list as List<dynamic>?,
      map: map is Undefined ? null : map as Map<String, dynamic>?,
      inner: inner is Undefined ? null : inner as JsonValues?,
      inners: inners is Undefined ? null : inners as List<JsonValues>?,
    );
  }

  @override
  JsonValues? readObject(JsonBodyReader $reader, DtoState state) {
    Object? text = undefined;
    Object? whole = undefined;
    Object? number = undefined;
    Object? decimal = undefined;
    Object? yes = undefined;
    Object? any = undefined;
    Object? texts = undefined;
    Object? wholes = undefined;
    Object? list = undefined;
    Object? map = undefined;
    Object? inner = undefined;
    Object? inners = undefined;
    int $p = $reader.here;
    int $last = 0;
    inOrder:
    {
      if ($reader.byteAt($p) == 0x2c) $reader.giveUp();
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x203a227478657422) {
          $p += 8;
        } else if (($reader.wordAt($p) & 0xffffffffffffff) ==
            0x3a227478657422) {
          $p += 7;
        }
        if ($p != $key) {
          if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
            text = $reader.textAt($p + 1);
            $p = $reader.to;
          } else {
            $reader.here = $p;
            text = _read0($reader, state);
            $p = $reader.here;
          }
          $last = 1;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x22656c6f6877222c &&
            $reader.wordAt($p + 1) == 0x3a22656c6f687722) {
          $p += 9;
        } else if ($reader.wordAt($p) == 0x656c6f687722202c &&
            $reader.wordAt($p + 3) == 0x203a22656c6f6877) {
          $p += 11;
        }
        if ($p != $key) {
          {
            int $value = $reader.integerAt($p);
            if ($reader.to != 0) {
              whole = $value;
              $p = $reader.to;
            } else {
              $reader.here = $p;
              whole = _read1($reader, state);
              $p = $reader.here;
            }
          }
          $last = 2;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x7265626d756e222c &&
            $reader.wordAt($p + 2) == 0x3a227265626d756e) {
          $p += 10;
        } else if ($reader.wordAt($p) == 0x65626d756e22202c &&
            $reader.wordAt($p + 4) == 0x203a227265626d75) {
          $p += 12;
        }
        if ($p != $key) {
          $reader.here = $p;
          number = _read2($reader, state);
          $p = $reader.here;
          $last = 3;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x616d69636564222c &&
            $reader.wordAt($p + 3) == 0x3a226c616d696365) {
          $p += 11;
        } else if ($reader.wordAt($p) == 0x6d6963656422202c &&
            $reader.wordAt($p + 5) == 0x203a226c616d6963) {
          $p += 13;
        }
        if ($p != $key) {
          $reader.here = $p;
          decimal = _read3($reader, state);
          $p = $reader.here;
          $last = 4;
        }
      }
      {
        int $key = $p;
        if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a22736579222c) {
          $p += 7;
        } else if ($reader.wordAt($p) == 0x3a2273657922202c &&
            $reader.wordAt($p + 1) == 0x203a227365792220) {
          $p += 9;
        }
        if ($p != $key) {
          {
            int $value = $reader.wordAt($p);
            bool $yes = ($value & 0xffffffff) == 0x65757274;
            if ($yes || ($value & 0xffffffffff) == 0x65736c6166) {
              yes = $yes;
              $p = $p + ($yes ? 4 : 5);
            } else {
              $reader.here = $p;
              yes = _read4($reader, state);
              $p = $reader.here;
            }
          }
          $last = 5;
        }
      }
      {
        int $key = $p;
        if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a22796e61222c) {
          $p += 7;
        } else if ($reader.wordAt($p) == 0x3a22796e6122202c &&
            $reader.wordAt($p + 1) == 0x203a22796e612220) {
          $p += 9;
        }
        if ($p != $key) {
          $reader.here = $p;
          any = _read5($reader, state);
          $p = $reader.here;
          $last = 6;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x227374786574222c &&
            $reader.wordAt($p + 1) == 0x3a22737478657422) {
          $p += 9;
        } else if ($reader.wordAt($p) == 0x737478657422202c &&
            $reader.wordAt($p + 3) == 0x203a227374786574) {
          $p += 11;
        }
        if ($p != $key) {
          {
            List<String> $list = $reader.textsAt($p);
            if ($reader.to != 0) {
              texts = $list;
              $p = $reader.to;
            } else {
              $reader.here = $p;
              texts = _read6($reader, state);
              $p = $reader.here;
            }
          }
          $last = 7;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x73656c6f6877222c &&
            $reader.wordAt($p + 2) == 0x3a2273656c6f6877) {
          $p += 10;
        } else if ($reader.wordAt($p) == 0x656c6f687722202c &&
            $reader.wordAt($p + 4) == 0x203a2273656c6f68) {
          $p += 12;
        }
        if ($p != $key) {
          $reader.here = $p;
          wholes = _read7($reader, state);
          $p = $reader.here;
          $last = 8;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x3a227473696c222c) {
          $p += 8;
        } else if ($reader.wordAt($p) == 0x227473696c22202c &&
            $reader.wordAt($p + 2) == 0x203a227473696c22) {
          $p += 10;
        }
        if ($p != $key) {
          $reader.here = $p;
          list = _read8($reader, state);
          $p = $reader.here;
          $last = 9;
        }
      }
      {
        int $key = $p;
        if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a2270616d222c) {
          $p += 7;
        } else if ($reader.wordAt($p) == 0x3a2270616d22202c &&
            $reader.wordAt($p + 1) == 0x203a2270616d2220) {
          $p += 9;
        }
        if ($p != $key) {
          $reader.here = $p;
          map = _read9($reader, state);
          $p = $reader.here;
          $last = 10;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x2272656e6e69222c &&
            $reader.wordAt($p + 1) == 0x3a2272656e6e6922) {
          $p += 9;
        } else if ($reader.wordAt($p) == 0x72656e6e6922202c &&
            $reader.wordAt($p + 3) == 0x203a2272656e6e69) {
          $p += 11;
        }
        if ($p != $key) {
          if ($reader.byteAt($p) == 0x7b) {
            $reader.enter($p + 1);
            inner = $reader.object($JsonValuesDto, state) as JsonValues;
            $p = $reader.here;
          } else {
            $reader.here = $p;
            inner = _read10($reader, state);
            $p = $reader.here;
          }
          $last = 11;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x7372656e6e69222c &&
            $reader.wordAt($p + 2) == 0x3a227372656e6e69) {
          $p += 10;
        } else if ($reader.wordAt($p) == 0x72656e6e6922202c &&
            $reader.wordAt($p + 4) == 0x203a227372656e6e) {
          $p += 12;
        }
        if ($p != $key) {
          if ($reader.byteAt($p) == 0x5b) {
            List<JsonValues> $list = <JsonValues>[];
            $p = $reader.spaceAt($p + 1);
            if ($reader.byteAt($p) != 0x5d) {
              while (true) {
                if ($reader.byteAt($p) != 0x7b) $reader.giveUp();
                $reader.enter($p + 1);
                $list.add($reader.object($JsonValuesDto, state) as JsonValues);
                $p = $reader.spaceAt($reader.here);
                if ($reader.byteAt($p) != 0x2c) break;
                $p = $reader.spaceAt($p + 1);
              }
              if ($reader.byteAt($p) != 0x5d) $reader.giveUp();
            }
            $p++;
            inners = $list;
          } else {
            $reader.here = $p;
            inners = _read11($reader, state);
            $p = $reader.here;
          }
          $last = 12;
        }
      }
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make(
        $reader,
        state,
        text,
        whole,
        number,
        decimal,
        yes,
        any,
        texts,
        wholes,
        list,
        map,
        inner,
        inners,
      );
    }
    return _readRest(
      $reader,
      state,
      $last,
      $p,
      text,
      whole,
      number,
      decimal,
      yes,
      any,
      texts,
      wholes,
      list,
      map,
      inner,
      inners,
    );
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static JsonValues? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    Object? text,
    Object? whole,
    Object? number,
    Object? decimal,
    Object? yes,
    Object? any,
    Object? texts,
    Object? wholes,
    Object? list,
    Object? map,
    Object? inner,
    Object? inners,
  ) {
    _$JsonValuesDraft $o = _$JsonValuesDraft()
      ..text = text
      ..whole = whole
      ..number = number
      ..decimal = decimal
      ..yes = yes
      ..any = any
      ..texts = texts
      ..wholes = wholes
      ..list = list
      ..map = map
      ..inner = inner
      ..inners = inners;
    JsonKeys $keys = _jsonKeys;
    $p = $last == 0 ? $reader.firstAt($p) : $reader.nextAt($p);
    loop:
    while ($p != 0) {
      switch ($keys.after($last)) {
        case 0:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a227478657422) {
            int $at = $reader.spaceAt($p + 7);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.text = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 1;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            } else {
              $reader.here = $at;
              $o.text = _read0($reader, state);
              $p = $reader.here;
              $last = 1;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 1:
          if ($reader.wordAt($p) == 0x3a22656c6f687722) {
            int $at = $reader.spaceAt($p + 8);
            {
              int $value = $reader.integerAt($at);
              if ($reader.to != 0) {
                $o.whole = $value;
                $p = $reader.to;
                $last = 2;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              } else {
                $reader.here = $at;
                $o.whole = _read1($reader, state);
                $p = $reader.here;
                $last = 2;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              }
            }
          }
        case 2:
          if ($reader.wordAt($p) == 0x227265626d756e22 &&
              $reader.wordAt($p + 1) == 0x3a227265626d756e) {
            int $at = $reader.spaceAt($p + 9);
            $reader.here = $at;
            $o.number = _read2($reader, state);
            $p = $reader.here;
            $last = 3;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 3:
          if ($reader.wordAt($p) == 0x6c616d6963656422 &&
              $reader.wordAt($p + 2) == 0x3a226c616d696365) {
            int $at = $reader.spaceAt($p + 10);
            $reader.here = $at;
            $o.decimal = _read3($reader, state);
            $p = $reader.here;
            $last = 4;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 4:
          if (($reader.wordAt($p) & 0xffffffffffff) == 0x3a2273657922) {
            int $at = $reader.spaceAt($p + 6);
            {
              int $value = $reader.wordAt($at);
              bool $yes = ($value & 0xffffffff) == 0x65757274;
              if ($yes || ($value & 0xffffffffff) == 0x65736c6166) {
                $o.yes = $yes;
                $p = $at + ($yes ? 4 : 5);
                $last = 5;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              } else {
                $reader.here = $at;
                $o.yes = _read4($reader, state);
                $p = $reader.here;
                $last = 5;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              }
            }
          }
        case 5:
          if (($reader.wordAt($p) & 0xffffffffffff) == 0x3a22796e6122) {
            int $at = $reader.spaceAt($p + 6);
            $reader.here = $at;
            $o.any = _read5($reader, state);
            $p = $reader.here;
            $last = 6;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 6:
          if ($reader.wordAt($p) == 0x3a22737478657422) {
            int $at = $reader.spaceAt($p + 8);
            {
              List<String> $list = $reader.textsAt($at);
              if ($reader.to != 0) {
                $o.texts = $list;
                $p = $reader.to;
                $last = 7;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              } else {
                $reader.here = $at;
                $o.texts = _read6($reader, state);
                $p = $reader.here;
                $last = 7;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              }
            }
          }
        case 7:
          if ($reader.wordAt($p) == 0x2273656c6f687722 &&
              $reader.wordAt($p + 1) == 0x3a2273656c6f6877) {
            int $at = $reader.spaceAt($p + 9);
            $reader.here = $at;
            $o.wholes = _read7($reader, state);
            $p = $reader.here;
            $last = 8;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 8:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a227473696c22) {
            int $at = $reader.spaceAt($p + 7);
            $reader.here = $at;
            $o.list = _read8($reader, state);
            $p = $reader.here;
            $last = 9;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 9:
          if (($reader.wordAt($p) & 0xffffffffffff) == 0x3a2270616d22) {
            int $at = $reader.spaceAt($p + 6);
            $reader.here = $at;
            $o.map = _read9($reader, state);
            $p = $reader.here;
            $last = 10;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 10:
          if ($reader.wordAt($p) == 0x3a2272656e6e6922) {
            int $at = $reader.spaceAt($p + 8);
            if ($reader.byteAt($at) == 0x7b) {
              $reader.enter($at + 1);
              $o.inner = $reader.object($JsonValuesDto, state) as JsonValues;
              $p = $reader.here;
              $last = 11;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            } else {
              $reader.here = $at;
              $o.inner = _read10($reader, state);
              $p = $reader.here;
              $last = 11;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 11:
          if ($reader.wordAt($p) == 0x227372656e6e6922 &&
              $reader.wordAt($p + 1) == 0x3a227372656e6e69) {
            int $at = $reader.spaceAt($p + 9);
            if ($reader.byteAt($at) == 0x5b) {
              List<JsonValues> $list = <JsonValues>[];
              $p = $reader.spaceAt($at + 1);
              if ($reader.byteAt($p) != 0x5d) {
                while (true) {
                  if ($reader.byteAt($p) != 0x7b) $reader.giveUp();
                  $reader.enter($p + 1);
                  $list.add(
                    $reader.object($JsonValuesDto, state) as JsonValues,
                  );
                  $p = $reader.spaceAt($reader.here);
                  if ($reader.byteAt($p) != 0x2c) break;
                  $p = $reader.spaceAt($p + 1);
                }
                if ($reader.byteAt($p) != 0x5d) $reader.giveUp();
              }
              $p++;
              $o.inners = $list;
              $last = 12;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            } else {
              $reader.here = $at;
              $o.inners = _read11($reader, state);
              $p = $reader.here;
              $last = 12;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
      }
      int $key = $reader.otherKey($keys, $last, $p);
      switch ($key) {
        case 0:
          $o.text = _read0($reader, state);
        case 1:
          $o.whole = _read1($reader, state);
        case 2:
          $o.number = _read2($reader, state);
        case 3:
          $o.decimal = _read3($reader, state);
        case 4:
          $o.yes = _read4($reader, state);
        case 5:
          $o.any = _read5($reader, state);
        case 6:
          $o.texts = _read6($reader, state);
        case 7:
          $o.wholes = _read7($reader, state);
        case 8:
          $o.list = _read8($reader, state);
        case 9:
          $o.map = _read9($reader, state);
        case 10:
          $o.inner = _read10($reader, state);
        case 11:
          $o.inners = _read11($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make(
      $reader,
      state,
      $o.text,
      $o.whole,
      $o.number,
      $o.decimal,
      $o.yes,
      $o.any,
      $o.texts,
      $o.wholes,
      $o.list,
      $o.map,
      $o.inner,
      $o.inners,
    );
  }

  static Object? _read0(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? text;
    text = state.string($reader.string(), path, 'text', _messages);

    return text;
  }

  static Object? _read1(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? whole;
    whole = state.integer($reader.integer(), path, 'whole', _messages);

    return whole;
  }

  static Object? _read2(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? number;
    number = state.number($reader.number(), path, 'number', _messages);

    return number;
  }

  static Object? _read3(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? decimal;
    decimal = state.decimal($reader.number(), path, 'decimal', _messages);

    return decimal;
  }

  static Object? _read4(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? yes;
    yes = state.boolean($reader.boolean(), path, 'yes', _messages);

    return yes;
  }

  static Object? _read5(JsonBodyReader $reader, DtoState state) {
    Object? any;
    any = $reader.value();

    return any;
  }

  static Object? _read6(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? texts;
    if ($reader.startList()) {
      List<String> o0 = <String>[];
      for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
        Object? x0;
        x0 = state.string($reader.string(), path, 0, _messages);
        if (x0 == null || x0 is Undefined) $reader.giveUp();
        o0.add(x0 as String);
      }
      texts = o0;
    } else {
      texts = null;
    }

    return texts;
  }

  static Object? _read7(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? wholes;
    if ($reader.startList()) {
      List<int> o0 = <int>[];
      for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
        Object? x0;
        x0 = state.integer($reader.integer(), path, 0, _messages);
        if (x0 == null || x0 is Undefined) $reader.giveUp();
        o0.add(x0 as int);
      }
      wholes = o0;
    } else {
      wholes = null;
    }

    return wholes;
  }

  static Object? _read8(JsonBodyReader $reader, DtoState state) {
    Object? list;
    if ($reader.startList()) {
      List<dynamic> o0 = <dynamic>[];
      for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
        Object? x0;
        x0 = $reader.value();
        o0.add(x0 is Undefined ? null : x0 as dynamic);
      }
      list = o0;
    } else {
      list = null;
    }

    return list;
  }

  static Object? _read9(JsonBodyReader $reader, DtoState state) {
    Object? map;
    map = $reader.map();

    return map;
  }

  static Object? _read10(JsonBodyReader $reader, DtoState state) {
    Object? inner;
    inner = $reader.startObject()
        ? $reader.object($JsonValuesDto, state)
        : null;

    return inner;
  }

  static Object? _read11(JsonBodyReader $reader, DtoState state) {
    Object? inners;
    if ($reader.startList()) {
      List<JsonValues> o0 = <JsonValues>[];
      for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
        Object? x0;
        x0 = $reader.startObject()
            ? $reader.object($JsonValuesDto, state)
            : null;
        if (x0 == null || x0 is Undefined) $reader.giveUp();
        o0.add(x0 as JsonValues);
      }
      inners = o0;
    } else {
      inners = null;
    }

    return inners;
  }

  @pragma('vm:prefer-inline')
  static JsonValues? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? text,
    Object? whole,
    Object? number,
    Object? decimal,
    Object? yes,
    Object? any,
    Object? texts,
    Object? wholes,
    Object? list,
    Object? map,
    Object? inner,
    Object? inners,
  ) {
    $reader.end();
    return JsonValues(
      text: text is Undefined ? null : text as String?,
      whole: whole is Undefined ? null : whole as int?,
      number: number is Undefined ? null : number as num?,
      decimal: decimal is Undefined ? null : decimal as double?,
      yes: yes is Undefined ? null : yes as bool?,
      any: any is Undefined ? null : any,
      texts: texts is Undefined ? null : texts as List<String>?,
      wholes: wholes is Undefined ? null : wholes as List<int>?,
      list: list is Undefined ? null : list as List<dynamic>?,
      map: map is Undefined ? null : map as Map<String, dynamic>?,
      inner: inner is Undefined ? null : inner as JsonValues?,
      inners: inners is Undefined ? null : inners as List<JsonValues>?,
    );
  }

  @override
  JsonValues fromMap(Map<String, dynamic> map) {
    return JsonValues(
      text: map['text'] == null ? null : (map['text'] as String),
      whole: map['whole'] == null ? null : ((map['whole'] as num).toInt()),
      number: map['number'] == null ? null : (map['number'] as num),
      decimal: map['decimal'] == null
          ? null
          : ((map['decimal'] as num).toDouble()),
      yes: map['yes'] == null ? null : (map['yes'] as bool),
      any: map['any'],
      texts: map['texts'] == null
          ? null
          : (<String>[
              for (Object? x0 in map['texts'] as List<dynamic>) x0 as String,
            ]),
      wholes: map['wholes'] == null
          ? null
          : (<int>[
              for (Object? x0 in map['wholes'] as List<dynamic>)
                (x0 as num).toInt(),
            ]),
      list: map['list'] == null
          ? null
          : (<dynamic>[for (Object? x0 in map['list'] as List<dynamic>) x0]),
      map: map['map'] == null ? null : (map['map'] as Map<String, dynamic>),
      inner: map['inner'] == null
          ? null
          : ($JsonValuesDto.fromMap(map['inner'] as Map<String, dynamic>)),
      inners: map['inners'] == null
          ? null
          : (<JsonValues>[
              for (Object? x0 in map['inners'] as List<dynamic>)
                $JsonValuesDto.fromMap(x0 as Map<String, dynamic>),
            ]),
    );
  }

  @override
  Map<String, dynamic> toMap(JsonValues dto) {
    JsonValues? inner = dto.inner;
    List<JsonValues>? inners = dto.inners;
    return <String, dynamic>{
      'text': dto.text,
      'whole': dto.whole,
      'number': dto.number,
      'decimal': dto.decimal,
      'yes': dto.yes,
      'any': dto.any,
      'texts': dto.texts,
      'wholes': dto.wholes,
      'list': dto.list,
      'map': dto.map,
      'inner': inner == null ? null : $JsonValuesDto.toMap(inner),
      'inners': inners == null
          ? null
          : <dynamic>[for (JsonValues x0 in inners) $JsonValuesDto.toMap(x0)],
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeJsonValues(object as JsonValues, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'JsonValues',
      'properties': <String, dynamic>{
        'text': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
        },
        'whole': <String, dynamic>{
          'type': <dynamic>['integer', 'null'],
        },
        'number': <String, dynamic>{
          'type': <dynamic>['number', 'null'],
        },
        'decimal': <String, dynamic>{
          'type': <dynamic>['number', 'null'],
        },
        'yes': <String, dynamic>{
          'type': <dynamic>['boolean', 'null'],
        },
        'any': <String, dynamic>{
          'anyOf': <dynamic>[
            <String, dynamic>{},
            <String, dynamic>{'type': 'null'},
          ],
        },
        'texts': <String, dynamic>{
          'type': <dynamic>['array', 'null'],
          'items': <String, dynamic>{'type': 'string'},
        },
        'wholes': <String, dynamic>{
          'type': <dynamic>['array', 'null'],
          'items': <String, dynamic>{'type': 'integer'},
        },
        'list': <String, dynamic>{
          'type': <dynamic>['array', 'null'],
          'items': <String, dynamic>{},
        },
        'map': <String, dynamic>{
          'type': <dynamic>['object', 'null'],
        },
        'inner': <String, dynamic>{
          'anyOf': <dynamic>[
            <String, dynamic>{'\$ref': '#/\$defs/JsonValues'},
            <String, dynamic>{'type': 'null'},
          ],
        },
        'inners': <String, dynamic>{
          'type': <dynamic>['array', 'null'],
          'items': <String, dynamic>{'\$ref': '#/\$defs/JsonValues'},
        },
      },
    };
  }
}

/// Writes the JSON of [JsonValues], as `toMap()` gives it.
void $writeJsonValues(JsonValues dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a2274786574227b);
    at += 8;
    writer.end(at);
    writer.string(dto.text);
    at = writer.begin();
    writer.word(at, 0x22656c6f6877222c);
    writer.word(at + 8, 0x3a);
    at += 9;
    writer.end(at);
    writer.integer(dto.whole);
    at = writer.begin();
    writer.word(at, 0x7265626d756e222c);
    writer.word(at + 8, 0x3a22);
    at += 10;
    writer.end(at);
    writer.value(dto.number);
    at = writer.begin();
    writer.word(at, 0x616d69636564222c);
    writer.word(at + 8, 0x3a226c);
    at += 11;
    writer.end(at);
    writer.value(dto.decimal);
    at = writer.begin();
    writer.word(at, 0x3a22736579222c);
    at += 7;
    writer.end(at);
    writer.boolean(dto.yes);
    at = writer.begin();
    writer.word(at, 0x3a22796e61222c);
    at += 7;
    writer.end(at);
    writer.value(dto.any);
    at = writer.begin();
    writer.word(at, 0x227374786574222c);
    writer.word(at + 8, 0x3a);
    at += 9;
    writer.end(at);
    writer.value(dto.texts);
    at = writer.begin();
    writer.word(at, 0x73656c6f6877222c);
    writer.word(at + 8, 0x3a22);
    at += 10;
    writer.end(at);
    writer.value(dto.wholes);
    at = writer.begin();
    writer.word(at, 0x3a227473696c222c);
    at += 8;
    writer.end(at);
    writer.value(dto.list);
    at = writer.begin();
    writer.word(at, 0x3a2270616d222c);
    at += 7;
    writer.end(at);
    writer.value(dto.map);
    at = writer.begin();
    writer.word(at, 0x2272656e6e69222c);
    writer.word(at + 8, 0x3a);
    at += 9;
    writer.end(at);
    if (dto.inner case final $v?) {
      $writeJsonValues($v, writer);
    } else {
      writer.value(null);
    }
    at = writer.begin();
    writer.word(at, 0x7372656e6e69222c);
    writer.word(at + 8, 0x3a22);
    at += 10;
    writer.end(at);
    {
      List<JsonValues>? inners = dto.inners;
      writer.value(
        inners == null
            ? null
            : <dynamic>[for (JsonValues x0 in inners) $JsonValuesDto.toMap(x0)],
      );
    }
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$JsonValuesDto._textKey);
  writer.string(dto.text);
  writer.run(_$JsonValuesDto._wholeKey);
  writer.integer(dto.whole);
  writer.run(_$JsonValuesDto._numberKey);
  writer.value(dto.number);
  writer.run(_$JsonValuesDto._decimalKey);
  writer.value(dto.decimal);
  writer.run(_$JsonValuesDto._yesKey);
  writer.boolean(dto.yes);
  writer.run(_$JsonValuesDto._anyKey);
  writer.value(dto.any);
  writer.run(_$JsonValuesDto._textsKey);
  writer.value(dto.texts);
  writer.run(_$JsonValuesDto._wholesKey);
  writer.value(dto.wholes);
  writer.run(_$JsonValuesDto._listKey);
  writer.value(dto.list);
  writer.run(_$JsonValuesDto._mapKey);
  writer.value(dto.map);
  writer.run(_$JsonValuesDto._innerKey);
  if (dto.inner case final $v?) {
    $writeJsonValues($v, writer);
  } else {
    writer.value(null);
  }
  writer.run(_$JsonValuesDto._innersKey);
  {
    List<JsonValues>? inners = dto.inners;
    writer.value(
      inners == null
          ? null
          : <dynamic>[for (JsonValues x0 in inners) $JsonValuesDto.toMap(x0)],
    );
  }
  writer.run(_$JsonValuesDto._end);
}

/// The values of a [JsonValues] while its JSON is read.
final class _$JsonValuesDraft {
  Object? text = undefined;
  Object? whole = undefined;
  Object? number = undefined;
  Object? decimal = undefined;
  Object? yes = undefined;
  Object? any = undefined;
  Object? texts = undefined;
  Object? wholes = undefined;
  Object? list = undefined;
  Object? map = undefined;
  Object? inner = undefined;
  Object? inners = undefined;
}
