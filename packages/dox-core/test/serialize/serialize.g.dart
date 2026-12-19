// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'serialize.dart';

// **************************************************************************
// DoxSerializeGenerator
// **************************************************************************

// ignore_for_file: type=lint, unnecessary_null_comparison

/// The JSON writer of [Address]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $AddressWriter = _$AddressWriter();

class _$AddressWriter implements SerializeWriter {
  const _$AddressWriter();

  static final JsonRun _cityKey = JsonRun('{"city":');
  static final JsonRun _zipCodeKey = JsonRun(',"zip_code":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => Address;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeAddress(object as Address, writer);

  @override
  Object? toJsonValue(Object object) => $AddressToMap(object as Address);
}

/// Writes the JSON of [Address], as `toMap()` gives it.
void $writeAddress(Address dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a2279746963227b);
    writer.word(at + 8, 0x22);
    at += 9;
    at = writer.putText(at, dto.city);
    writer.word(at, 0x635f70697a222c22);
    writer.word(at + 8, 0x3a2265646f);
    at += 13;
    writer.end(at);
    writer.string(dto.zipCode);
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$AddressWriter._cityKey);
  writer.string(dto.city);
  writer.run(_$AddressWriter._zipCodeKey);
  writer.string(dto.zipCode);
  writer.run(_$AddressWriter._end);
}

/// The JSON of [Address] as a map.
Map<String, dynamic> $AddressToMap(Address dto) {
  return <String, dynamic>{'city': dto.city, 'zip_code': dto.zipCode};
}

/// The JSON writer of [ExtraUserData]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $ExtraUserDataWriter = _$ExtraUserDataWriter();

class _$ExtraUserDataWriter implements SerializeWriter {
  const _$ExtraUserDataWriter();

  static final JsonRun _loginCountKey = JsonRun('{"login_count":');
  static final JsonRun _lastSeenKey = JsonRun(',"seen":');
  static final JsonRun _rolesKey = JsonRun(',"roles":[');
  static final JsonRun _levelKey = JsonRun('],"level":');
  static final JsonRun _levelsKey = JsonRun(',"levels":[');
  static final JsonRun _homeKey = JsonRun('],"home":');
  static final JsonRun _workKey = JsonRun(',"work":');
  static final JsonRun _othersKey = JsonRun(',"others":[');
  static final JsonRun _countsKey = JsonRun('],"counts":');
  static final JsonRun _metaKey = JsonRun(',"meta":');
  static final JsonRun _ratioKey = JsonRun(',"ratio":');
  static final JsonRun _accountKey = JsonRun(',"account":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => ExtraUserData;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeExtraUserData(object as ExtraUserData, writer);

  @override
  Object? toJsonValue(Object object) =>
      $ExtraUserDataToMap(object as ExtraUserData);
}

/// Writes the JSON of [ExtraUserData], as `toMap()` gives it.
void $writeExtraUserData(ExtraUserData dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x5f6e69676f6c227b);
    writer.word(at + 8, 0x3a22746e756f63);
    at += 15;
    at = writer.putInt(at, dto.loginCount);
    writer.word(at, 0x3a226e656573222c);
    at += 8;
    writer.end(at);
    writer.dateTime(dto.lastSeen);
    at = writer.begin();
    writer.word(at, 0x2273656c6f72222c);
    writer.word(at + 8, 0x5b3a);
    at += 10;
    {
      List<String> roles = dto.roles;
      for (int i = 0; i < roles.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.word(at, 0x22);
        at += 1;
        at = writer.putText(at, roles[i]);
        writer.word(at, 0x22);
        at += 1;
      }
    }
    writer.room(at);
    writer.word(at, 0x6c6576656c222c5d);
    writer.word(at + 8, 0x223a22);
    at += 11;
    at = writer.putText(at, dto.level.name);
    writer.word(at, 0x6c6576656c222c22);
    writer.word(at + 8, 0x5b3a2273);
    at += 12;
    {
      List<Level> levels = dto.levels;
      for (int i = 0; i < levels.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.word(at, 0x22);
        at += 1;
        at = writer.putText(at, levels[i].name);
        writer.word(at, 0x22);
        at += 1;
      }
    }
    writer.room(at);
    writer.word(at, 0x22656d6f68222c5d);
    writer.word(at + 8, 0x3a);
    at += 9;
    writer.end(at);
    {
      Address? $v = dto.home;
      if ($v != null && $v.runtimeType == Address) {
        $writeAddress($v, writer);
      } else {
        writer.value($v);
      }
    }
    at = writer.begin();
    writer.word(at, 0x3a226b726f77222c);
    at += 8;
    writer.end(at);
    {
      Address? $v = dto.work;
      if ($v != null && $v.runtimeType == Address) {
        $writeAddress($v, writer);
      } else {
        writer.value($v);
      }
    }
    at = writer.begin();
    writer.word(at, 0x73726568746f222c);
    writer.word(at + 8, 0x5b3a22);
    at += 11;
    {
      List<Address> others = dto.others;
      for (int i = 0; i < others.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.end(at);
        {
          Address? $v = others[i];
          if ($v != null && $v.runtimeType == Address) {
            $writeAddress($v, writer);
          } else {
            writer.value($v);
          }
        }
        at = writer.begin();
      }
    }
    writer.room(at);
    writer.word(at, 0x746e756f63222c5d);
    writer.word(at + 8, 0x3a2273);
    at += 11;
    writer.end(at);
    writer.value(dto.counts);
    at = writer.begin();
    writer.word(at, 0x3a226174656d222c);
    at += 8;
    writer.end(at);
    writer.value(dto.meta);
    at = writer.begin();
    writer.word(at, 0x226f69746172222c);
    writer.word(at + 8, 0x3a);
    at += 9;
    writer.end(at);
    writer.value(dto.ratio);
    at = writer.begin();
    writer.word(at, 0x6e756f636361222c);
    writer.word(at + 8, 0x3a2274);
    at += 11;
    writer.end(at);
    writer.value(dto.account);
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$ExtraUserDataWriter._loginCountKey);
  writer.integer(dto.loginCount);
  writer.run(_$ExtraUserDataWriter._lastSeenKey);
  writer.dateTime(dto.lastSeen);
  writer.run(_$ExtraUserDataWriter._rolesKey);
  {
    List<String> roles = dto.roles;
    for (int i = 0; i < roles.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      writer.string(roles[i]);
    }
  }
  writer.run(_$ExtraUserDataWriter._levelKey);
  writer.string(dto.level.name);
  writer.run(_$ExtraUserDataWriter._levelsKey);
  {
    List<Level> levels = dto.levels;
    for (int i = 0; i < levels.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      writer.string(levels[i].name);
    }
  }
  writer.run(_$ExtraUserDataWriter._homeKey);
  {
    Address? $v = dto.home;
    if ($v != null && $v.runtimeType == Address) {
      $writeAddress($v, writer);
    } else {
      writer.value($v);
    }
  }
  writer.run(_$ExtraUserDataWriter._workKey);
  {
    Address? $v = dto.work;
    if ($v != null && $v.runtimeType == Address) {
      $writeAddress($v, writer);
    } else {
      writer.value($v);
    }
  }
  writer.run(_$ExtraUserDataWriter._othersKey);
  {
    List<Address> others = dto.others;
    for (int i = 0; i < others.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      {
        Address? $v = others[i];
        if ($v != null && $v.runtimeType == Address) {
          $writeAddress($v, writer);
        } else {
          writer.value($v);
        }
      }
    }
  }
  writer.run(_$ExtraUserDataWriter._countsKey);
  writer.value(dto.counts);
  writer.run(_$ExtraUserDataWriter._metaKey);
  writer.value(dto.meta);
  writer.run(_$ExtraUserDataWriter._ratioKey);
  writer.value(dto.ratio);
  writer.run(_$ExtraUserDataWriter._accountKey);
  writer.value(dto.account);
  writer.run(_$ExtraUserDataWriter._end);
}

