// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'custom.dto.dart';

// **************************************************************************
// DoxDtoGenerator
// **************************************************************************

// ignore_for_file: type=lint

/// The checks, the converter and the JSON Schema of [CreatePost].
const DtoSchema<CreatePost> $CreatePostDto = _$CreatePostDto();

class _$CreatePostDto extends DtoSchema<CreatePost>
    implements JsonObjectWriter, JsonObjectReader {
  const _$CreatePostDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'slug',
    'scores',
    'handle',
    'handles',
  ]);
  static final JsonRun _slugKey = JsonRun('{"slug":');
  static final JsonRun _scoresKey = JsonRun(',"scores":[');
  static final JsonRun _handleKey = JsonRun('],"handle":');
  static final JsonRun _handlesKey = JsonRun(',"handles":[');
  static final JsonRun _end = JsonRun(']}');

  @override
  Type get type => CreatePost;

  @override
  String get name => 'CreatePost';

  @override
  bool get usesRequiredWhen => false;

  @override
  bool get isAsync => true;

  @override
  CreatePost? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // slug: String
    Object? slug = state.string(
      state.read(input, 'slug'),
      path,
      'slug',
      _messages,
    );
    if (slug == null || slug is Undefined)
      state.required(path, 'slug', _messages);
    // scores: List<int>
    Object? scores = state.list(
      state.read(input, 'scores'),
      path,
      'scores',
      _messages,
    );
    if (scores is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'scores'];
      List<int> o0 = <int>[];
      for (int i0 = 0; i0 < scores.length; i0++) {
        Object? x0 = state.integer(scores[i0], q0, i0, _messages);
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as int);
        }
      }
      scores = state.issues.length != b0 ? invalid : o0;
    }
    if (scores == null) state.required(path, 'scores', _messages);
    // handle: String?
    Object? handle = state.string(
      state.read(input, 'handle'),
      path,
      'handle',
      _messages,
    );
    // handles: List<String>
    Object? handles = state.list(
      state.read(input, 'handles'),
      path,
      'handles',
      _messages,
    );
    if (handles is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'handles'];
      List<String> o0 = <String>[];
      for (int i0 = 0; i0 < handles.length; i0++) {
        Object? x0 = state.string(handles[i0], q0, i0, _messages);
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as String);
        }
      }
      handles = state.issues.length != b0 ? invalid : o0;
    }
    if (handles == null) state.required(path, 'handles', _messages);
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (slug is String) {
      if (!(const Slug().check(slug, state.context(path, 'slug', slug)))) {
        state.failRule(const Slug(), path, 'slug', slug, _messages);
      }
    }
    if (scores is List<int>) {
      List<Object> q = <Object>[...path, 'scores'];
      for (int i = 0; i < scores.length; i++) {
        int v = scores[i];
        if (!(const MinValue(5).check(v, state.context(q, i, v)))) {
          state.failRule(const MinValue(5), q, i, v, _messages);
        }
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return CreatePost(
      slug: slug as String,
      scores: scores is Undefined ? const <int>[] : scores as List<int>,
      handle: handle is Undefined ? null : handle as String?,
      handles: handles is Undefined
          ? const <String>[]
          : handles as List<String>,
    );
  }

  @override
  CreatePost? readObject(JsonBodyReader $reader, DtoState state) {
    String? slug;
    Object? scores = undefined;
    Object? handle = undefined;
    Object? handles = undefined;
    int $p = $reader.here;
    int $last = 0;
    inOrder:
    {
      if ($reader.wordAt($p) == 0x203a2267756c7322) {
        $p += 8;
      } else if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a2267756c7322) {
        $p += 7;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
        slug = $reader.textAt($p + 1);
        $p = $reader.to;
      } else {
        $reader.here = $p;
        slug = _read0($reader, state);
        $p = $reader.here;
      }
      $last = 1;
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
          scores = _read1($reader, state);
          $p = $reader.here;
          $last = 2;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x656c646e6168222c &&
            $reader.wordAt($p + 2) == 0x3a22656c646e6168) {
          $p += 10;
        } else if ($reader.wordAt($p) == 0x6c646e616822202c &&
            $reader.wordAt($p + 4) == 0x203a22656c646e61) {
          $p += 12;
        }
        if ($p != $key) {
          if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
            handle = $reader.textAt($p + 1);
            $p = $reader.to;
          } else {
            $reader.here = $p;
            handle = _read2($reader, state);
            $p = $reader.here;
          }
          $last = 3;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x656c646e6168222c &&
            $reader.wordAt($p + 3) == 0x3a2273656c646e61) {
          $p += 11;
        } else if ($reader.wordAt($p) == 0x6c646e616822202c &&
            $reader.wordAt($p + 5) == 0x203a2273656c646e) {
          $p += 13;
        }
        if ($p != $key) {
          {
            List<String> $list = $reader.textsAt($p);
            if ($reader.to != 0) {
              handles = $list;
              $p = $reader.to;
            } else {
              $reader.here = $p;
              handles = _read3($reader, state);
              $p = $reader.here;
            }
          }
          $last = 4;
        }
      }
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make($reader, state, slug, scores, handle, handles);
    }
    return _readRest($reader, state, $last, $p, slug, scores, handle, handles);
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static CreatePost? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    String? slug,
    Object? scores,
    Object? handle,
    Object? handles,
  ) {
    _$CreatePostDraft $o = _$CreatePostDraft()
      ..slug = slug
      ..scores = scores
      ..handle = handle
      ..handles = handles;
    JsonKeys $keys = _jsonKeys;
    $p = $last == 0 ? $reader.firstAt($p) : $reader.nextAt($p);
    loop:
    while ($p != 0) {
      switch ($keys.after($last)) {
        case 0:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a2267756c7322) {
            int $at = $reader.spaceAt($p + 7);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.slug = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 1;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 1:
          if ($reader.wordAt($p) == 0x227365726f637322 &&
              $reader.wordAt($p + 1) == 0x3a227365726f6373) {
            int $at = $reader.spaceAt($p + 9);
            $reader.here = $at;
            $o.scores = _read1($reader, state);
            $p = $reader.here;
            $last = 2;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 2:
          if ($reader.wordAt($p) == 0x22656c646e616822 &&
              $reader.wordAt($p + 1) == 0x3a22656c646e6168) {
            int $at = $reader.spaceAt($p + 9);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.handle = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 3;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            } else {
              $reader.here = $at;
              $o.handle = _read2($reader, state);
              $p = $reader.here;
              $last = 3;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 3:
          if ($reader.wordAt($p) == 0x73656c646e616822 &&
              $reader.wordAt($p + 2) == 0x3a2273656c646e61) {
            int $at = $reader.spaceAt($p + 10);
            {
              List<String> $list = $reader.textsAt($at);
              if ($reader.to != 0) {
                $o.handles = $list;
                $p = $reader.to;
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
          $o.slug = _read0($reader, state);
        case 1:
          $o.scores = _read1($reader, state);
        case 2:
          $o.handle = _read2($reader, state);
        case 3:
          $o.handles = _read3($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make($reader, state, $o.slug, $o.scores, $o.handle, $o.handles);
  }

  static String _read0(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? slug;
    slug = state.string($reader.string(), path, 'slug', _messages);
    if (slug == null || slug is Undefined) $reader.giveUp();

    return slug as String;
  }

  static Object? _read1(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? scores;
    if ($reader.startList()) {
      List<int> o0 = <int>[];
      for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
        Object? x0;
        x0 = state.integer($reader.integer(), path, 0, _messages);
        if (x0 == null || x0 is Undefined) $reader.giveUp();
        o0.add(x0 as int);
      }
      scores = o0;
    } else {
      scores = null;
    }

    return scores;
  }

  static Object? _read2(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? handle;
    handle = state.string($reader.string(), path, 'handle', _messages);

    return handle;
  }

  static Object? _read3(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? handles;
    if ($reader.startList()) {
      List<String> o0 = <String>[];
      for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
        Object? x0;
        x0 = state.string($reader.string(), path, 0, _messages);
        if (x0 == null || x0 is Undefined) $reader.giveUp();
        o0.add(x0 as String);
      }
      handles = o0;
    } else {
      handles = null;
    }

    return handles;
  }

  @pragma('vm:prefer-inline')
  static CreatePost? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? slug,
    Object? scores,
    Object? handle,
    Object? handles,
  ) {
    const List<Object> path = <Object>[];
    if (slug == null) $reader.giveUp();
    if (scores == null) $reader.giveUp();
    if (handles == null) $reader.giveUp();
    $reader.end();
    int issuesBefore = state.issues.length;
    if (slug is String) {
      if (!(const Slug().check(slug, state.context(path, 'slug', slug)))) {
        state.failRule(const Slug(), path, 'slug', slug, _messages);
      }
    }
    if (scores is List<int>) {
      List<Object> q = <Object>[...path, 'scores'];
      for (int i = 0; i < scores.length; i++) {
        int v = scores[i];
        if (!(const MinValue(5).check(v, state.context(q, i, v)))) {
          state.failRule(const MinValue(5), q, i, v, _messages);
        }
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return CreatePost(
      slug: slug as String,
      scores: scores is Undefined ? const <int>[] : scores as List<int>,
      handle: handle is Undefined ? null : handle as String?,
      handles: handles is Undefined
          ? const <String>[]
          : handles as List<String>,
    );
  }

  @override
  Future<void> checkAsync(
    CreatePost dto,
    DtoState state,
    List<Object> path,
  ) async {
    {
      String? value = dto.handle;
      if (value != null) {
        await state.asyncRule(
          const NotTaken(),
          value,
          path,
          'handle',
          _messages,
        );
      }
    }
    {
      List<String> value = dto.handles;
      await state.asyncItems(
        const NotTaken(),
        value,
        path,
        'handles',
        _messages,
      );
    }
  }

  @override
  CreatePost fromMap(Map<String, dynamic> map) {
    return CreatePost(
      slug: map['slug'] as String,
      scores: map.containsKey('scores')
          ? <int>[
              for (Object? x0 in map['scores'] as List<dynamic>)
                (x0 as num).toInt(),
            ]
          : const <int>[],
      handle: map['handle'] == null ? null : (map['handle'] as String),
      handles: map.containsKey('handles')
          ? <String>[
              for (Object? x0 in map['handles'] as List<dynamic>) x0 as String,
            ]
          : const <String>[],
    );
  }

  @override
  Map<String, dynamic> toMap(CreatePost dto) {
    return <String, dynamic>{
      'slug': dto.slug,
      'scores': dto.scores,
      'handle': dto.handle,
      'handles': dto.handles,
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeCreatePost(object as CreatePost, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    Map<String, dynamic> schema = <String, dynamic>{
      'type': 'object',
      'title': 'CreatePost',
      'properties': <String, dynamic>{
        'slug': <String, dynamic>{'type': 'string'},
        'scores': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'type': 'integer'},
          'default': <dynamic>[],
        },
        'handle': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
        },
        'handles': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'type': 'string'},
          'default': <dynamic>[],
        },
      },
      'required': <dynamic>['slug'],
    };
    JsonSchemaTools.merge(schema, <String>[
      'properties',
      'slug',
    ], const Slug().toJsonSchema());
    JsonSchemaTools.merge(schema, <String>[
      'properties',
      'scores',
      'items',
    ], const MinValue(5).toJsonSchema());
    JsonSchemaTools.merge(schema, <String>[
      'properties',
      'handle',
    ], const NotTaken().toJsonSchema());
    JsonSchemaTools.merge(schema, <String>[
      'properties',
      'handles',
      'items',
    ], const NotTaken().toJsonSchema());
    return schema;
  }
}

/// Writes the JSON of [CreatePost], as `toMap()` gives it.
void $writeCreatePost(CreatePost dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a2267756c73227b);
    writer.word(at + 8, 0x22);
    at += 9;
    at = writer.putText(at, dto.slug);
    writer.word(at, 0x65726f6373222c22);
    writer.word(at + 8, 0x5b3a2273);
    at += 12;
    {
      List<int> scores = dto.scores;
      for (int i = 0; i < scores.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        at = writer.putInt(at, scores[i]);
      }
    }
    writer.room(at);
    writer.word(at, 0x6c646e6168222c5d);
    writer.word(at + 8, 0x3a2265);
    at += 11;
    writer.end(at);
    writer.string(dto.handle);
    at = writer.begin();
    writer.word(at, 0x656c646e6168222c);
    writer.word(at + 8, 0x5b3a2273);
    at += 12;
    {
      List<String> handles = dto.handles;
      for (int i = 0; i < handles.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.word(at, 0x22);
        at += 1;
        at = writer.putText(at, handles[i]);
        writer.word(at, 0x22);
        at += 1;
      }
    }
    writer.room(at);
    writer.word(at, 0x7d5d);
    at += 2;
    writer.end(at);
    return;
  }
  writer.run(_$CreatePostDto._slugKey);
  writer.string(dto.slug);
  writer.run(_$CreatePostDto._scoresKey);
  {
    List<int> scores = dto.scores;
    for (int i = 0; i < scores.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      writer.integer(scores[i]);
    }
  }
  writer.run(_$CreatePostDto._handleKey);
  writer.string(dto.handle);
  writer.run(_$CreatePostDto._handlesKey);
  {
    List<String> handles = dto.handles;
    for (int i = 0; i < handles.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      writer.string(handles[i]);
    }
  }
  writer.run(_$CreatePostDto._end);
}

/// The values of a [CreatePost] while its JSON is read.
final class _$CreatePostDraft {
  String? slug;
  Object? scores = undefined;
  Object? handle = undefined;
  Object? handles = undefined;
}

/// The checks, the converter and the JSON Schema of [ListPosts].
const DtoSchema<ListPosts> $ListPostsDto = _$ListPostsDto();

class _$ListPostsDto extends DtoSchema<ListPosts>
    implements JsonObjectWriter, JsonObjectReader {
  const _$ListPostsDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'page',
    'days',
    'handle',
    'color',
    'note',
  ]);

  @override
  Type get type => ListPosts;

  @override
  String get name => 'ListPosts';

  @override
  bool get usesRequiredWhen => false;

  @override
  bool get isAsync => true;

  @override
  ListPosts? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // page: int
    int pageIssuesBefore = state.issues.length;
    Object? page = state.integer(
      state.read(input, 'page', emptyToNull: true),
      path,
      'page',
      _messages,
    );
    if (page == null) state.required(path, 'page', _messages);
    if (state.dropIssuesAfter(pageIssuesBefore)) page = undefined;
    // days: Maybe<int>
    int daysIssuesBefore = state.issues.length;
    Object? days = state.integer(
      state.read(input, 'days', emptyToNull: true),
      path,
      'days',
      _messages,
    );
    if (days == null || state.sentEmpty(days, input, 'days'))
      state.required(path, 'days', _messages);
    if (state.dropIssuesAfter(daysIssuesBefore)) days = undefined;
    // handle: String?
    int handleIssuesBefore = state.issues.length;
    Object? handle = state.string(
      state.read(input, 'handle', emptyToNull: true),
      path,
      'handle',
      _messages,
    );
    if (state.dropIssuesAfter(handleIssuesBefore)) handle = undefined;
    // color: String?
    Object? color = state.string(
      state.read(input, 'color', emptyToNull: true),
      path,
      'color',
      _messages,
    );
    // note: String?
    Object? note = state.string(
      state.read(input, 'note', emptyToNull: true),
      path,
      'note',
      _messages,
    );
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    int pageIssuesBeforeRules = state.issues.length;
    if (page is int) {
      if (!(const MinValue(1).check(page, state.context(path, 'page', page)))) {
        state.failRule(const MinValue(1), path, 'page', page, _messages);
      }
    }
    if (state.dropIssuesAfter(pageIssuesBeforeRules)) page = undefined;
    if (color is String) {
      if (!(const HexColor(short: true)
          .check(color, state.context(path, 'color', color)))) {
        state.failRule(
          const HexColor(short: true),
          path,
          'color',
          color,
          _messages,
        );
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return ListPosts(
      page: page is Undefined ? 1 : page as int,
      days: days is Undefined
          ? const Maybe<int>.missing()
          : Maybe<int>(days as int),
      handle: handle is Undefined ? null : handle as String?,
      color: color is Undefined ? null : color as String?,
      note: note is Undefined ? null : note as String?,
    );
  }

  @override
  ListPosts? readObject(JsonBodyReader $reader, DtoState state) {
    Object? page = undefined;
    Object? days = undefined;
    Object? handle = undefined;
    Object? color = undefined;
    Object? note = undefined;
    int $p = $reader.here;
    int $last = 0;
    inOrder:
    {
      if ($reader.byteAt($p) == 0x2c) $reader.giveUp();
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x203a226567617022) {
          $p += 8;
        } else if (($reader.wordAt($p) & 0xffffffffffffff) ==
            0x3a226567617022) {
          $p += 7;
        }
        if ($p != $key) {
          {
            int $value = $reader.integerAt($p);
            if ($reader.to != 0) {
              page = $value;
              $p = $reader.to;
            } else {
              $reader.here = $p;
              page = _read0($reader, state);
              $p = $reader.here;
            }
          }
          $last = 1;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x3a2273796164222c) {
          $p += 8;
        } else if ($reader.wordAt($p) == 0x227379616422202c &&
            $reader.wordAt($p + 2) == 0x203a227379616422) {
          $p += 10;
        }
        if ($p != $key) {
          {
            int $value = $reader.integerAt($p);
            if ($reader.to != 0) {
              days = $value;
              $p = $reader.to;
            } else {
              $reader.here = $p;
              days = _read1($reader, state);
              $p = $reader.here;
            }
          }
          $last = 2;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x656c646e6168222c &&
            $reader.wordAt($p + 2) == 0x3a22656c646e6168) {
          $p += 10;
        } else if ($reader.wordAt($p) == 0x6c646e616822202c &&
            $reader.wordAt($p + 4) == 0x203a22656c646e61) {
          $p += 12;
        }
        if ($p != $key) {
          if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
            handle = $reader.textAt($p + 1);
            $p = $reader.to;
          } else {
            $reader.here = $p;
            handle = _read2($reader, state);
            $p = $reader.here;
          }
          $last = 3;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x22726f6c6f63222c &&
            $reader.wordAt($p + 1) == 0x3a22726f6c6f6322) {
          $p += 9;
        } else if ($reader.wordAt($p) == 0x726f6c6f6322202c &&
            $reader.wordAt($p + 3) == 0x203a22726f6c6f63) {
          $p += 11;
        }
        if ($p != $key) {
          if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
            color = $reader.textAt($p + 1);
            $p = $reader.to;
          } else {
            $reader.here = $p;
            color = _read3($reader, state);
            $p = $reader.here;
          }
          $last = 4;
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
            note = _read4($reader, state);
            $p = $reader.here;
          }
          $last = 5;
        }
      }
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make($reader, state, page, days, handle, color, note);
    }
    return _readRest(
      $reader,
      state,
      $last,
      $p,
      page,
      days,
      handle,
      color,
      note,
    );
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static ListPosts? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    Object? page,
    Object? days,
    Object? handle,
    Object? color,
    Object? note,
  ) {
    _$ListPostsDraft $o = _$ListPostsDraft()
      ..page = page
      ..days = days
      ..handle = handle
      ..color = color
      ..note = note;
    JsonKeys $keys = _jsonKeys;
    $p = $last == 0 ? $reader.firstAt($p) : $reader.nextAt($p);
    loop:
    while ($p != 0) {
      switch ($keys.after($last)) {
        case 0:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a226567617022) {
            int $at = $reader.spaceAt($p + 7);
            {
              int $value = $reader.integerAt($at);
              if ($reader.to != 0) {
                $o.page = $value;
                $p = $reader.to;
                $last = 1;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              }
            }
          }
        case 1:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a227379616422) {
            int $at = $reader.spaceAt($p + 7);
            {
              int $value = $reader.integerAt($at);
              if ($reader.to != 0) {
                $o.days = $value;
                $p = $reader.to;
                $last = 2;
                $p = $reader.nextAt($p);
                if ($p == 0) break loop;
                continue loop;
              }
            }
          }
        case 2:
          if ($reader.wordAt($p) == 0x22656c646e616822 &&
              $reader.wordAt($p + 1) == 0x3a22656c646e6168) {
            int $at = $reader.spaceAt($p + 9);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.handle = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 3;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            } else {
              $reader.here = $at;
              $o.handle = _read2($reader, state);
              $p = $reader.here;
              $last = 3;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 3:
          if ($reader.wordAt($p) == 0x3a22726f6c6f6322) {
            int $at = $reader.spaceAt($p + 8);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.color = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 4;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            } else {
              $reader.here = $at;
              $o.color = _read3($reader, state);
              $p = $reader.here;
              $last = 4;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 4:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a2265746f6e22) {
            int $at = $reader.spaceAt($p + 7);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.note = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 5;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            } else {
              $reader.here = $at;
              $o.note = _read4($reader, state);
              $p = $reader.here;
              $last = 5;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
      }
      int $key = $reader.otherKey($keys, $last, $p);
      switch ($key) {
        case 0:
          $o.page = _read0($reader, state);
        case 1:
          $o.days = _read1($reader, state);
        case 2:
          $o.handle = _read2($reader, state);
        case 3:
          $o.color = _read3($reader, state);
        case 4:
          $o.note = _read4($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make(
      $reader,
      state,
      $o.page,
      $o.days,
      $o.handle,
      $o.color,
      $o.note,
    );
  }

  static Object? _read0(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? page;
    page = state.integer($reader.integer(), path, 'page', _messages);

    return page;
  }

  static Object? _read1(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? days;
    days = state.integer($reader.integer(), path, 'days', _messages);
    if (days is Undefined) $reader.giveUp();

    return days;
  }

  static Object? _read2(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? handle;
    handle = state.string($reader.filled(), path, 'handle', _messages);

    return handle;
  }

  static Object? _read3(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? color;
    color = state.string($reader.filled(), path, 'color', _messages);

    return color;
  }

  static Object? _read4(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? note;
    note = state.string($reader.filled(), path, 'note', _messages);

    return note;
  }

  @pragma('vm:prefer-inline')
  static ListPosts? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? page,
    Object? days,
    Object? handle,
    Object? color,
    Object? note,
  ) {
    const List<Object> path = <Object>[];
    if (page == null) $reader.giveUp();
    if (days == null) $reader.giveUp();
    $reader.end();
    int issuesBefore = state.issues.length;
    int pageIssuesBeforeRules = state.issues.length;
    if (page is int) {
      if (!(const MinValue(1).check(page, state.context(path, 'page', page)))) {
        state.failRule(const MinValue(1), path, 'page', page, _messages);
      }
    }
    if (state.dropIssuesAfter(pageIssuesBeforeRules)) page = undefined;
    if (color is String) {
      if (!(const HexColor(short: true)
          .check(color, state.context(path, 'color', color)))) {
        state.failRule(
          const HexColor(short: true),
          path,
          'color',
          color,
          _messages,
        );
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return ListPosts(
      page: page is Undefined ? 1 : page as int,
      days: days is Undefined
          ? const Maybe<int>.missing()
          : Maybe<int>(days as int),
      handle: handle is Undefined ? null : handle as String?,
      color: color is Undefined ? null : color as String?,
      note: note is Undefined ? null : note as String?,
    );
  }

  @override
  Future<void> checkAsync(
    ListPosts dto,
    DtoState state,
    List<Object> path,
  ) async {
    {
      String? value = dto.handle;
      if (value != null) {
        await state.asyncRule(
          const NotTaken(),
          value,
          path,
          'handle',
          _messages,
        );
      }
    }
  }

  @override
  ListPosts fromMap(Map<String, dynamic> map) {
    return ListPosts(
      page: map.containsKey('page') ? (map['page'] as num).toInt() : 1,
      days: map.containsKey('days')
          ? Maybe<int>((map['days'] as num).toInt())
          : const Maybe<int>.missing(),
      handle: map['handle'] == null ? null : (map['handle'] as String),
      color: map['color'] == null ? null : (map['color'] as String),
      note: map['note'] == null ? null : (map['note'] as String),
    );
  }

  @override
  Map<String, dynamic> toMap(ListPosts dto) {
    return <String, dynamic>{
      'page': dto.page,
      if (dto.days case Maybe<int>(isPresent: true, value: int days))
        'days': days,
      'handle': dto.handle,
      'color': dto.color,
      'note': dto.note,
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeListPosts(object as ListPosts, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    Map<String, dynamic> schema = <String, dynamic>{
      'type': 'object',
      'title': 'ListPosts',
      'properties': <String, dynamic>{
        'page': <String, dynamic>{'type': 'integer', 'default': 1},
        'days': <String, dynamic>{'type': 'integer'},
        'handle': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
          'description': 'an async rule still fails with @OrDefault',
        },
        'color': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
        },
        'note': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
        },
      },
    };
    JsonSchemaTools.merge(schema, <String>[
      'properties',
      'page',
    ], const MinValue(1).toJsonSchema());
    JsonSchemaTools.merge(schema, <String>[
      'properties',
      'handle',
    ], const NotTaken().toJsonSchema());
    JsonSchemaTools.merge(schema, <String>[
      'properties',
      'color',
    ], const HexColor(short: true).toJsonSchema());
    return schema;
  }
}

/// Writes the JSON of [ListPosts], as `toMap()` gives it.
void $writeListPosts(ListPosts dto, JsonWriter writer) {
  writer.startObject();
  writer.key('page');
  writer.integer(dto.page);
  if (dto.days case Maybe<int>(isPresent: true, value: int days)) {
    writer.key('days');
    writer.integer(days);
  }
  writer.key('handle');
  writer.string(dto.handle);
  writer.key('color');
  writer.string(dto.color);
  writer.key('note');
  writer.string(dto.note);
  writer.endObject();
}

/// The values of a [ListPosts] while its JSON is read.
final class _$ListPostsDraft {
  Object? page = undefined;
  Object? days = undefined;
  Object? handle = undefined;
  Object? color = undefined;
  Object? note = undefined;
}
