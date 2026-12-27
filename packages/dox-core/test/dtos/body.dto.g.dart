// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'body.dto.dart';

// **************************************************************************
// DoxDtoGenerator
// **************************************************************************

// ignore_for_file: type=lint

/// The checks, the converter and the JSON Schema of [BodyTag].
const DtoSchema<BodyTag> $BodyTagDto = _$BodyTagDto();

class _$BodyTagDto extends DtoSchema<BodyTag>
    implements JsonObjectWriter, JsonObjectReader {
  const _$BodyTagDto();

  static const Map<String, String> _messages = <String, String>{};

  static const Map<String, String> _attributes = <String, String>{
    'name': 'tag name',
  };

  static const Set<String> _keys = <String>{'name', 'children'};
  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'name',
    'children',
  ]);
  static final JsonRun _nameKey = JsonRun('{"name":');
  static final JsonRun _childrenKey = JsonRun(',"children":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => BodyTag;

  @override
  String get name => 'BodyTag';

  @override
  BodyTag? convert(Object? input, DtoState state, List<Object> path) {
    state.attributes(path, _attributes);
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    for (Object? k in input.keys) {
      if (!_keys.contains(k)) {
        state.fail(
          path,
          '$k',
          IssueCodes.unrecognizedKeys,
          DefaultMessages.notAllowed,
          input[k],
          messages: _messages,
        );
      }
    }
    // name: String
    Object? name = state.string(
      state.read(input, 'name'),
      path,
      'name',
      _messages,
    );
    if (name == null || name is Undefined)
      state.required(path, 'name', _messages);
    // children: List<BodyTag>?
    Object? children = state.list(
      state.read(input, 'children'),
      path,
      'children',
      _messages,
    );
    if (children is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'children'];
      List<BodyTag> o0 = <BodyTag>[];
      for (int i0 = 0; i0 < children.length; i0++) {
        Object? x0 = state.object(children[i0], q0, i0, _messages);
        if (x0 is Map) {
          x0 = $BodyTagDto.convert(x0, state, <Object>[...q0, i0]) ?? invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as BodyTag);
        }
      }
      children = state.issues.length != b0 ? invalid : o0;
    }
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (name is String) {
      if (!(name.runes.length <= 5)) {
        state.fail(
          path,
          'name',
          IssueCodes.maxLength,
          DefaultMessages.maxLength,
          name,
          params: const <String, Object?>{'max': 5},
          messages: _messages,
        );
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return BodyTag(
      name: name as String,
      children: children is Undefined ? null : children as List<BodyTag>?,
    );
  }

  @override
  BodyTag? readObject(JsonBodyReader $reader, DtoState state) {
    String? name;
    Object? children = undefined;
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
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x72646c696863222c &&
            $reader.wordAt($p + 4) == 0x3a226e6572646c69) {
          $p += 12;
        } else if ($reader.wordAt($p) == 0x646c69686322202c &&
            $reader.wordAt($p + 6) == 0x203a226e6572646c) {
          $p += 14;
        }
        if ($p != $key) {
          if ($reader.byteAt($p) == 0x5b) {
            List<BodyTag> $list = <BodyTag>[];
            $p = $reader.spaceAt($p + 1);
            if ($reader.byteAt($p) != 0x5d) {
              while (true) {
                if ($reader.byteAt($p) != 0x7b) $reader.giveUp();
                $reader.enter($p + 1);
                $list.add($reader.object($BodyTagDto, state) as BodyTag);
                $p = $reader.spaceAt($reader.here);
                if ($reader.byteAt($p) != 0x2c) break;
                $p = $reader.spaceAt($p + 1);
              }
              if ($reader.byteAt($p) != 0x5d) $reader.giveUp();
            }
            $p++;
            children = $list;
          } else {
            $reader.here = $p;
            children = _read1($reader, state);
            $p = $reader.here;
          }
          $last = 2;
        }
      }
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make($reader, state, name, children);
    }
    return _readRest($reader, state, $last, $p, name, children);
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static BodyTag? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    String? name,
    Object? children,
  ) {
    _$BodyTagDraft $o = _$BodyTagDraft()
      ..name = name
      ..children = children;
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
        case 1:
          if ($reader.wordAt($p) == 0x6572646c69686322 &&
              $reader.wordAt($p + 3) == 0x3a226e6572646c69) {
            int $at = $reader.spaceAt($p + 11);
            if ($reader.byteAt($at) == 0x5b) {
              List<BodyTag> $list = <BodyTag>[];
              $p = $reader.spaceAt($at + 1);
              if ($reader.byteAt($p) != 0x5d) {
                while (true) {
                  if ($reader.byteAt($p) != 0x7b) $reader.giveUp();
                  $reader.enter($p + 1);
                  $list.add($reader.object($BodyTagDto, state) as BodyTag);
                  $p = $reader.spaceAt($reader.here);
                  if ($reader.byteAt($p) != 0x2c) break;
                  $p = $reader.spaceAt($p + 1);
                }
                if ($reader.byteAt($p) != 0x5d) $reader.giveUp();
              }
              $p++;
              $o.children = $list;
              $last = 2;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            } else {
              $reader.here = $at;
              $o.children = _read1($reader, state);
              $p = $reader.here;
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
          $o.name = _read0($reader, state);
        case 1:
          $o.children = _read1($reader, state);
        default:
          $reader.giveUp();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make($reader, state, $o.name, $o.children);
  }

  static String _read0(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? name;
    name = state.string($reader.string(), path, 'name', _messages);
    if (name == null || name is Undefined) $reader.giveUp();

    return name as String;
  }

  static Object? _read1(JsonBodyReader $reader, DtoState state) {
    Object? children;
    if ($reader.startList()) {
      List<BodyTag> o0 = <BodyTag>[];
      for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
        Object? x0;
        x0 = $reader.startObject() ? $reader.object($BodyTagDto, state) : null;
        if (x0 == null || x0 is Undefined) $reader.giveUp();
        o0.add(x0 as BodyTag);
      }
      children = o0;
    } else {
      children = null;
    }

    return children;
  }

  @pragma('vm:prefer-inline')
  static BodyTag? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? name,
    Object? children,
  ) {
    const List<Object> path = <Object>[];
    if (name == null) $reader.giveUp();
    $reader.end();
    if ($reader.isDone) state.attributes(path, _attributes);
    int issuesBefore = state.issues.length;
    if (name is String) {
      if (!(name.runes.length <= 5)) {
        state.fail(
          path,
          'name',
          IssueCodes.maxLength,
          DefaultMessages.maxLength,
          name,
          params: const <String, Object?>{'max': 5},
          messages: _messages,
        );
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return BodyTag(
      name: name as String,
      children: children is Undefined ? null : children as List<BodyTag>?,
    );
  }

  @override
  BodyTag fromMap(Map<String, dynamic> map) {
    return BodyTag(
      name: map['name'] as String,
      children: map['children'] == null
          ? null
          : (<BodyTag>[
              for (Object? x0 in map['children'] as List<dynamic>)
                $BodyTagDto.fromMap(x0 as Map<String, dynamic>),
            ]),
    );
  }

  @override
  Map<String, dynamic> toMap(BodyTag dto) {
    List<BodyTag>? children = dto.children;
    return <String, dynamic>{
      'name': dto.name,
      'children': children == null
          ? null
          : <dynamic>[for (BodyTag x0 in children) $BodyTagDto.toMap(x0)],
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeBodyTag(object as BodyTag, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'BodyTag',
      'properties': <String, dynamic>{
        'name': <String, dynamic>{'type': 'string', 'maxLength': 5},
        'children': <String, dynamic>{
          'type': <dynamic>['array', 'null'],
          'items': <String, dynamic>{'\$ref': '#/\$defs/BodyTag'},
        },
      },
      'required': <dynamic>['name'],
      'additionalProperties': false,
    };
  }
}

/// Writes the JSON of [BodyTag], as `toMap()` gives it.
void $writeBodyTag(BodyTag dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a22656d616e227b);
    writer.word(at + 8, 0x22);
    at += 9;
    at = writer.putText(at, dto.name);
    writer.word(at, 0x646c696863222c22);
    writer.word(at + 8, 0x3a226e6572);
    at += 13;
    writer.end(at);
    {
      List<BodyTag>? children = dto.children;
      writer.value(
        children == null
            ? null
            : <dynamic>[for (BodyTag x0 in children) $BodyTagDto.toMap(x0)],
      );
    }
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$BodyTagDto._nameKey);
  writer.string(dto.name);
  writer.run(_$BodyTagDto._childrenKey);
  {
    List<BodyTag>? children = dto.children;
    writer.value(
      children == null
          ? null
          : <dynamic>[for (BodyTag x0 in children) $BodyTagDto.toMap(x0)],
    );
  }
  writer.run(_$BodyTagDto._end);
}

/// The values of a [BodyTag] while its JSON is read.
final class _$BodyTagDraft {
  String? name;
  Object? children = undefined;
}

/// The checks, the converter and the JSON Schema of [BodyAll].
const DtoSchema<BodyAll> $BodyAllDto = _$BodyAllDto();