/// The JSON of [ExtraUserData] as a map.
Map<String, dynamic> $ExtraUserDataToMap(ExtraUserData dto) {
  DateTime? lastSeen = dto.lastSeen;
  Address home = dto.home;
  Address? work = dto.work;
  return <String, dynamic>{
    'login_count': dto.loginCount,
    'seen': lastSeen == null ? null : lastSeen.toIso8601String(),
    'roles': dto.roles,
    'level': dto.level.name,
    'levels': <dynamic>[for (Level x0 in dto.levels) x0.name],
    'home': (home.runtimeType == Address ? $AddressToMap(home) : home),
    'work': work == null
        ? null
        : (work.runtimeType == Address ? $AddressToMap(work) : work),
    'others': <dynamic>[
      for (Address x0 in dto.others)
        (x0.runtimeType == Address ? $AddressToMap(x0) : x0),
    ],
    'counts': dto.counts,
    'meta': dto.meta,
    'ratio': dto.ratio,
    'account': dto.account,
  };
}

/// The JSON writer of [UserInfo]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $UserInfoWriter = _$UserInfoWriter();

class _$UserInfoWriter implements SerializeWriter {
  const _$UserInfoWriter();

  static final JsonRun _dataKey = JsonRun('{"data":');
  static final JsonRun _extraKey = JsonRun(',"extra":');
  static final JsonRun _activeKey = JsonRun(',"active":');
  static final JsonRun _labelKey = JsonRun(',"label":');
  static final JsonRun _nameKey = JsonRun(',"name":');
  static final JsonRun _nickKey = JsonRun(',"nick":');
  static final JsonRun _tagsKey = JsonRun(',"tags":[');
  static final JsonRun _scoreKey = JsonRun('],"rating":{"score":');
  static final JsonRun _countKey = JsonRun(',"count":');
  static final JsonRun _halfKey = JsonRun(',"deep":{"half":');
  static final JsonRun _atKey = JsonRun(',"at":');
  static final JsonRun _postsKey = JsonRun('}},"posts":[');
  static final JsonRun _lastKey = JsonRun('],"last":');
  static final JsonRun _firstKey = JsonRun(',"first":');
  static final JsonRun _idKey = JsonRun(',"id":');
  static final JsonRun _end = JsonRun('}');
  static final JsonRun _listStart = JsonRun('[');
  static final JsonRun _listEnd = JsonRun(']');

  @override
  Type get type => UserInfo;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeUserInfo(object as UserInfo, writer);

  @override
  Object? toJsonValue(Object object) => (object as UserInfo).toJson();
}

/// Writes the JSON of [UserInfo], as `toJson()` gives it.
void $writeUserInfo(UserInfo serializer, JsonWriter writer) {
  List<User>? items = Serializer.listOf(serializer);
  if (items == null) {
    if (Serializer.hasItem(serializer)) {
      _$writeUserInfo$item(serializer, Serializer.itemOf(serializer), writer);
    } else {
      writer.value(null);
    }
    return;
  }
  writer.run(_$UserInfoWriter._listStart);
  for (int i = 0; i < items.length; i++) {
    if (i > 0) writer.run(JsonRun.comma);
    _$writeUserInfo$item(serializer, items[i], writer);
  }
  writer.run(_$UserInfoWriter._listEnd);
}

/// Writes the map of `convert()` of [UserInfo].
void _$writeUserInfo$item(UserInfo serializer, User m, JsonWriter writer) {
  DateTime base = serializer.now ?? DateTime.utc(2024);
  bool recent = m.createdAt.isAfter(base.subtract(const Duration(days: 2)));
  String label = m.score > 10 ? UserInfo.top : 'normal';
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a2261746164227b);
    at += 8;
    writer.end(at);
    if (m.account case final $v?) {
      $v.writeJson(writer);
    } else {
      writer.value(null);
    }
    at = writer.begin();
    writer.word(at, 0x226172747865222c);
    writer.word(at + 8, 0x3a);
    at += 9;
    writer.end(at);
    {
      ExtraUserData? $v = ExtraUserData.of(m);
      if ($v != null && $v.runtimeType == ExtraUserData) {
        $writeExtraUserData($v, writer);
      } else {
        writer.value($v);
      }
    }
    at = writer.begin();
    writer.word(at, 0x657669746361222c);
    writer.word(at + 8, 0x3a22);
    at += 10;
    {
      bool $v = recent;
      writer.word(at, $v ? 0x65757274 : 0x65736c6166);
      at += $v ? 4 : 5;
    }
    writer.word(at, 0x226c6562616c222c);
    writer.word(at + 8, 0x223a);
    at += 10;
    at = writer.putText(at, label);
    writer.word(at, 0x22656d616e222c22);
    writer.word(at + 8, 0x223a);
    at += 10;
    at = writer.putText(at, '${serializer.prefix}${m.name}');
    writer.word(at, 0x226b63696e222c22);
    writer.word(at + 8, 0x223a);
    at += 10;
    at = writer.putText(at, m.nick ?? m.name);
    writer.word(at, 0x2273676174222c22);
    writer.word(at + 8, 0x5b3a);
    at += 10;
    {
      List<String?> tagsValue = m.posts
          .expand((Post p) => p.tags)
          .map(serializer._tagName)
          .toList();
      for (int i = 0; i < tagsValue.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.end(at);
        writer.string(tagsValue[i]);
        at = writer.begin();
      }
    }
    writer.room(at);
    writer.word(at, 0x6e69746172222c5d);
    writer.word(at + 8, 0x6f6373227b3a2267);
    writer.word(at + 16, 0x3a226572);
    at += 20;
    at = writer.putInt(at, m.score);
    writer.word(at, 0x22746e756f63222c);
    writer.word(at + 8, 0x3a);
    at += 9;
    at = writer.putInt(at, m.posts.length);
    writer.word(at, 0x3a2270656564222c);
    writer.word(at + 8, 0x3a22666c6168227b);
    at += 16;
    writer.end(at);
    writer.value(m.score / 2);
    at = writer.begin();
    writer.word(at, 0x3a227461222c);
    at += 6;
    writer.end(at);
    writer.dateTime(m.createdAt);
    at = writer.begin();
    writer.word(at, 0x74736f70222c7d7d);
    writer.word(at + 8, 0x5b3a2273);
    at += 12;
    {
      List<Post> postsValue = m.posts;
      for (int i = 0; i < postsValue.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.end(at);
        $writePostSerializer$item(postsValue[i], writer);
        at = writer.begin();
      }
    }
    writer.room(at);
    writer.word(at, 0x227473616c222c5d);
    writer.word(at + 8, 0x3a);
    at += 9;
    writer.end(at);
    if (m.lastPost case final $v?) {
      $writePostSerializer$item($v, writer);
    } else {
      writer.value(null);
    }
    at = writer.begin();
    writer.word(at, 0x227473726966222c);
    writer.word(at + 8, 0x3a);
    at += 9;
    writer.end(at);
    writer.value(m.posts.isEmpty ? null : PostSerializer(m.posts.first));
    at = writer.begin();
    writer.word(at, 0x3a226469222c);
    at += 6;
    at = writer.putInt(at, serializer.idOf(m));
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$UserInfoWriter._dataKey);
  if (m.account case final $v?) {
    $v.writeJson(writer);
  } else {
    writer.value(null);
  }
  writer.run(_$UserInfoWriter._extraKey);
  {
    ExtraUserData? $v = ExtraUserData.of(m);
    if ($v != null && $v.runtimeType == ExtraUserData) {
      $writeExtraUserData($v, writer);
    } else {
      writer.value($v);
    }
  }
  writer.run(_$UserInfoWriter._activeKey);
  writer.boolean(recent);
  writer.run(_$UserInfoWriter._labelKey);
  writer.string(label);
  writer.run(_$UserInfoWriter._nameKey);
  writer.string('${serializer.prefix}${m.name}');
  writer.run(_$UserInfoWriter._nickKey);
  writer.string(m.nick ?? m.name);
  writer.run(_$UserInfoWriter._tagsKey);
  {
    List<String?> tagsValue = m.posts
        .expand((Post p) => p.tags)
        .map(serializer._tagName)
        .toList();
    for (int i = 0; i < tagsValue.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      writer.string(tagsValue[i]);
    }
  }
  writer.run(_$UserInfoWriter._scoreKey);
  writer.integer(m.score);
  writer.run(_$UserInfoWriter._countKey);
  writer.integer(m.posts.length);
  writer.run(_$UserInfoWriter._halfKey);
  writer.value(m.score / 2);
  writer.run(_$UserInfoWriter._atKey);
  writer.dateTime(m.createdAt);
  writer.run(_$UserInfoWriter._postsKey);
  {
    List<Post> postsValue = m.posts;
    for (int i = 0; i < postsValue.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      $writePostSerializer$item(postsValue[i], writer);
    }
  }
  writer.run(_$UserInfoWriter._lastKey);
  if (m.lastPost case final $v?) {
    $writePostSerializer$item($v, writer);
  } else {
    writer.value(null);
  }
  writer.run(_$UserInfoWriter._firstKey);
  writer.value(m.posts.isEmpty ? null : PostSerializer(m.posts.first));
  writer.run(_$UserInfoWriter._idKey);
  writer.integer(serializer.idOf(m));
  writer.run(_$UserInfoWriter._end);
}