class _$BodyAllDto extends DtoSchema<BodyAll>
    implements JsonObjectWriter, JsonObjectReader {
  const _$BodyAllDto();

  static const Map<String, String> _messages = <String, String>{
    'tags.*.name.required': 'Give the tag a name',
  };

  static const Map<String, String> _attributes = <String, String>{
    'count': 'total',
  };

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'name',
    'count',
    'price',
    'size',
    'active',
    'at',
    'level',
    'extra',
    'meta',
    'words',
    'numbers',
    'grid',
    'scores',
    'groups',
    'tag',
    'tags',
    'page',
    'limit',
    'rank',
    'note',
    'code',
    'größe',
    'path',
  ]);

  @override
  Type get type => BodyAll;

  @override
  String get name => 'BodyAll';

  @override
  BodyAll? convert(Object? input, DtoState state, List<Object> path) {
    state.attributes(path, _attributes);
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
      trim: true,
    );
    if (name == null || name is Undefined)
      state.required(path, 'name', _messages);
    // count: int
    Object? count = state.integer(
      state.read(input, 'count'),
      path,
      'count',
      _messages,
    );
    if (count == null || count is Undefined)
      state.required(path, 'count', _messages);
    // price: double
    Object? price = state.decimal(
      state.read(input, 'price'),
      path,
      'price',
      _messages,
    );
    if (price == null || price is Undefined)
      state.required(path, 'price', _messages);
    // size: num?
    Object? size = state.number(
      state.read(input, 'size'),
      path,
      'size',
      _messages,
    );
    // active: bool
    Object? active = state.boolean(
      state.read(input, 'active'),
      path,
      'active',
      _messages,
    );
    if (active == null) state.required(path, 'active', _messages);
    // at: DateTime?
    Object? at = state.date(state.read(input, 'at'), path, 'at', _messages);
    // level: Level?
    Object? level = state.enumName(
      state.read(input, 'level'),
      path,
      'level',
      _messages,
      const <String>['low', 'high'],
    );
    if (level is String) {
      level = switch (level) {
        'low' => Level.low,
        _ => Level.high,
      };
    }
    // extra: Object?
    Object? extra = state.read(input, 'extra');
    // meta: Map<String, dynamic>?
    Object? meta = state.object(
      state.read(input, 'meta'),
      path,
      'meta',
      _messages,
    );
    // words: List<String>
    Object? words = state.list(
      state.read(input, 'words'),
      path,
      'words',
      _messages,
    );
    if (words is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'words'];
      List<String> o0 = <String>[];
      for (int i0 = 0; i0 < words.length; i0++) {
        Object? x0 = state.string(words[i0], q0, i0, _messages);
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as String);
        }
      }
      words = state.issues.length != b0 ? invalid : o0;
    }
    if (words == null || words is Undefined || state.emptyList(words)) {
      state.required(path, 'words', _messages);
      words = invalid;
    }
    // numbers: List<int?>?
    Object? numbers = state.list(
      state.read(input, 'numbers'),
      path,
      'numbers',
      _messages,
    );
    if (numbers is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'numbers'];
      List<int?> o0 = <int?>[];
      for (int i0 = 0; i0 < numbers.length; i0++) {
        Object? x0 = state.integer(numbers[i0], q0, i0, _messages);
        if (x0 == null || x0 is Undefined) {
          o0.add(null);
        } else if (x0 is! Invalid) {
          o0.add(x0 as int?);
        }
      }
      numbers = state.issues.length != b0 ? invalid : o0;
    }
    // grid: List<List<double>>?
    Object? grid = state.list(
      state.read(input, 'grid'),
      path,
      'grid',
      _messages,
    );
    if (grid is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'grid'];
      List<List<double>> o0 = <List<double>>[];
      for (int i0 = 0; i0 < grid.length; i0++) {
        Object? x0 = state.list(grid[i0], q0, i0, _messages);
        if (x0 is List) {
          int b1 = state.issues.length;
          List<Object> q1 = <Object>[...q0, i0];
          List<double> o1 = <double>[];
          for (int i1 = 0; i1 < x0.length; i1++) {
            Object? x1 = state.decimal(x0[i1], q1, i1, _messages);
            if (x1 == null || x1 is Undefined) {
              state.required(q1, i1, _messages);
            } else if (x1 is! Invalid) {
              o1.add(x1 as double);
            }
          }
          x0 = state.issues.length != b1 ? invalid : o1;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as List<double>);
        }
      }
      grid = state.issues.length != b0 ? invalid : o0;
    }
    // scores: Map<String, int>?
    Object? scores = state.object(
      state.read(input, 'scores'),
      path,
      'scores',
      _messages,
    );
    if (scores is Map) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'scores'];
      Map<String, int> o0 = <String, int>{};
      for (MapEntry<dynamic, dynamic> n0 in scores.entries) {
        String k0 = '${n0.key}';
        Object? x0 = state.integer(n0.value, q0, k0, _messages);
        if (x0 == null || x0 is Undefined) {
          state.required(q0, k0, _messages);
        } else if (x0 is! Invalid) {
          o0[k0] = x0 as int;
        }
      }
      scores = state.issues.length != b0 ? invalid : o0;
    }
    // groups: Map<String, List<BodyTag>>?
    Object? groups = state.object(
      state.read(input, 'groups'),
      path,
      'groups',
      _messages,
    );
    if (groups is Map) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'groups'];
      Map<String, List<BodyTag>> o0 = <String, List<BodyTag>>{};
      for (MapEntry<dynamic, dynamic> n0 in groups.entries) {
        String k0 = '${n0.key}';
        Object? x0 = state.list(n0.value, q0, k0, _messages);
        if (x0 is List) {
          int b1 = state.issues.length;
          List<Object> q1 = <Object>[...q0, k0];
          List<BodyTag> o1 = <BodyTag>[];
          for (int i1 = 0; i1 < x0.length; i1++) {
            Object? x1 = state.object(x0[i1], q1, i1, _messages);
            if (x1 is Map) {
              x1 =
                  $BodyTagDto.convert(x1, state, <Object>[...q1, i1]) ??
                  invalid;
            }
            if (x1 == null || x1 is Undefined) {
              state.required(q1, i1, _messages);
            } else if (x1 is! Invalid) {
              o1.add(x1 as BodyTag);
            }
          }
          x0 = state.issues.length != b1 ? invalid : o1;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, k0, _messages);
        } else if (x0 is! Invalid) {
          o0[k0] = x0 as List<BodyTag>;
        }
      }
      groups = state.issues.length != b0 ? invalid : o0;
    }
    // tag: BodyTag?
    Object? tag = state.object(
      state.read(input, 'tag'),
      path,
      'tag',
      _messages,
    );
    if (tag is Map) {
      tag =
          $BodyTagDto.convert(tag, state, <Object>[...path, 'tag']) ?? invalid;
    }
    // tags: List<BodyTag>
    Object? tags = state.list(
      state.read(input, 'tags'),
      path,
      'tags',
      _messages,
    );
    if (tags is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'tags'];
      List<BodyTag> o0 = <BodyTag>[];
      for (int i0 = 0; i0 < tags.length; i0++) {
        Object? x0 = state.object(tags[i0], q0, i0, _messages);
        if (x0 is Map) {
          x0 = $BodyTagDto.convert(x0, state, <Object>[...q0, i0]) ?? invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as BodyTag);
        }
      }
      tags = state.issues.length != b0 ? invalid : o0;
    }
    if (tags == null) state.required(path, 'tags', _messages);
    // page: int
    Object? page = state.integer(
      state.read(input, 'page'),
      path,
      'page',
      _messages,
    );
    if (page == null) state.required(path, 'page', _messages);
    // limit: int
    int limitIssuesBefore = state.issues.length;
    Object? limit = state.integer(
      state.read(input, 'limit'),
      path,
      'limit',
      _messages,
    );
    if (limit == null) state.required(path, 'limit', _messages);
    if (state.dropIssuesAfter(limitIssuesBefore)) limit = undefined;
    // rank: Maybe<int>
    Object? rank = state.integer(
      state.read(input, 'rank'),
      path,
      'rank',
      _messages,
    );
    if (rank == null || state.sentEmpty(rank, input, 'rank'))
      state.required(path, 'rank', _messages);
    // note: Maybe<String?>
    Object? note = state.string(
      state.read(input, 'note'),
      path,
      'note',
      _messages,
    );
    // code: String?
    Object? code = state.string(
      state.read(input, 'code'),
      path,
      'code',
      _messages,
    );
    // state: int?
    Object? stateValue = state.integer(
      state.read(input, 'größe'),
      path,
      'größe',
      _messages,
    );
    // path: String?
    Object? pathValue = state.string(
      state.read(input, 'path'),
      path,
      'path',
      _messages,
    );
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (name is String) {
      if (!(name.runes.length >= 2)) {
        state.fail(
          path,
          'name',
          IssueCodes.minLength,
          DefaultMessages.minLength,
          name,
          params: const <String, Object?>{'min': 2},
          messages: _messages,
        );
      }
    }
    if (count is int) {
      if (!(const Even().check(count, state.context(path, 'count', count)))) {
        state.failRule(const Even(), path, 'count', count, _messages);
      }
    }
    if (words is List<String>) {
      if (!(words.length <= 3)) {
        state.fail(
          path,
          'words',
          IssueCodes.maxItems,
          DefaultMessages.maxItems,
          words,
          params: const <String, Object?>{'max': 3},
          messages: _messages,
        );
      }
    }
    if (page is int) {
      if (!(page >= 1)) {
        state.fail(
          path,
          'page',
          IssueCodes.min,
          DefaultMessages.min,
          page,
          params: const <String, Object?>{'min': 1},
          messages: _messages,
        );
      }
    }
    int limitIssuesBeforeRules = state.issues.length;
    if (limit is int) {
      if (!(limit <= 50)) {
        state.fail(
          path,
          'limit',
          IssueCodes.max,
          DefaultMessages.max,
          limit,
          params: const <String, Object?>{'max': 50},
          messages: _messages,
        );
      }
    }
    if (state.dropIssuesAfter(limitIssuesBeforeRules)) limit = undefined;
    if (code is String) {
      if (!(const NeedsLevel().check(
        code,
        state.context(path, 'code', code),
      ))) {
        state.failRule(const NeedsLevel(), path, 'code', code, _messages);
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return BodyAll(
      name: name as String,
      count: count as int,
      price: price as double,
      size: size is Undefined ? null : size as num?,
      active: active is Undefined ? true : active as bool,
      at: at is Undefined ? null : at as DateTime?,
      level: level is Undefined ? null : level as Level?,
      extra: extra is Undefined ? null : extra,
      meta: meta is Undefined ? null : meta as Map<String, dynamic>?,
      words: words as List<String>,
      numbers: numbers is Undefined ? null : numbers as List<int?>?,
      grid: grid is Undefined ? null : grid as List<List<double>>?,
      scores: scores is Undefined ? null : scores as Map<String, int>?,
      groups: groups is Undefined
          ? null
          : groups as Map<String, List<BodyTag>>?,
      tag: tag is Undefined ? null : tag as BodyTag?,
      tags: tags is Undefined ? const <BodyTag>[] : tags as List<BodyTag>,
      page: page is Undefined ? 1 : page as int,
      limit: limit is Undefined ? 10 : limit as int,
      rank: rank is Undefined
          ? const Maybe<int>.missing()
          : Maybe<int>(rank as int),
      note: note is Undefined
          ? const Maybe<String?>.missing()
          : Maybe<String?>(note as String?),
      code: code is Undefined ? null : code as String?,
      state: stateValue is Undefined ? null : stateValue as int?,
      path: pathValue is Undefined ? null : pathValue as String?,
    );
  }

  @override
  BodyAll? readObject(JsonBodyReader $reader, DtoState state) {
    String? name;
    int? count;
    double? price;
    Object? size = undefined;
    Object? active = undefined;
    Object? at = undefined;
    Object? level = undefined;
    Object? extra = undefined;
    Object? meta = undefined;
    List<String>? words;
    Object? numbers = undefined;
    Object? grid = undefined;
    Object? scores = undefined;
    Object? groups = undefined;
    Object? tag = undefined;
    Object? tags = undefined;
    Object? page = undefined;
    Object? limit = undefined;
    Object? rank = undefined;
    Object? note = undefined;
    Object? code = undefined;
    Object? stateValue = undefined;
    Object? pathValue = undefined;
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
      $reader.here = $p;
      name = _read0($reader, state);
      $p = $reader.here;
      $last = 1;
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
          count = _read1($reader, state);
          $p = $reader.here;
        }
      }
      $last = 2;
      if ($reader.wordAt($p) == 0x226563697270222c &&
          $reader.wordAt($p + 1) == 0x3a22656369727022) {
        $p += 9;
      } else if ($reader.wordAt($p) == 0x656369727022202c &&
          $reader.wordAt($p + 3) == 0x203a226563697270) {
        $p += 11;
      } else {
        break inOrder;
      }
      $reader.here = $p;
      price = _read2($reader, state);
      $p = $reader.here;
      $last = 3;
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x3a22657a6973222c) {
          $p += 8;
        } else if ($reader.wordAt($p) == 0x22657a697322202c &&
            $reader.wordAt($p + 2) == 0x203a22657a697322) {
          $p += 10;
        }
        if ($p != $key) {
          $reader.here = $p;
          size = _read3($reader, state);
          $p = $reader.here;
          $last = 4;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x657669746361222c &&
            $reader.wordAt($p + 2) == 0x3a22657669746361) {
          $p += 10;
        } else if ($reader.wordAt($p) == 0x766974636122202c &&
            $reader.wordAt($p + 4) == 0x203a226576697463) {
          $p += 12;
        }
        if ($p != $key) {
          {
            int $value = $reader.wordAt($p);
            bool $yes = ($value & 0xffffffff) == 0x65757274;
            if ($yes || ($value & 0xffffffffff) == 0x65736c6166) {
              active = $yes;
              $p = $p + ($yes ? 4 : 5);
            } else {
              $reader.here = $p;
              active = _read4($reader, state);
              $p = $reader.here;
            }
          }
          $last = 5;
        }
      }
      {
        int $key = $p;
        if (($reader.wordAt($p) & 0xffffffffffff) == 0x3a227461222c) {
          $p += 6;
        } else if ($reader.wordAt($p) == 0x203a22746122202c) {
          $p += 8;
        }
        if ($p != $key) {
          $reader.here = $p;
          at = _read5($reader, state);
          $p = $reader.here;
          $last = 6;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x226c6576656c222c &&
            $reader.wordAt($p + 1) == 0x3a226c6576656c22) {
          $p += 9;
        } else if ($reader.wordAt($p) == 0x6c6576656c22202c &&
            $reader.wordAt($p + 3) == 0x203a226c6576656c) {
          $p += 11;
        }
        if ($p != $key) {
          $reader.here = $p;
          level = _read6($reader, state);
          $p = $reader.here;
          $last = 7;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x226172747865222c &&
            $reader.wordAt($p + 1) == 0x3a22617274786522) {
          $p += 9;
        } else if ($reader.wordAt($p) == 0x617274786522202c &&
            $reader.wordAt($p + 3) == 0x203a226172747865) {
          $p += 11;
        }
        if ($p != $key) {
          $reader.here = $p;
          extra = _read7($reader, state);
          $p = $reader.here;
          $last = 8;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x3a226174656d222c) {
          $p += 8;
        } else if ($reader.wordAt($p) == 0x226174656d22202c &&
            $reader.wordAt($p + 2) == 0x203a226174656d22) {
          $p += 10;
        }
        if ($p != $key) {
          $reader.here = $p;
          meta = _read8($reader, state);
          $p = $reader.here;
          $last = 9;
        }
      }
      if ($reader.wordAt($p) == 0x227364726f77222c &&
          $reader.wordAt($p + 1) == 0x3a227364726f7722) {
        $p += 9;
      } else if ($reader.wordAt($p) == 0x7364726f7722202c &&
          $reader.wordAt($p + 3) == 0x203a227364726f77) {
        $p += 11;
      } else {
        break inOrder;
      }
      {
        List<String> $list = $reader.textsAt($p);
        if ($reader.to != 0) {
          words = $list;
          $p = $reader.to;
        } else {
          $reader.here = $p;
          words = _read9($reader, state);
          $p = $reader.here;
        }
      }
      $last = 10;
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x7265626d756e222c &&
            $reader.wordAt($p + 3) == 0x3a22737265626d75) {
          $p += 11;
        } else if ($reader.wordAt($p) == 0x65626d756e22202c &&
            $reader.wordAt($p + 5) == 0x203a22737265626d) {
          $p += 13;
        }
        if ($p != $key) {
          $reader.here = $p;
          numbers = _read10($reader, state);
          $p = $reader.here;
          $last = 11;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x3a2264697267222c) {
          $p += 8;
        } else if ($reader.wordAt($p) == 0x226469726722202c &&
            $reader.wordAt($p + 2) == 0x203a226469726722) {
          $p += 10;
        }
        if ($p != $key) {
          $reader.here = $p;
          grid = _read11($reader, state);
          $p = $reader.here;
          $last = 12;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x7365726f6373222c &&
            $reader.wordAt($p + 2) == 0x3a227365726f6373) {
          $p += 10;
        } else if ($reader.wordAt($p) == 0x65726f637322202c &&
            $reader.wordAt($p + 4) == 0x203a227365726f63) {
          $p += 12;
        }
        if ($p != $key) {
          $reader.here = $p;
          scores = _read12($reader, state);
          $p = $reader.here;
          $last = 13;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x7370756f7267222c &&
            $reader.wordAt($p + 2) == 0x3a227370756f7267) {
          $p += 10;
        } else if ($reader.wordAt($p) == 0x70756f726722202c &&
            $reader.wordAt($p + 4) == 0x203a227370756f72) {
          $p += 12;
        }
        if ($p != $key) {
          $reader.here = $p;
          groups = _read13($reader, state);
          $p = $reader.here;
          $last = 14;
        }
      }
      {
        int $key = $p;
        if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a22676174222c) {
          $p += 7;
        } else if ($reader.wordAt($p) == 0x3a2267617422202c &&
            $reader.wordAt($p + 1) == 0x203a226761742220) {
          $p += 9;
        }
        if ($p != $key) {
          if ($reader.byteAt($p) == 0x7b) {
            $reader.enter($p + 1);
            tag = $reader.object($BodyTagDto, state) as BodyTag;
            $p = $reader.here;
          } else {
            $reader.here = $p;
            tag = _read14($reader, state);
            $p = $reader.here;
          }
          $last = 15;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x3a2273676174222c) {
          $p += 8;
        } else if ($reader.wordAt($p) == 0x227367617422202c &&
            $reader.wordAt($p + 2) == 0x203a227367617422) {
          $p += 10;
        }
        if ($p != $key) {
          if ($reader.byteAt($p) == 0x5b) {
            List<BodyTag> $list = <BodyTag>[];
            $p = $reader.spaceAt($p + 1);
            if ($reader.byteAt($p) != 0x5d) {
              while (true) {
                if ($reader.byteAt($p) != 0x7b) $reader.giveUp();
                $reader.enter($p + 1);
                $list.add($reader.object($BodyTagDto, state) as BodyTag);
                $p = $reader.spaceAt($reader.here);
                if ($reader.byteAt($p) != 0x2c) break;
                $p = $reader.spaceAt($p + 1);
              }
              if ($reader.byteAt($p) != 0x5d) $reader.giveUp();
            }
            $p++;
            tags = $list;
          } else {
            $reader.here = $p;
            tags = _read15($reader, state);
            $p = $reader.here;
          }
          $last = 16;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x3a2265676170222c) {
          $p += 8;
        } else if ($reader.wordAt($p) == 0x226567617022202c &&
            $reader.wordAt($p + 2) == 0x203a226567617022) {
          $p += 10;
        }
        if ($p != $key) {
          {
            int $value = $reader.integerAt($p);
            if ($reader.to != 0) {
              page = $value;
              $p = $reader.to;
            } else {
              $reader.here = $p;
              page = _read16($reader, state);
              $p = $reader.here;
            }
          }
          $last = 17;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x2274696d696c222c &&
            $reader.wordAt($p + 1) == 0x3a2274696d696c22) {
          $p += 9;
        } else if ($reader.wordAt($p) == 0x74696d696c22202c &&
            $reader.wordAt($p + 3) == 0x203a2274696d696c) {
          $p += 11;
        }
        if ($p != $key) {
          {
            int $value = $reader.integerAt($p);
            if ($reader.to != 0) {
              limit = $value;
              $p = $reader.to;
            } else {
              $reader.here = $p;
              limit = _read17($reader, state);
              $p = $reader.here;
            }
          }
          $last = 18;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x3a226b6e6172222c) {
          $p += 8;
        } else if ($reader.wordAt($p) == 0x226b6e617222202c &&
            $reader.wordAt($p + 2) == 0x203a226b6e617222) {
          $p += 10;
        }
        if ($p != $key) {
          {
            int $value = $reader.integerAt($p);
            if ($reader.to != 0) {
              rank = $value;
              $p = $reader.to;
            } else {
              $reader.here = $p;
              rank = _read18($reader, state);
              $p = $reader.here;
            }
          }
          $last = 19;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x3a2265746f6e222c) {
          $p += 8;
        } else if ($reader.wordAt($p) == 0x2265746f6e22202c &&
            $reader.wordAt($p + 2) == 0x203a2265746f6e22) {
          $p += 10;
        }
        if ($p != $key) {
          if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
            note = $reader.textAt($p + 1);
            $p = $reader.to;
          } else {
            $reader.here = $p;
            note = _read19($reader, state);
            $p = $reader.here;
          }
          $last = 20;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x3a2265646f63222c) {
          $p += 8;
        } else if ($reader.wordAt($p) == 0x2265646f6322202c &&
            $reader.wordAt($p + 2) == 0x203a2265646f6322) {
          $p += 10;
        }
        if ($p != $key) {
          if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
            code = $reader.textAt($p + 1);
            $p = $reader.to;
          } else {
            $reader.here = $p;
            code = _read20($reader, state);
            $p = $reader.here;
          }
          $last = 21;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x9fc3b6c37267222c &&
            $reader.wordAt($p + 3) == 0x3a22659fc3b6c372) {
          $p += 11;
        } else if ($reader.wordAt($p) == 0xc3b6c3726722202c &&
            $reader.wordAt($p + 5) == 0x203a22659fc3b6c3) {
          $p += 13;
        }
        if ($p != $key) {
          {
            int $value = $reader.integerAt($p);
            if ($reader.to != 0) {
              stateValue = $value;
              $p = $reader.to;
            } else {
              $reader.here = $p;
              stateValue = _read21($reader, state);
              $p = $reader.here;
            }
          }
          $last = 22;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x3a2268746170222c) {
          $p += 8;
        } else if ($reader.wordAt($p) == 0x226874617022202c &&
            $reader.wordAt($p + 2) == 0x203a226874617022) {
          $p += 10;
        }
        if ($p != $key) {
          if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
            pathValue = $reader.textAt($p + 1);
            $p = $reader.to;
          } else {
            $reader.here = $p;
            pathValue = _read22($reader, state);
            $p = $reader.here;
          }
          $last = 23;
        }
      }
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make(
        $reader,
        state,
        name,
        count,
        price,
        size,
        active,
        at,
        level,
        extra,
        meta,
        words,
        numbers,
        grid,
        scores,
        groups,
        tag,
        tags,
        page,
        limit,
        rank,
        note,
        code,
        stateValue,
        pathValue,
      );
    }
    return _readRest(
      $reader,
      state,
      $last,
      $p,
      name,
      count,
      price,
      size,
      active,
      at,
      level,
      extra,
      meta,
      words,
      numbers,
      grid,
      scores,
      groups,
      tag,
      tags,
      page,
      limit,
      rank,
      note,
      code,
      stateValue,
      pathValue,
    );
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static BodyAll? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    String? name,
    int? count,
    double? price,
    Object? size,
    Object? active,
    Object? at,
    Object? level,
    Object? extra,
    Object? meta,
    List<String>? words,
    Object? numbers,
    Object? grid,
    Object? scores,
    Object? groups,
    Object? tag,
    Object? tags,
    Object? page,
    Object? limit,
    Object? rank,
    Object? note,
    Object? code,
    Object? stateValue,
    Object? pathValue,
  ) {
    _$BodyAllDraft $o = _$BodyAllDraft()
      ..name = name
      ..count = count
      ..price = price
      ..size = size
      ..active = active
      ..at = at
      ..level = level
      ..extra = extra
      ..meta = meta
      ..words = words
      ..numbers = numbers
      ..grid = grid
      ..scores = scores
      ..groups = groups
      ..tag = tag
      ..tags = tags
      ..page = page
      ..limit = limit
      ..rank = rank
      ..note = note
      ..code = code
      ..stateValue = stateValue
      ..pathValue = pathValue;
    JsonKeys $keys = _jsonKeys;
    $p = $last == 0 ? $reader.firstAt($p) : $reader.nextAt($p);
    loop:
    while ($p != 0) {
      switch ($keys.after($last)) {
        case 0:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a22656d616e22) {
            int $at = $reader.spaceAt($p + 7);
            $reader.here = $at;
            $o.name = _read0($reader, state);
            $p = $reader.here;
            $last = 1;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 1:
          if ($reader.wordAt($p) == 0x3a22746e756f6322) {
            int $at = $reader.spaceAt($p + 8);
            {
              int $value = $reader.integerAt($at);
              if ($reader.to != 0) {
                $o.count = $value;
                $p = $reader.to;
                $last = 2;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              }
            }
          }
        case 2:
          if ($reader.wordAt($p) == 0x3a22656369727022) {
            int $at = $reader.spaceAt($p + 8);
            $reader.here = $at;
            $o.price = _read2($reader, state);
            $p = $reader.here;
            $last = 3;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 3:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a22657a697322) {
            int $at = $reader.spaceAt($p + 7);
            $reader.here = $at;
            $o.size = _read3($reader, state);
            $p = $reader.here;
            $last = 4;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 4:
          if ($reader.wordAt($p) == 0x2265766974636122 &&
              $reader.wordAt($p + 1) == 0x3a22657669746361) {
            int $at = $reader.spaceAt($p + 9);
            {
              int $value = $reader.wordAt($at);
              bool $yes = ($value & 0xffffffff) == 0x65757274;
              if ($yes || ($value & 0xffffffffff) == 0x65736c6166) {
                $o.active = $yes;
                $p = $at + ($yes ? 4 : 5);
                $last = 5;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              }
            }
          }
        case 5:
          if (($reader.wordAt($p) & 0xffffffffff) == 0x3a22746122) {
            int $at = $reader.spaceAt($p + 5);
            $reader.here = $at;
            $o.at = _read5($reader, state);
            $p = $reader.here;
            $last = 6;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 6:
          if ($reader.wordAt($p) == 0x3a226c6576656c22) {
            int $at = $reader.spaceAt($p + 8);
            $reader.here = $at;
            $o.level = _read6($reader, state);
            $p = $reader.here;
            $last = 7;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 7:
          if ($reader.wordAt($p) == 0x3a22617274786522) {
            int $at = $reader.spaceAt($p + 8);
            $reader.here = $at;
            $o.extra = _read7($reader, state);
            $p = $reader.here;
            $last = 8;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 8:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a226174656d22) {
            int $at = $reader.spaceAt($p + 7);
            $reader.here = $at;
            $o.meta = _read8($reader, state);
            $p = $reader.here;
            $last = 9;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 9:
          if ($reader.wordAt($p) == 0x3a227364726f7722) {
            int $at = $reader.spaceAt($p + 8);
            {
              List<String> $list = $reader.textsAt($at);
              if ($reader.to != 0) {
                $o.words = $list;
                $p = $reader.to;
                $last = 10;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              }
            }
          }
        case 10:
          if ($reader.wordAt($p) == 0x737265626d756e22 &&
              $reader.wordAt($p + 2) == 0x3a22737265626d75) {
            int $at = $reader.spaceAt($p + 10);
            $reader.here = $at;
            $o.numbers = _read10($reader, state);
            $p = $reader.here;
            $last = 11;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 11:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a226469726722) {
            int $at = $reader.spaceAt($p + 7);
            $reader.here = $at;
            $o.grid = _read11($reader, state);
            $p = $reader.here;
            $last = 12;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 12:
          if ($reader.wordAt($p) == 0x227365726f637322 &&
              $reader.wordAt($p + 1) == 0x3a227365726f6373) {
            int $at = $reader.spaceAt($p + 9);
            $reader.here = $at;
            $o.scores = _read12($reader, state);
            $p = $reader.here;
            $last = 13;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 13:
          if ($reader.wordAt($p) == 0x227370756f726722 &&
              $reader.wordAt($p + 1) == 0x3a227370756f7267) {
            int $at = $reader.spaceAt($p + 9);
            $reader.here = $at;
            $o.groups = _read13($reader, state);
            $p = $reader.here;
            $last = 14;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 14:
          if (($reader.wordAt($p) & 0xffffffffffff) == 0x3a2267617422) {
            int $at = $reader.spaceAt($p + 6);
            if ($reader.byteAt($at) == 0x7b) {
              $reader.enter($at + 1);
              $o.tag = $reader.object($BodyTagDto, state) as BodyTag;
              $p = $reader.here;
              $last = 15;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            } else {
              $reader.here = $at;
              $o.tag = _read14($reader, state);
              $p = $reader.here;
              $last = 15;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 15:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a227367617422) {
            int $at = $reader.spaceAt($p + 7);
            if ($reader.byteAt($at) == 0x5b) {
              List<BodyTag> $list = <BodyTag>[];
              $p = $reader.spaceAt($at + 1);
              if ($reader.byteAt($p) != 0x5d) {
                while (true) {
                  if ($reader.byteAt($p) != 0x7b) $reader.giveUp();
                  $reader.enter($p + 1);
                  $list.add($reader.object($BodyTagDto, state) as BodyTag);
                  $p = $reader.spaceAt($reader.here);
                  if ($reader.byteAt($p) != 0x2c) break;
                  $p = $reader.spaceAt($p + 1);
                }
                if ($reader.byteAt($p) != 0x5d) $reader.giveUp();
              }
              $p++;
              $o.tags = $list;
              $last = 16;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 16:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a226567617022) {
            int $at = $reader.spaceAt($p + 7);
            {
              int $value = $reader.integerAt($at);
              if ($reader.to != 0) {
                $o.page = $value;
                $p = $reader.to;
                $last = 17;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              }
            }
          }
        case 17:
          if ($reader.wordAt($p) == 0x3a2274696d696c22) {
            int $at = $reader.spaceAt($p + 8);
            {
              int $value = $reader.integerAt($at);
              if ($reader.to != 0) {
                $o.limit = $value;
                $p = $reader.to;
                $last = 18;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              }
            }
          }
        case 18:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a226b6e617222) {
            int $at = $reader.spaceAt($p + 7);
            {
              int $value = $reader.integerAt($at);
              if ($reader.to != 0) {
                $o.rank = $value;
                $p = $reader.to;
                $last = 19;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              }
            }
          }
        case 19:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a2265746f6e22) {
            int $at = $reader.spaceAt($p + 7);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.note = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 20;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            } else {
              $reader.here = $at;
              $o.note = _read19($reader, state);
              $p = $reader.here;
              $last = 20;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 20:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a2265646f6322) {
            int $at = $reader.spaceAt($p + 7);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.code = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 21;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            } else {
              $reader.here = $at;
              $o.code = _read20($reader, state);
              $p = $reader.here;
              $last = 21;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 21:
          if ($reader.wordAt($p) == 0x659fc3b6c3726722 &&
              $reader.wordAt($p + 2) == 0x3a22659fc3b6c372) {
            int $at = $reader.spaceAt($p + 10);
            {
              int $value = $reader.integerAt($at);
              if ($reader.to != 0) {
                $o.stateValue = $value;
                $p = $reader.to;
                $last = 22;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              } else {
                $reader.here = $at;
                $o.stateValue = _read21($reader, state);
                $p = $reader.here;
                $last = 22;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              }
            }
          }
        case 22:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a226874617022) {
            int $at = $reader.spaceAt($p + 7);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.pathValue = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 23;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            } else {
              $reader.here = $at;
              $o.pathValue = _read22($reader, state);
              $p = $reader.here;
              $last = 23;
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
        case 1:
          $o.count = _read1($reader, state);
        case 2:
          $o.price = _read2($reader, state);
        case 3:
          $o.size = _read3($reader, state);
        case 4:
          $o.active = _read4($reader, state);
        case 5:
          $o.at = _read5($reader, state);
        case 6:
          $o.level = _read6($reader, state);
        case 7:
          $o.extra = _read7($reader, state);
        case 8:
          $o.meta = _read8($reader, state);
        case 9:
          $o.words = _read9($reader, state);
        case 10:
          $o.numbers = _read10($reader, state);
        case 11:
          $o.grid = _read11($reader, state);
        case 12:
          $o.scores = _read12($reader, state);
        case 13:
          $o.groups = _read13($reader, state);
        case 14:
          $o.tag = _read14($reader, state);
        case 15:
          $o.tags = _read15($reader, state);
        case 16:
          $o.page = _read16($reader, state);
        case 17:
          $o.limit = _read17($reader, state);
        case 18:
          $o.rank = _read18($reader, state);
        case 19:
          $o.note = _read19($reader, state);
        case 20:
          $o.code = _read20($reader, state);
        case 21:
          $o.stateValue = _read21($reader, state);
        case 22:
          $o.pathValue = _read22($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make(
      $reader,
      state,
      $o.name,
      $o.count,
      $o.price,
      $o.size,
      $o.active,
      $o.at,
      $o.level,
      $o.extra,
      $o.meta,
      $o.words,
      $o.numbers,
      $o.grid,
      $o.scores,
      $o.groups,
      $o.tag,
      $o.tags,
      $o.page,
      $o.limit,
      $o.rank,
      $o.note,
      $o.code,
      $o.stateValue,
      $o.pathValue,
    );
  }

  static String _read0(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? name;
    name = state.string($reader.string(), path, 'name', _messages, trim: true);
    if (name == null || name is Undefined) $reader.giveUp();

    return name as String;
  }

  static int _read1(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? count;
    count = state.integer($reader.integer(), path, 'count', _messages);
    if (count == null || count is Undefined) $reader.giveUp();

    return count as int;
  }

  static double _read2(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? price;
    price = state.decimal($reader.number(), path, 'price', _messages);
    if (price == null || price is Undefined) $reader.giveUp();

    return price as double;
  }

  static Object? _read3(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? size;
    size = state.number($reader.number(), path, 'size', _messages);

    return size;
  }

  static Object? _read4(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? active;
    active = state.boolean($reader.boolean(), path, 'active', _messages);

    return active;
  }

  static Object? _read5(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? at;
    at = state.date($reader.string(), path, 'at', _messages);
    if (at is Invalid) $reader.giveUp();

    return at;
  }

  static Object? _read6(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? level;
    level = state.enumName(
      $reader.string(),
      path,
      'level',
      _messages,
      const <String>['low', 'high'],
    );
    if (level is String) {
      level = switch (level) {
        'low' => Level.low,
        _ => Level.high,
      };
    }
    if (level is Invalid) $reader.giveUp();

    return level;
  }

  static Object? _read7(JsonBodyReader $reader, DtoState state) {
    Object? extra;
    extra = $reader.value();

    return extra;
  }

  static Object? _read8(JsonBodyReader $reader, DtoState state) {
    Object? meta;
    meta = $reader.map();

    return meta;
  }

  static List<String> _read9(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? words;
    if ($reader.startList()) {
      List<String> o0 = <String>[];
      for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
        Object? x0;
        x0 = state.string($reader.string(), path, 0, _messages);
        if (x0 == null || x0 is Undefined) $reader.giveUp();
        o0.add(x0 as String);
      }
      words = o0;
    } else {
      words = null;
    }
    if (words == null || words is Undefined) $reader.giveUp();

    return words as List<String>;
  }

  static Object? _read10(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? numbers;
    if ($reader.startList()) {
      List<int?> o0 = <int?>[];
      for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
        Object? x0;
        x0 = state.integer($reader.integer(), path, 0, _messages);
        o0.add(x0 is Undefined ? null : x0 as int?);
      }
      numbers = o0;
    } else {
      numbers = null;
    }

    return numbers;
  }

  static Object? _read11(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? grid;
    if ($reader.startList()) {
      List<List<double>> o0 = <List<double>>[];
      for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
        Object? x0;
        if ($reader.startList()) {
          List<double> o1 = <double>[];
          for (bool k1 = $reader.firstItem(); k1; k1 = $reader.nextItem()) {
            Object? x1;
            x1 = state.decimal($reader.number(), path, 0, _messages);
            if (x1 == null || x1 is Undefined) $reader.giveUp();
            o1.add(x1 as double);
          }
          x0 = o1;
        } else {
          x0 = null;
        }
        if (x0 == null || x0 is Undefined) $reader.giveUp();
        o0.add(x0 as List<double>);
      }
      grid = o0;
    } else {
      grid = null;
    }

    return grid;
  }

  static Object? _read12(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? scores;
    if ($reader.startObject()) {
      Map<String, int> o0 = <String, int>{};
      for (
        String? k0 = $reader.firstText();
        k0 != null;
        k0 = $reader.nextText()
      ) {
        Object? x0;
        x0 = state.integer($reader.integer(), path, k0, _messages);
        if (x0 == null || x0 is Undefined) $reader.giveUp();
        o0[k0] = x0 as int;
      }
      scores = o0;
    } else {
      scores = null;
    }

    return scores;
  }

  static Object? _read13(JsonBodyReader $reader, DtoState state) {
    Object? groups;
    if ($reader.startObject()) {
      Map<String, List<BodyTag>> o0 = <String, List<BodyTag>>{};
      for (
        String? k0 = $reader.firstText();
        k0 != null;
        k0 = $reader.nextText()
      ) {
        Object? x0;
        if ($reader.startList()) {
          List<BodyTag> o1 = <BodyTag>[];
          for (bool k1 = $reader.firstItem(); k1; k1 = $reader.nextItem()) {
            Object? x1;
            x1 = $reader.startObject()
                ? $reader.object($BodyTagDto, state)
                : null;
            if (x1 == null || x1 is Undefined) $reader.giveUp();
            o1.add(x1 as BodyTag);
          }
          x0 = o1;
        } else {
          x0 = null;
        }
        if (x0 == null || x0 is Undefined) $reader.giveUp();
        o0[k0] = x0 as List<BodyTag>;
      }
      groups = o0;
    } else {
      groups = null;
    }

    return groups;
  }

  static Object? _read14(JsonBodyReader $reader, DtoState state) {
    Object? tag;
    tag = $reader.startObject() ? $reader.object($BodyTagDto, state) : null;

    return tag;
  }

  static Object? _read15(JsonBodyReader $reader, DtoState state) {
    Object? tags;
    if ($reader.startList()) {
      List<BodyTag> o0 = <BodyTag>[];
      for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
        Object? x0;
        x0 = $reader.startObject() ? $reader.object($BodyTagDto, state) : null;
        if (x0 == null || x0 is Undefined) $reader.giveUp();
        o0.add(x0 as BodyTag);
      }
      tags = o0;
    } else {
      tags = null;
    }

    return tags;
  }

  static Object? _read16(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? page;
    page = state.integer($reader.integer(), path, 'page', _messages);

    return page;
  }

  static Object? _read17(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? limit;
    limit = state.integer($reader.integer(), path, 'limit', _messages);

    return limit;
  }

  static Object? _read18(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? rank;
    rank = state.integer($reader.integer(), path, 'rank', _messages);
    if (rank is Undefined) $reader.giveUp();

    return rank;
  }

  static Object? _read19(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? note;
    note = state.string($reader.string(), path, 'note', _messages);

    return note;
  }

  static Object? _read20(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? code;
    code = state.string($reader.string(), path, 'code', _messages);

    return code;
  }

  static Object? _read21(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? stateValue;
    stateValue = state.integer($reader.integer(), path, 'größe', _messages);

    return stateValue;
  }

  static Object? _read22(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? pathValue;
    pathValue = state.string($reader.string(), path, 'path', _messages);

    return pathValue;
  }

  @pragma('vm:prefer-inline')
  static BodyAll? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? name,
    Object? count,
    Object? price,
    Object? size,
    Object? active,
    Object? at,
    Object? level,
    Object? extra,
    Object? meta,
    Object? words,
    Object? numbers,
    Object? grid,
    Object? scores,
    Object? groups,
    Object? tag,
    Object? tags,
    Object? page,
    Object? limit,
    Object? rank,
    Object? note,
    Object? code,
    Object? stateValue,
    Object? pathValue,
  ) {
    const List<Object> path = <Object>[];
    if (name == null) $reader.giveUp();
    if (count == null) $reader.giveUp();
    if (price == null) $reader.giveUp();
    if (active == null) $reader.giveUp();
    if (words == null || state.emptyList(words)) $reader.giveUp();
    if (tags == null) $reader.giveUp();
    if (page == null) $reader.giveUp();
    if (limit == null) $reader.giveUp();
    if (rank == null) $reader.giveUp();
    $reader.end();
    if ($reader.isDone) state.attributes(path, _attributes);
    int issuesBefore = state.issues.length;
    if (name is String) {
      if (!(name.runes.length >= 2)) {
        state.fail(
          path,
          'name',
          IssueCodes.minLength,
          DefaultMessages.minLength,
          name,
          params: const <String, Object?>{'min': 2},
          messages: _messages,
        );
      }
    }
    if (count is int) {
      if (!(const Even().check(count, state.context(path, 'count', count)))) {
        state.failRule(const Even(), path, 'count', count, _messages);
      }
    }
    if (words is List<String>) {
      if (!(words.length <= 3)) {
        state.fail(
          path,
          'words',
          IssueCodes.maxItems,
          DefaultMessages.maxItems,
          words,
          params: const <String, Object?>{'max': 3},
          messages: _messages,
        );
      }
    }
    if (page is int) {
      if (!(page >= 1)) {
        state.fail(
          path,
          'page',
          IssueCodes.min,
          DefaultMessages.min,
          page,
          params: const <String, Object?>{'min': 1},
          messages: _messages,
        );
      }
    }
    int limitIssuesBeforeRules = state.issues.length;
    if (limit is int) {
      if (!(limit <= 50)) {
        state.fail(
          path,
          'limit',
          IssueCodes.max,
          DefaultMessages.max,
          limit,
          params: const <String, Object?>{'max': 50},
          messages: _messages,
        );
      }
    }
    if (state.dropIssuesAfter(limitIssuesBeforeRules)) limit = undefined;
    if (code is String) {
      if (!(const NeedsLevel().check(
        code,
        state.context(path, 'code', code),
      ))) {
        state.failRule(const NeedsLevel(), path, 'code', code, _messages);
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return BodyAll(
      name: name as String,
      count: count as int,
      price: price as double,
      size: size is Undefined ? null : size as num?,
      active: active is Undefined ? true : active as bool,
      at: at is Undefined ? null : at as DateTime?,
      level: level is Undefined ? null : level as Level?,
      extra: extra is Undefined ? null : extra,
      meta: meta is Undefined ? null : meta as Map<String, dynamic>?,
      words: words as List<String>,
      numbers: numbers is Undefined ? null : numbers as List<int?>?,
      grid: grid is Undefined ? null : grid as List<List<double>>?,
      scores: scores is Undefined ? null : scores as Map<String, int>?,
      groups: groups is Undefined
          ? null
          : groups as Map<String, List<BodyTag>>?,
      tag: tag is Undefined ? null : tag as BodyTag?,
      tags: tags is Undefined ? const <BodyTag>[] : tags as List<BodyTag>,
      page: page is Undefined ? 1 : page as int,
      limit: limit is Undefined ? 10 : limit as int,
      rank: rank is Undefined
          ? const Maybe<int>.missing()
          : Maybe<int>(rank as int),
      note: note is Undefined
          ? const Maybe<String?>.missing()
          : Maybe<String?>(note as String?),
      code: code is Undefined ? null : code as String?,
      state: stateValue is Undefined ? null : stateValue as int?,
      path: pathValue is Undefined ? null : pathValue as String?,
    );
  }

  @override
  BodyAll fromMap(Map<String, dynamic> map) {
    return BodyAll(
      name: map['name'] as String,
      count: (map['count'] as num).toInt(),
      price: (map['price'] as num).toDouble(),
      size: map['size'] == null ? null : (map['size'] as num),
      active: map.containsKey('active') ? map['active'] as bool : true,
      at: map['at'] == null
          ? null
          : (DateTime.parse(map['at'] as String).toUtc()),
      level: map['level'] == null
          ? null
          : (Level.values.byName(map['level'] as String)),
      extra: map['extra'],
      meta: map['meta'] == null ? null : (map['meta'] as Map<String, dynamic>),
      words: <String>[
        for (Object? x0 in map['words'] as List<dynamic>) x0 as String,
      ],
      numbers: map['numbers'] == null
          ? null
          : (<int?>[
              for (Object? x0 in map['numbers'] as List<dynamic>)
                x0 == null ? null : ((x0 as num).toInt()),
            ]),
      grid: map['grid'] == null
          ? null
          : (<List<double>>[
              for (Object? x0 in map['grid'] as List<dynamic>)
                <double>[
                  for (Object? x1 in x0 as List<dynamic>)
                    (x1 as num).toDouble(),
                ],
            ]),
      scores: map['scores'] == null
          ? null
          : (<String, int>{
              for (MapEntry<dynamic, dynamic> x0
                  in (map['scores'] as Map<dynamic, dynamic>).entries)
                x0.key as String: (x0.value as num).toInt(),
            }),
      groups: map['groups'] == null
          ? null
          : (<String, List<BodyTag>>{
              for (MapEntry<dynamic, dynamic> x0
                  in (map['groups'] as Map<dynamic, dynamic>).entries)
                x0.key as String: <BodyTag>[
                  for (Object? x1 in x0.value as List<dynamic>)
                    $BodyTagDto.fromMap(x1 as Map<String, dynamic>),
                ],
            }),
      tag: map['tag'] == null
          ? null
          : ($BodyTagDto.fromMap(map['tag'] as Map<String, dynamic>)),
      tags: map.containsKey('tags')
          ? <BodyTag>[
              for (Object? x0 in map['tags'] as List<dynamic>)
                $BodyTagDto.fromMap(x0 as Map<String, dynamic>),
            ]
          : const <BodyTag>[],
      page: map.containsKey('page') ? (map['page'] as num).toInt() : 1,
      limit: map.containsKey('limit') ? (map['limit'] as num).toInt() : 10,
      rank: map.containsKey('rank')
          ? Maybe<int>((map['rank'] as num).toInt())
          : const Maybe<int>.missing(),
      note: map.containsKey('note')
          ? Maybe<String?>(map['note'] == null ? null : (map['note'] as String))
          : const Maybe<String?>.missing(),
      code: map['code'] == null ? null : (map['code'] as String),
      state: map['größe'] == null ? null : ((map['größe'] as num).toInt()),
      path: map['path'] == null ? null : (map['path'] as String),
    );
  }

  @override
  Map<String, dynamic> toMap(BodyAll dto) {
    DateTime? at = dto.at;
    Level? level = dto.level;
    Map<String, List<BodyTag>>? groups = dto.groups;
    BodyTag? tag = dto.tag;
    return <String, dynamic>{
      'name': dto.name,
      'count': dto.count,
      'price': dto.price,
      'size': dto.size,
      'active': dto.active,
      'at': at == null ? null : at.toIso8601String(),
      'level': level == null ? null : level.name,
      'extra': dto.extra,
      'meta': dto.meta,
      'words': dto.words,
      'numbers': dto.numbers,
      'grid': dto.grid,
      'scores': dto.scores,
      'groups': groups == null
          ? null
          : <String, dynamic>{
              for (MapEntry<String, List<BodyTag>> x0 in groups.entries)
                x0.key: <dynamic>[
                  for (BodyTag x1 in x0.value) $BodyTagDto.toMap(x1),
                ],
            },
      'tag': tag == null ? null : $BodyTagDto.toMap(tag),
      'tags': <dynamic>[for (BodyTag x0 in dto.tags) $BodyTagDto.toMap(x0)],
      'page': dto.page,
      'limit': dto.limit,
      if (dto.rank case Maybe<int>(isPresent: true, value: int rank))
        'rank': rank,
      if (dto.note case Maybe<String?>(isPresent: true, value: String? note))
        'note': note,
      'code': dto.code,
      'größe': dto.state,
      'path': dto.path,
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeBodyAll(object as BodyAll, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    Map<String, dynamic> schema = <String, dynamic>{
      'type': 'object',
      'title': 'BodyAll',
      'properties': <String, dynamic>{
        'name': <String, dynamic>{'type': 'string', 'minLength': 2},
        'count': <String, dynamic>{'type': 'integer'},
        'price': <String, dynamic>{'type': 'number'},
        'size': <String, dynamic>{
          'type': <dynamic>['number', 'null'],
        },
        'active': <String, dynamic>{'type': 'boolean', 'default': true},
        'at': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
          'format': 'date-time',
        },
        'level': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
          'title': 'Level',
          'enum': <dynamic>['low', 'high'],
        },
        'extra': <String, dynamic>{
          'anyOf': <dynamic>[
            <String, dynamic>{},
            <String, dynamic>{'type': 'null'},
          ],
        },
        'meta': <String, dynamic>{
          'type': <dynamic>['object', 'null'],
        },
        'words': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'type': 'string'},
          'maxItems': 3,
        },
        'numbers': <String, dynamic>{
          'type': <dynamic>['array', 'null'],
          'items': <String, dynamic>{
            'type': <dynamic>['integer', 'null'],
          },
        },
        'grid': <String, dynamic>{
          'type': <dynamic>['array', 'null'],
          'items': <String, dynamic>{
            'type': 'array',
            'items': <String, dynamic>{'type': 'number'},
          },
        },
        'scores': <String, dynamic>{
          'type': <dynamic>['object', 'null'],
          'additionalProperties': <String, dynamic>{'type': 'integer'},
        },
        'groups': <String, dynamic>{
          'type': <dynamic>['object', 'null'],
          'additionalProperties': <String, dynamic>{
            'type': 'array',
            'items': <String, dynamic>{'\$ref': '#/\$defs/BodyTag'},
          },
        },
        'tag': <String, dynamic>{
          'anyOf': <dynamic>[
            <String, dynamic>{'\$ref': '#/\$defs/BodyTag'},
            <String, dynamic>{'type': 'null'},
          ],
        },
        'tags': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'\$ref': '#/\$defs/BodyTag'},
          'default': <dynamic>[],
        },
        'page': <String, dynamic>{
          'type': 'integer',
          'minimum': 1,
          'default': 1,
        },
        'limit': <String, dynamic>{
          'type': 'integer',
          'maximum': 50,
          'default': 10,
        },
        'rank': <String, dynamic>{'type': 'integer'},
        'note': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
        },
        'code': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
        },
        'größe': <String, dynamic>{
          'type': <dynamic>['integer', 'null'],
          'description': 'a key with a letter that is not ASCII, and the names that the\ngenerated code uses for itself',
        },
        'path': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
        },
      },
      'required': <dynamic>['name', 'count', 'price', 'words'],
      '\$defs': <String, dynamic>{
        'BodyTag': <String, dynamic>{
          'type': 'object',
          'title': 'BodyTag',
          'properties': <String, dynamic>{
            'name': <String, dynamic>{'type': 'string', 'maxLength': 5},
            'children': <String, dynamic>{
              'type': <dynamic>['array', 'null'],
              'items': <String, dynamic>{'\$ref': '#/\$defs/BodyTag'},
            },
          },
          'required': <dynamic>['name'],
          'additionalProperties': false,
        },
      },
    };
    JsonSchemaTools.merge(schema, <String>[
      'properties',
      'count',
    ], const Even().toJsonSchema());
    JsonSchemaTools.merge(schema, <String>[
      'properties',
      'code',
    ], const NeedsLevel().toJsonSchema());
    return schema;
  }
}