/// The JSON writer of [PostSerializer]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $PostSerializerWriter = _$PostSerializerWriter();

class _$PostSerializerWriter implements SerializeWriter {
  const _$PostSerializerWriter();

  static final JsonRun _titleKey = JsonRun('{"title":');
  static final JsonRun _tagsKey = JsonRun(',"tags":[');
  static final JsonRun _labelsKey = JsonRun('],"labels":[');
  static final JsonRun _end = JsonRun(']}');
  static final JsonRun _listStart = JsonRun('[');
  static final JsonRun _listEnd = JsonRun(']');

  @override
  Type get type => PostSerializer;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writePostSerializer(object as PostSerializer, writer);

  @override
  Object? toJsonValue(Object object) => (object as PostSerializer).toJson();
}

/// Writes the JSON of [PostSerializer], as `toJson()` gives it.
void $writePostSerializer(PostSerializer serializer, JsonWriter writer) {
  List<Post>? items = Serializer.listOf(serializer);
  if (items == null) {
    if (Serializer.hasItem(serializer)) {
      $writePostSerializer$item(Serializer.itemOf(serializer), writer);
    } else {
      writer.value(null);
    }
    return;
  }
  writer.run(_$PostSerializerWriter._listStart);
  for (int i = 0; i < items.length; i++) {
    if (i > 0) writer.run(JsonRun.comma);
    $writePostSerializer$item(items[i], writer);
  }
  writer.run(_$PostSerializerWriter._listEnd);
}

/// Writes the map of `convert()` of [PostSerializer].
void $writePostSerializer$item(Post m, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x22656c746974227b);
    writer.word(at + 8, 0x223a);
    at += 10;
    at = writer.putText(at, m.title);
    writer.word(at, 0x2273676174222c22);
    writer.word(at + 8, 0x5b3a);
    at += 10;
    {
      List<String?> tagsValue = <String?>[for (Tag t in m.tags) t.name];
      for (int i = 0; i < tagsValue.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.end(at);
        writer.string(tagsValue[i]);
        at = writer.begin();
      }
    }
    writer.room(at);
    writer.word(at, 0x6c6562616c222c5d);
    writer.word(at + 8, 0x5b3a2273);
    at += 12;
    {
      List<Tag> labels = m.tags;
      for (int i = 0; i < labels.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.end(at);
        $writeTagLabel$item(labels[i], writer);
        at = writer.begin();
      }
    }
    writer.room(at);
    writer.word(at, 0x7d5d);
    at += 2;
    writer.end(at);
    return;
  }
  writer.run(_$PostSerializerWriter._titleKey);
  writer.string(m.title);
  writer.run(_$PostSerializerWriter._tagsKey);
  {
    List<String?> tagsValue = <String?>[for (Tag t in m.tags) t.name];
    for (int i = 0; i < tagsValue.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      writer.string(tagsValue[i]);
    }
  }
  writer.run(_$PostSerializerWriter._labelsKey);
  {
    List<Tag> labels = m.tags;
    for (int i = 0; i < labels.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      $writeTagLabel$item(labels[i], writer);
    }
  }
  writer.run(_$PostSerializerWriter._end);
}

/// The JSON writer of [TagLabel]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $TagLabelWriter = _$TagLabelWriter();

class _$TagLabelWriter implements SerializeWriter {
  const _$TagLabelWriter();

  static final JsonRun _tagKey = JsonRun('{"tag":');
  static final JsonRun _end = JsonRun('}');
  static final JsonRun _listStart = JsonRun('[');
  static final JsonRun _listEnd = JsonRun(']');

  @override
  Type get type => TagLabel;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeTagLabel(object as TagLabel, writer);

  @override
  Object? toJsonValue(Object object) => (object as TagLabel).toJson();
}

/// Writes the JSON of [TagLabel], as `toJson()` gives it.
void $writeTagLabel(TagLabel serializer, JsonWriter writer) {
  List<Tag>? items = Serializer.listOf(serializer);
  if (items == null) {
    if (Serializer.hasItem(serializer)) {
      $writeTagLabel$item(Serializer.itemOf(serializer), writer);
    } else {
      writer.value(null);
    }
    return;
  }
  writer.run(_$TagLabelWriter._listStart);
  for (int i = 0; i < items.length; i++) {
    if (i > 0) writer.run(JsonRun.comma);
    $writeTagLabel$item(items[i], writer);
  }
  writer.run(_$TagLabelWriter._listEnd);
}

/// Writes the map of `convert()` of [TagLabel].
void $writeTagLabel$item(Tag m, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a22676174227b);
    at += 7;
    writer.end(at);
    writer.string(m.name);
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$TagLabelWriter._tagKey);
  writer.string(m.name);
  writer.run(_$TagLabelWriter._end);
}

/// The JSON writer of [LabelOnly]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $LabelOnlyWriter = _$LabelOnlyWriter();

class _$LabelOnlyWriter implements SerializeWriter {
  const _$LabelOnlyWriter();

  static final JsonRun _labelKey = JsonRun('{"label":');
  static final JsonRun _end = JsonRun('}');
  static final JsonRun _listStart = JsonRun('[');
  static final JsonRun _listEnd = JsonRun(']');

  @override
  Type get type => LabelOnly;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeLabelOnly(object as LabelOnly, writer);

  @override
  Object? toJsonValue(Object object) => (object as LabelOnly).toJson();
}

/// Writes the JSON of [LabelOnly], as `toJson()` gives it.
void $writeLabelOnly(LabelOnly serializer, JsonWriter writer) {
  List<Tag>? items = Serializer.listOf(serializer);
  if (items == null) {
    if (Serializer.hasItem(serializer)) {
      _$writeLabelOnly$item(serializer, Serializer.itemOf(serializer), writer);
    } else {
      writer.value(null);
    }
    return;
  }
  writer.run(_$LabelOnlyWriter._listStart);
  for (int i = 0; i < items.length; i++) {
    if (i > 0) writer.run(JsonRun.comma);
    _$writeLabelOnly$item(serializer, items[i], writer);
  }
  writer.run(_$LabelOnlyWriter._listEnd);
}

/// Writes the map of `convert()` of [LabelOnly].
void _$writeLabelOnly$item(LabelOnly serializer, Tag m, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x226c6562616c227b);
    writer.word(at + 8, 0x223a);
    at += 10;
    at = writer.putText(at, '${serializer.mark}${m.name}');
    writer.word(at, 0x7d22);
    at += 2;
    writer.end(at);
    return;
  }
  writer.run(_$LabelOnlyWriter._labelKey);
  writer.string('${serializer.mark}${m.name}');
  writer.run(_$LabelOnlyWriter._end);
}

/// The JSON writer of [EmptySerializer]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $EmptySerializerWriter = _$EmptySerializerWriter();

class _$EmptySerializerWriter implements SerializeWriter {
  const _$EmptySerializerWriter();

  static final JsonRun _end = JsonRun('{}');
  static final JsonRun _listStart = JsonRun('[');
  static final JsonRun _listEnd = JsonRun(']');

  @override
  Type get type => EmptySerializer;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeEmptySerializer(object as EmptySerializer, writer);

  @override
  Object? toJsonValue(Object object) => (object as EmptySerializer).toJson();
}

/// Writes the JSON of [EmptySerializer], as `toJson()` gives it.
void $writeEmptySerializer(EmptySerializer serializer, JsonWriter writer) {
  List<Post>? items = Serializer.listOf(serializer);
  if (items == null) {
    if (Serializer.hasItem(serializer)) {
      $writeEmptySerializer$item(Serializer.itemOf(serializer), writer);
    } else {
      writer.value(null);
    }
    return;
  }
  writer.run(_$EmptySerializerWriter._listStart);
  for (int i = 0; i < items.length; i++) {
    if (i > 0) writer.run(JsonRun.comma);
    $writeEmptySerializer$item(items[i], writer);
  }
  writer.run(_$EmptySerializerWriter._listEnd);
}

/// Writes the map of `convert()` of [EmptySerializer].
void $writeEmptySerializer$item(Post m, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x7d7b);
    at += 2;
    writer.end(at);
    return;
  }
  writer.run(_$EmptySerializerWriter._end);
}

// WithIf: no JSON writer, a map in convert() has a collection if, for or spread.

// WithFor: no JSON writer, a map in convert() has a collection if, for or spread.

// WithSpread: no JSON writer, a map in convert() has a collection if, for or spread.

// WithKey: no JSON writer, a map in convert() has a key that is not a constant string: m.title.

// WithIfStatement: no JSON writer, convert() has an if statement. Only local variables can come before the return.

// WithMapVariable: no JSON writer, convert() does not return a map literal.

// OwnJson: no JSON writer, it has its own toJson().

/// The JSON writer of [TagNames]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $TagNamesWriter = _$TagNamesWriter();

class _$TagNamesWriter implements SerializeWriter {
  const _$TagNamesWriter();

  static final JsonRun _nKey = JsonRun('{"n":');
  static final JsonRun _end = JsonRun('}');
  static final JsonRun _listStart = JsonRun('[');
  static final JsonRun _listEnd = JsonRun(']');

  @override
  Type get type => TagNames;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeTagNames(object as TagNames, writer);

  @override
  Object? toJsonValue(Object object) => (object as TagNames).toJson();
}

/// Writes the JSON of [TagNames], as `toJson()` gives it.
void $writeTagNames(TagNames serializer, JsonWriter writer) {
  List<Tag>? items = Serializer.listOf(serializer);
  if (items == null) {
    if (Serializer.hasItem(serializer)) {
      _$writeTagNames$item(serializer, Serializer.itemOf(serializer), writer);
    } else {
      writer.value(null);
    }
    return;
  }
  writer.run(_$TagNamesWriter._listStart);
  for (int i = 0; i < items.length; i++) {
    if (i > 0) writer.run(JsonRun.comma);
    _$writeTagNames$item(serializer, items[i], writer);
  }
  writer.run(_$TagNamesWriter._listEnd);
}

/// Writes the map of `convert()` of [TagNames].
void _$writeTagNames$item(TagNames serializer, Tag m, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a226e227b);
    at += 5;
    writer.end(at);
    writer.string(m.name);
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$TagNamesWriter._nKey);
  writer.string(m.name);
  writer.run(_$TagNamesWriter._end);
}

/// The JSON writer of [PostTags]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $PostTagsWriter = _$PostTagsWriter();

class _$PostTagsWriter implements SerializeWriter {
  const _$PostTagsWriter();