/// Writes the JSON of [BodyAll], as `toMap()` gives it.
void $writeBodyAll(BodyAll dto, JsonWriter writer) {
  writer.startObject();
  writer.key('name');
  writer.string(dto.name);
  writer.key('count');
  writer.integer(dto.count);
  writer.key('price');
  writer.value(dto.price);
  writer.key('size');
  writer.value(dto.size);
  writer.key('active');
  writer.boolean(dto.active);
  writer.key('at');
  writer.dateTime(dto.at);
  writer.key('level');
  writer.string(dto.level?.name);
  writer.key('extra');
  writer.value(dto.extra);
  writer.key('meta');
  writer.value(dto.meta);
  writer.key('words');
  writer.value(dto.words);
  writer.key('numbers');
  writer.value(dto.numbers);
  writer.key('grid');
  writer.value(dto.grid);
  writer.key('scores');
  writer.value(dto.scores);
  writer.key('groups');
  {
    Map<String, List<BodyTag>>? groups = dto.groups;
    writer.value(
      groups == null
          ? null
          : <String, dynamic>{
              for (MapEntry<String, List<BodyTag>> x0 in groups.entries)
                x0.key: <dynamic>[
                  for (BodyTag x1 in x0.value) $BodyTagDto.toMap(x1),
                ],
            },
    );
  }
  writer.key('tag');
  if (dto.tag case final $v?) {
    $writeBodyTag($v, writer);
  } else {
    writer.value(null);
  }
  writer.key('tags');
  writer.value(<dynamic>[for (BodyTag x0 in dto.tags) $BodyTagDto.toMap(x0)]);
  writer.key('page');
  writer.integer(dto.page);
  writer.key('limit');
  writer.integer(dto.limit);
  if (dto.rank case Maybe<int>(isPresent: true, value: int rank)) {
    writer.key('rank');
    writer.integer(rank);
  }
  if (dto.note case Maybe<String?>(isPresent: true, value: String? note)) {
    writer.key('note');
    writer.string(note);
  }
  writer.key('code');
  writer.string(dto.code);
  writer.key('größe');
  writer.integer(dto.state);
  writer.key('path');
  writer.string(dto.path);
  writer.endObject();
}