  static final JsonRun _tagsKey = JsonRun('{"tags":');
  static final JsonRun _authorKey = JsonRun(',"author":');
  static final JsonRun _end = JsonRun('}');
  static final JsonRun _listStart = JsonRun('[');
  static final JsonRun _listEnd = JsonRun(']');

  @override
  Type get type => PostTags;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writePostTags(object as PostTags, writer);

  @override
  Object? toJsonValue(Object object) => (object as PostTags).toJson();
}

/// Writes the JSON of [PostTags], as `toJson()` gives it.
void $writePostTags(PostTags serializer, JsonWriter writer) {
  List<Post>? items = Serializer.listOf(serializer);
  if (items == null) {
    if (Serializer.hasItem(serializer)) {
      $writePostTags$item(Serializer.itemOf(serializer), writer);
    } else {
      writer.value(null);
    }
    return;
  }
  writer.run(_$PostTagsWriter._listStart);
  for (int i = 0; i < items.length; i++) {
    if (i > 0) writer.run(JsonRun.comma);
    $writePostTags$item(items[i], writer);
  }
  writer.run(_$PostTagsWriter._listEnd);
}

/// Writes the map of `convert()` of [PostTags].
void $writePostTags$item(Post m, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a2273676174227b);
    at += 8;
    writer.end(at);
    $writeTagNames(TagNames(m.tags.isEmpty ? null : m.tags.first), writer);
    at = writer.begin();
    writer.word(at, 0x726f68747561222c);
    writer.word(at + 8, 0x3a22);
    at += 10;
    writer.end(at);
    {
      Author? $v = m.title == 'special'
          ? SpecialAuthor('b', 'gold')
          : const Author('a');
      if ($v != null && $v.runtimeType == Author) {
        $writeAuthor($v, writer);
      } else {
        writer.value($v);
      }
    }
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$PostTagsWriter._tagsKey);
  $writeTagNames(TagNames(m.tags.isEmpty ? null : m.tags.first), writer);
  writer.run(_$PostTagsWriter._authorKey);
  {
    Author? $v = m.title == 'special'
        ? SpecialAuthor('b', 'gold')
        : const Author('a');
    if ($v != null && $v.runtimeType == Author) {
      $writeAuthor($v, writer);
    } else {
      writer.value($v);
    }
  }
  writer.run(_$PostTagsWriter._end);
}

/// The JSON writer of [ParentS]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $ParentSWriter = _$ParentSWriter();

class _$ParentSWriter implements SerializeWriter {
  const _$ParentSWriter();

  static final JsonRun _parentKey = JsonRun('{"parent":');
  static final JsonRun _end = JsonRun('}');
  static final JsonRun _listStart = JsonRun('[');
  static final JsonRun _listEnd = JsonRun(']');

  @override
  Type get type => ParentS;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeParentS(object as ParentS, writer);

  @override
  Object? toJsonValue(Object object) => (object as ParentS).toJson();
}

/// Writes the JSON of [ParentS], as `toJson()` gives it.
void $writeParentS(ParentS serializer, JsonWriter writer) {
  List<Tag>? items = Serializer.listOf(serializer);
  if (items == null) {
    if (Serializer.hasItem(serializer)) {
      $writeParentS$item(Serializer.itemOf(serializer), writer);
    } else {
      writer.value(null);
    }
    return;
  }
  writer.run(_$ParentSWriter._listStart);
  for (int i = 0; i < items.length; i++) {
    if (i > 0) writer.run(JsonRun.comma);
    $writeParentS$item(items[i], writer);
  }
  writer.run(_$ParentSWriter._listEnd);
}

/// Writes the map of `convert()` of [ParentS].
void $writeParentS$item(Tag m, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x746e65726170227b);
    writer.word(at + 8, 0x3a22);
    at += 10;
    writer.end(at);
    writer.string(m.name);
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$ParentSWriter._parentKey);
  writer.string(m.name);
  writer.run(_$ParentSWriter._end);
}

// ChildIfS: no JSON writer, a map in convert() has a collection if, for or spread.

/// The JSON writer of [ChildFastS]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $ChildFastSWriter = _$ChildFastSWriter();

class _$ChildFastSWriter implements SerializeWriter {
  const _$ChildFastSWriter();

  static final JsonRun _fastKey = JsonRun('{"fast":');
  static final JsonRun _end = JsonRun('}');
  static final JsonRun _listStart = JsonRun('[');
  static final JsonRun _listEnd = JsonRun(']');

  @override
  Type get type => ChildFastS;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeChildFastS(object as ChildFastS, writer);

  @override
  Object? toJsonValue(Object object) => (object as ChildFastS).toJson();
}

/// Writes the JSON of [ChildFastS], as `toJson()` gives it.
void $writeChildFastS(ChildFastS serializer, JsonWriter writer) {
  List<Tag>? items = Serializer.listOf(serializer);
  if (items == null) {
    if (Serializer.hasItem(serializer)) {
      _$writeChildFastS$item(serializer, Serializer.itemOf(serializer), writer);
    } else {
      writer.value(null);
    }
    return;
  }
  writer.run(_$ChildFastSWriter._listStart);
  for (int i = 0; i < items.length; i++) {
    if (i > 0) writer.run(JsonRun.comma);
    _$writeChildFastS$item(serializer, items[i], writer);
  }
  writer.run(_$ChildFastSWriter._listEnd);
}

/// Writes the map of `convert()` of [ChildFastS].
void _$writeChildFastS$item(ChildFastS serializer, Tag m, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a2274736166227b);
    at += 8;
    writer.end(at);
    writer.string(m.name);
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$ChildFastSWriter._fastKey);
  writer.string(m.name);
  writer.run(_$ChildFastSWriter._end);
}

/// The JSON writer of [Author]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $AuthorWriter = _$AuthorWriter();

class _$AuthorWriter implements SerializeWriter {
  const _$AuthorWriter();

  static final JsonRun _nameKey = JsonRun('{"name":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => Author;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeAuthor(object as Author, writer);

  @override
  Object? toJsonValue(Object object) => $AuthorToMap(object as Author);
}

/// Writes the JSON of [Author], as `toMap()` gives it.
void $writeAuthor(Author dto, JsonWriter writer) {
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
  writer.run(_$AuthorWriter._nameKey);
  writer.string(dto.name);
  writer.run(_$AuthorWriter._end);
}

/// The JSON of [Author] as a map.
Map<String, dynamic> $AuthorToMap(Author dto) {
  return <String, dynamic>{'name': dto.name};
}

/// The JSON writer of [BoxSer]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $BoxSerWriter = _$BoxSerWriter();

class _$BoxSerWriter implements SerializeWriter {
  const _$BoxSerWriter();

  static final JsonRun _itemKey = JsonRun('{"item":');
  static final JsonRun _itemsKey = JsonRun(',"items":');
  static final JsonRun _pKey = JsonRun(',"p":');
  static final JsonRun _end = JsonRun('}');
  static final JsonRun _listStart = JsonRun('[');
  static final JsonRun _listEnd = JsonRun(']');

  @override
  Type get type => BoxSer;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeBoxSer(object as BoxSer, writer);

  @override
  Object? toJsonValue(Object object) => (object as BoxSer).toJson();
}

/// Writes the JSON of [BoxSer], as `toJson()` gives it.
void $writeBoxSer(BoxSer serializer, JsonWriter writer) {
  List<Item>? items = Serializer.listOf(serializer);
  if (items == null) {
    if (Serializer.hasItem(serializer)) {
      $writeBoxSer$item(Serializer.itemOf(serializer), writer);
    } else {
      writer.value(null);
    }
    return;
  }
  writer.run(_$BoxSerWriter._listStart);
  for (int i = 0; i < items.length; i++) {
    if (i > 0) writer.run(JsonRun.comma);
    $writeBoxSer$item(items[i], writer);
  }
  writer.run(_$BoxSerWriter._listEnd);
}

/// Writes the map of `convert()` of [BoxSer].
void $writeBoxSer$item(Item m, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a226d657469227b);
    at += 8;
    writer.end(at);
    writer.value(ItemSer(m));
    at = writer.begin();
    writer.word(at, 0x22736d657469222c);
    writer.word(at + 8, 0x3a);
    at += 9;
    writer.end(at);
    writer.value(ItemSer(<Item>[m]));
    at = writer.begin();
    writer.word(at, 0x3a2270222c);
    at += 5;
    writer.end(at);
    $writePlainHolder(PlainHolder(PlainNoPart(1)), writer);
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$BoxSerWriter._itemKey);
  writer.value(ItemSer(m));
  writer.run(_$BoxSerWriter._itemsKey);
  writer.value(ItemSer(<Item>[m]));
  writer.run(_$BoxSerWriter._pKey);
  $writePlainHolder(PlainHolder(PlainNoPart(1)), writer);
  writer.run(_$BoxSerWriter._end);
}

/// The JSON writer of [PlainHolder]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $PlainHolderWriter = _$PlainHolderWriter();

class _$PlainHolderWriter implements SerializeWriter {
  const _$PlainHolderWriter();

  static final JsonRun _pKey = JsonRun('{"p":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => PlainHolder;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writePlainHolder(object as PlainHolder, writer);

  @override
  Object? toJsonValue(Object object) =>
      $PlainHolderToMap(object as PlainHolder);
}

/// Writes the JSON of [PlainHolder], as `toMap()` gives it.
void $writePlainHolder(PlainHolder dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a2270227b);
    at += 5;
    writer.end(at);
    writer.value(dto.p);
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$PlainHolderWriter._pKey);
  writer.value(dto.p);
  writer.run(_$PlainHolderWriter._end);
}

/// The JSON of [PlainHolder] as a map.
Map<String, dynamic> $PlainHolderToMap(PlainHolder dto) {
  return <String, dynamic>{'p': dto.p};
}

/// The JSON writer of [ClashNames]. Dox gets it from
/// `lib/generated/container.g.dart`.
const SerializeWriter $ClashNamesWriter = _$ClashNamesWriter();

class _$ClashNamesWriter implements SerializeWriter {
  const _$ClashNamesWriter();

  static final JsonRun _atKey = JsonRun('{"at":[');
  static final JsonRun _vKey = JsonRun('],"v":');
  static final JsonRun _notKey = JsonRun(',"not":');
  static final JsonRun _textKey = JsonRun(',"text":');
  static final JsonRun _serializerKey = JsonRun(',"serializer":[');
  static final JsonRun _nestedKey = JsonRun('],"nested":');
  static final JsonRun _lastKey = JsonRun(',"last":');
  static final JsonRun _keyKey = JsonRun(',"key \\"é\\" 😀":[');
  static final JsonRun _end = JsonRun(']}');
  static final JsonRun _listStart = JsonRun('[');
  static final JsonRun _listEnd = JsonRun(']');

  @override
  Type get type => ClashNames;

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeClashNames(object as ClashNames, writer);

  @override
  Object? toJsonValue(Object object) => (object as ClashNames).toJson();
}