/// The values of a [BodyAll] while its JSON is read.
final class _$BodyAllDraft {
  String? name;
  int? count;
  double? price;
  Object? size = undefined;
  Object? active = undefined;
  Object? at = undefined;
  Object? level = undefined;
  Object? extra = undefined;
  Object? meta = undefined;
  List<String>? words;
  Object? numbers = undefined;
  Object? grid = undefined;
  Object? scores = undefined;
  Object? groups = undefined;
  Object? tag = undefined;
  Object? tags = undefined;
  Object? page = undefined;
  Object? limit = undefined;
  Object? rank = undefined;
  Object? note = undefined;
  Object? code = undefined;
  Object? stateValue = undefined;
  Object? pathValue = undefined;
}

/// The checks, the converter and the JSON Schema of [BodyBlank].
const DtoSchema<BodyBlank> $BodyBlankDto = _$BodyBlankDto();

class _$BodyBlankDto extends DtoSchema<BodyBlank>
    implements JsonObjectWriter, JsonObjectReader {
  const _$BodyBlankDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'text',
    'at',
    'count',
    'on',
  ]);
  static final JsonRun _textKey = JsonRun('{"text":');
  static final JsonRun _atKey = JsonRun(',"at":');
  static final JsonRun _countKey = JsonRun(',"count":');
  static final JsonRun _onKey = JsonRun(',"on":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => BodyBlank;

  @override
  String get name => 'BodyBlank';

  @override
  bool get hasChecks => true;

  @override
  bool get usesRequiredWhen => false;

  @override
  BodyBlank? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // text: String?
    Object? text = state.string(
      state.read(input, 'text', emptyToNull: true, trim: true),
      path,
      'text',
      _messages,
      trim: true,
    );
    // at: DateTime?
    Object? at = state.date(
      state.read(input, 'at', emptyToNull: true, trim: true),
      path,
      'at',
      _messages,
    );
    // count: int?
    Object? count = state.integer(
      state.read(input, 'count', emptyToNull: true, trim: true),
      path,
      'count',
      _messages,
      coerce: true,
    );
    // on: bool?
    Object? onValue = state.boolean(
      state.read(input, 'on', emptyToNull: true, trim: true),
      path,
      'on',
      _messages,
      coerce: true,
    );
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return BodyBlank(
      text: text is Undefined ? null : text as String?,
      at: at is Undefined ? null : at as DateTime?,
      count: count is Undefined ? null : count as int?,
      on: onValue is Undefined ? null : onValue as bool?,
    );
  }

  @override
  BodyBlank? readObject(JsonBodyReader $reader, DtoState state) {
    Object? text = undefined;
    Object? at = undefined;
    Object? count = undefined;
    Object? onValue = undefined;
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
          $reader.here = $p;
          text = _read0($reader, state);
          $p = $reader.here;
          $last = 1;
        }
      }
      {
        int $key = $p;
        if (($reader.wordAt($p) & 0xffffffffffff) == 0x3a227461222c) {
          $p += 6;
        } else if ($reader.wordAt($p) == 0x203a22746122202c) {
          $p += 8;
        }
        if ($p != $key) {
          $reader.here = $p;
          at = _read1($reader, state);
          $p = $reader.here;
          $last = 2;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x22746e756f63222c &&
            $reader.wordAt($p + 1) == 0x3a22746e756f6322) {
          $p += 9;
        } else if ($reader.wordAt($p) == 0x746e756f6322202c &&
            $reader.wordAt($p + 3) == 0x203a22746e756f63) {
          $p += 11;
        }
        if ($p != $key) {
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
        }
      }
      {
        int $key = $p;
        if (($reader.wordAt($p) & 0xffffffffffff) == 0x3a226e6f222c) {
          $p += 6;
        } else if ($reader.wordAt($p) == 0x203a226e6f22202c) {
          $p += 8;
        }
        if ($p != $key) {
          {
            int $value = $reader.wordAt($p);
            bool $yes = ($value & 0xffffffff) == 0x65757274;
            if ($yes || ($value & 0xffffffffff) == 0x65736c6166) {
              onValue = $yes;
              $p = $p + ($yes ? 4 : 5);
            } else {
              $reader.here = $p;
              onValue = _read3($reader, state);
              $p = $reader.here;
            }
          }
          $last = 4;
        }
      }
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make($reader, state, text, at, count, onValue);
    }
    return _readRest($reader, state, $last, $p, text, at, count, onValue);
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static BodyBlank? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    Object? text,
    Object? at,
    Object? count,
    Object? onValue,
  ) {
    _$BodyBlankDraft $o = _$BodyBlankDraft()
      ..text = text
      ..at = at
      ..count = count
      ..onValue = onValue;
    JsonKeys $keys = _jsonKeys;
    $p = $last == 0 ? $reader.firstAt($p) : $reader.nextAt($p);
    loop:
    while ($p != 0) {
      switch ($keys.after($last)) {
        case 0:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a227478657422) {
            int $at = $reader.spaceAt($p + 7);
            $reader.here = $at;
            $o.text = _read0($reader, state);
            $p = $reader.here;
            $last = 1;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 1:
          if (($reader.wordAt($p) & 0xffffffffff) == 0x3a22746122) {
            int $at = $reader.spaceAt($p + 5);
            $reader.here = $at;
            $o.at = _read1($reader, state);
            $p = $reader.here;
            $last = 2;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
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
              } else {
                $reader.here = $at;
                $o.count = _read2($reader, state);
                $p = $reader.here;
                $last = 3;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              }
            }
          }
        case 3:
          if (($reader.wordAt($p) & 0xffffffffff) == 0x3a226e6f22) {
            int $at = $reader.spaceAt($p + 5);
            {
              int $value = $reader.wordAt($at);
              bool $yes = ($value & 0xffffffff) == 0x65757274;
              if ($yes || ($value & 0xffffffffff) == 0x65736c6166) {
                $o.onValue = $yes;
                $p = $at + ($yes ? 4 : 5);
                $last = 4;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              } else {
                $reader.here = $at;
                $o.onValue = _read3($reader, state);
                $p = $reader.here;
                $last = 4;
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
          $o.text = _read0($reader, state);
        case 1:
          $o.at = _read1($reader, state);
        case 2:
          $o.count = _read2($reader, state);
        case 3:
          $o.onValue = _read3($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make($reader, state, $o.text, $o.at, $o.count, $o.onValue);
  }

  static Object? _read0(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? text;
    text = state.string(
      $reader.filled(trim: true),
      path,
      'text',
      _messages,
      trim: true,
    );

    return text;
  }

  static Object? _read1(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? at;
    at = state.date($reader.filled(trim: true), path, 'at', _messages);
    if (at is Invalid) $reader.giveUp();

    return at;
  }

  static Object? _read2(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? count;
    count = state.integer(
      $reader.integer(),
      path,
      'count',
      _messages,
      coerce: true,
    );

    return count;
  }

  static Object? _read3(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? onValue;
    onValue = state.boolean(
      $reader.boolean(),
      path,
      'on',
      _messages,
      coerce: true,
    );

    return onValue;
  }

  @pragma('vm:prefer-inline')
  static BodyBlank? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? text,
    Object? at,
    Object? count,
    Object? onValue,
  ) {
    $reader.end();
    return BodyBlank(
      text: text is Undefined ? null : text as String?,
      at: at is Undefined ? null : at as DateTime?,
      count: count is Undefined ? null : count as int?,
      on: onValue is Undefined ? null : onValue as bool?,
    );
  }

  @override
  void crossCheck(BodyBlank dto, DtoState state, List<Object> path) {
    dto.validate(DtoErrors(state, path));
  }

  @override
  BodyBlank fromMap(Map<String, dynamic> map) {
    return BodyBlank(
      text: map['text'] == null ? null : (map['text'] as String),
      at: map['at'] == null
          ? null
          : (DateTime.parse(map['at'] as String).toUtc()),
      count: map['count'] == null ? null : ((map['count'] as num).toInt()),
      on: map['on'] == null ? null : (map['on'] as bool),
    );
  }

  @override
  Map<String, dynamic> toMap(BodyBlank dto) {
    DateTime? at = dto.at;
    return <String, dynamic>{
      'text': dto.text,
      'at': at == null ? null : at.toIso8601String(),
      'count': dto.count,
      'on': dto.on,
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeBodyBlank(object as BodyBlank, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'BodyBlank',
      'properties': <String, dynamic>{
        'text': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
        },
        'at': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
          'format': 'date-time',
        },
        'count': <String, dynamic>{
          'type': <dynamic>['integer', 'null'],
        },
        'on': <String, dynamic>{
          'type': <dynamic>['boolean', 'null'],
        },
      },
    };
  }
}

/// Writes the JSON of [BodyBlank], as `toMap()` gives it.
void $writeBodyBlank(BodyBlank dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int atValue = writer.begin();
    writer.word(atValue, 0x3a2274786574227b);
    atValue += 8;
    writer.end(atValue);
    writer.string(dto.text);
    atValue = writer.begin();
    writer.word(atValue, 0x3a227461222c);
    atValue += 6;
    writer.end(atValue);
    writer.dateTime(dto.at);
    atValue = writer.begin();
    writer.word(atValue, 0x22746e756f63222c);
    writer.word(atValue + 8, 0x3a);
    atValue += 9;
    writer.end(atValue);
    writer.integer(dto.count);
    atValue = writer.begin();
    writer.word(atValue, 0x3a226e6f222c);
    atValue += 6;
    writer.end(atValue);
    writer.boolean(dto.on);
    atValue = writer.begin();
    writer.word(atValue, 0x7d);
    atValue += 1;
    writer.end(atValue);
    return;
  }
  writer.run(_$BodyBlankDto._textKey);
  writer.string(dto.text);
  writer.run(_$BodyBlankDto._atKey);
  writer.dateTime(dto.at);
  writer.run(_$BodyBlankDto._countKey);
  writer.integer(dto.count);
  writer.run(_$BodyBlankDto._onKey);
  writer.boolean(dto.on);
  writer.run(_$BodyBlankDto._end);
}