/// Writes the JSON of [ClashNames], as `toJson()` gives it.
void $writeClashNames(ClashNames serializer, JsonWriter writer) {
  List<Post>? items = Serializer.listOf(serializer);
  if (items == null) {
    if (Serializer.hasItem(serializer)) {
      _$writeClashNames$item(serializer, Serializer.itemOf(serializer), writer);
    } else {
      writer.value(null);
    }
    return;
  }
  writer.run(_$ClashNamesWriter._listStart);
  for (int i = 0; i < items.length; i++) {
    if (i > 0) writer.run(JsonRun.comma);
    _$writeClashNames$item(serializer, items[i], writer);
  }
  writer.run(_$ClashNamesWriter._listEnd);
}

/// Writes the map of `convert()` of [ClashNames].
void _$writeClashNames$item(
  ClashNames serializer,
  Post writer,
  JsonWriter writerValue,
) {
  int at = serializer.number;
  bool $v = at.isNegative;
  if (writerValue is JsonBlockWriter) {
    int atValue = writerValue.begin();
    writerValue.word(atValue, 0x5b3a227461227b);
    atValue += 7;
    {
      List<int> atValue2 = <int>[at, at + 1, -at];
      for (int i = 0; i < atValue2.length; i++) {
        writerValue.room(atValue);
        if (i > 0) {
          writerValue.word(atValue, 0x2c);
          atValue += 1;
        }
        atValue = writerValue.putInt(atValue, atValue2[i]);
      }
    }
    writerValue.room(atValue);
    writerValue.word(atValue, 0x3a2276222c5d);
    atValue += 6;
    {
      bool $vValue = $v;
      writerValue.word(atValue, $vValue ? 0x65757274 : 0x65736c6166);
      atValue += $vValue ? 4 : 5;
    }
    writerValue.word(atValue, 0x3a22746f6e222c);
    atValue += 7;
    {
      bool $vValue = !$v;
      writerValue.word(atValue, $vValue ? 0x65757274 : 0x65736c6166);
      atValue += $vValue ? 4 : 5;
    }
    writerValue.word(atValue, 0x3a2274786574222c);
    writerValue.word(atValue + 8, 0x22);
    atValue += 9;
    atValue = writerValue.putText(atValue, writer.title);
    writerValue.word(atValue, 0x6169726573222c22);
    writerValue.word(atValue + 8, 0x5b3a2272657a696c);
    atValue += 16;
    {
      List<bool> serializerValue = <bool>[$v, !$v];
      for (int i = 0; i < serializerValue.length; i++) {
        writerValue.room(atValue);
        if (i > 0) {
          writerValue.word(atValue, 0x2c);
          atValue += 1;
        }
        {
          bool $vValue = serializerValue[i];
          writerValue.word(atValue, $vValue ? 0x65757274 : 0x65736c6166);
          atValue += $vValue ? 4 : 5;
        }
      }
    }
    writerValue.room(atValue);
    writerValue.word(atValue, 0x657473656e222c5d);
    writerValue.word(atValue + 8, 0x223a2264);
    atValue += 12;
    atValue = writerValue.putText(
      atValue,
      JSON.stringify(<String, dynamic>{'t': writer.title}),
    );
    writerValue.word(atValue, 0x227473616c222c22);
    writerValue.word(atValue + 8, 0x3a);
    atValue += 9;
    atValue = writerValue.putInt(atValue, at);
    writerValue.word(atValue, 0x225c2079656b222c);
    writerValue.word(atValue + 8, 0x989ff020225ca9c3);
    writerValue.word(atValue + 16, 0x5b3a2280);
    atValue += 20;
    {
      List<String> key = <String>[writer.title, ''];
      for (int i = 0; i < key.length; i++) {
        writerValue.room(atValue);
        if (i > 0) {
          writerValue.word(atValue, 0x2c);
          atValue += 1;
        }
        writerValue.word(atValue, 0x22);
        atValue += 1;
        atValue = writerValue.putText(atValue, key[i]);
        writerValue.word(atValue, 0x22);
        atValue += 1;
      }
    }
    writerValue.room(atValue);
    writerValue.word(atValue, 0x7d5d);
    atValue += 2;
    writerValue.end(atValue);
    return;
  }
  writerValue.run(_$ClashNamesWriter._atKey);
  {
    List<int> atValue2 = <int>[at, at + 1, -at];
    for (int i = 0; i < atValue2.length; i++) {
      if (i > 0) writerValue.run(JsonRun.comma);
      writerValue.integer(atValue2[i]);
    }
  }
  writerValue.run(_$ClashNamesWriter._vKey);
  writerValue.boolean($v);
  writerValue.run(_$ClashNamesWriter._notKey);
  writerValue.boolean(!$v);
  writerValue.run(_$ClashNamesWriter._textKey);
  writerValue.string(writer.title);
  writerValue.run(_$ClashNamesWriter._serializerKey);
  {
    List<bool> serializerValue = <bool>[$v, !$v];
    for (int i = 0; i < serializerValue.length; i++) {
      if (i > 0) writerValue.run(JsonRun.comma);
      writerValue.boolean(serializerValue[i]);
    }
  }
  writerValue.run(_$ClashNamesWriter._nestedKey);
  writerValue.string(JSON.stringify(<String, dynamic>{'t': writer.title}));
  writerValue.run(_$ClashNamesWriter._lastKey);
  writerValue.integer(at);
  writerValue.run(_$ClashNamesWriter._keyKey);
  {
    List<String> key = <String>[writer.title, ''];
    for (int i = 0; i < key.length; i++) {
      if (i > 0) writerValue.run(JsonRun.comma);
      writerValue.string(key[i]);
    }
  }
  writerValue.run(_$ClashNamesWriter._end);
}