/// The values of a [BodyBlank] while its JSON is read.
final class _$BodyBlankDraft {
  Object? text = undefined;
  Object? at = undefined;
  Object? count = undefined;
  Object? onValue = undefined;
}

/// The checks, the converter and the JSON Schema of [BodyConfirmed].
const DtoSchema<BodyConfirmed> $BodyConfirmedDto = _$BodyConfirmedDto();

class _$BodyConfirmedDto extends DtoSchema<BodyConfirmed>
    implements JsonObjectWriter {
  const _$BodyConfirmedDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonRun _passwordKey = JsonRun('{"password":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => BodyConfirmed;

  @override
  String get name => 'BodyConfirmed';

  @override
  bool get usesRequiredWhen => false;

  @override
  BodyConfirmed? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // password: String
    Object? password = state.string(
      state.read(input, 'password'),
      path,
      'password',
      _messages,
    );
    if (password == null || password is Undefined)
      state.required(path, 'password', _messages);
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (password is String) {
      if (!(const Confirmed().check(
        password,
        state.context(path, 'password', password),
      ))) {
        state.failRule(
          const Confirmed(),
          path,
          'password',
          password,
          _messages,
        );
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return BodyConfirmed(password: password as String);
  }

  @override
  BodyConfirmed fromMap(Map<String, dynamic> map) {
    return BodyConfirmed(password: map['password'] as String);
  }

  @override
  Map<String, dynamic> toMap(BodyConfirmed dto) {
    return <String, dynamic>{'password': dto.password};
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeBodyConfirmed(object as BodyConfirmed, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    Map<String, dynamic> schema = <String, dynamic>{
      'type': 'object',
      'title': 'BodyConfirmed',
      'properties': <String, dynamic>{
        'password': <String, dynamic>{'type': 'string'},
      },
      'required': <dynamic>['password'],
    };
    JsonSchemaTools.merge(schema, <String>[
      'properties',
      'password',
    ], const Confirmed().toJsonSchema());
    return schema;
  }
}

/// Writes the JSON of [BodyConfirmed], as `toMap()` gives it.
void $writeBodyConfirmed(BodyConfirmed dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x6f7773736170227b);
    writer.word(at + 8, 0x223a226472);
    at += 13;
    at = writer.putText(at, dto.password);
    writer.word(at, 0x7d22);
    at += 2;
    writer.end(at);
    return;
  }
  writer.run(_$BodyConfirmedDto._passwordKey);
  writer.string(dto.password);
  writer.run(_$BodyConfirmedDto._end);
}
