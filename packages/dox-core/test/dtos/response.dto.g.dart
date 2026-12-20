// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'response.dto.dart';

// **************************************************************************
// DoxDtoGenerator
// **************************************************************************

// ignore_for_file: type=lint

/// The checks, the converter and the JSON Schema of [OwnJson].
const DtoSchema<OwnJson> $OwnJsonDto = _$OwnJsonDto();

class _$OwnJsonDto extends DtoSchema<OwnJson> implements JsonObjectReader {
  const _$OwnJsonDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>['id']);

  @override
  Type get type => OwnJson;

  @override
  String get name => 'OwnJson';

  @override
  bool get usesRequiredWhen => false;

  @override
  OwnJson? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // id: int
    Object? id = state.integer(state.read(input, 'id'), path, 'id', _messages);
    if (id == null || id is Undefined) state.required(path, 'id', _messages);
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return OwnJson(id: id as int);
  }

  @override
  OwnJson? readObject(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? id = undefined;
    for (
      int $at = $reader.firstKey(_jsonKeys);
      $at != JsonKeys.end;
      $at = $reader.nextKey(_jsonKeys, $at)
    ) {
      switch ($at) {
        case 0:
          id = state.integer($reader.integer(), path, 'id', _messages);
        default:
          $reader.skip();
      }
    }
    if (id == null || id is Undefined) $reader.giveUp();
    $reader.end();
    return OwnJson(id: id as int);
  }

  @override
  OwnJson fromMap(Map<String, dynamic> map) {
    return OwnJson(id: (map['id'] as num).toInt());
  }

  @override
  Map<String, dynamic> toMap(OwnJson dto) {
    return <String, dynamic>{'id': dto.id};
  }

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'OwnJson',
      'properties': <String, dynamic>{
        'id': <String, dynamic>{'type': 'integer'},
      },
      'required': <dynamic>['id'],
    };
  }
}

/// The checks, the converter and the JSON Schema of [ProductView].
const DtoSchema<ProductView> $ProductViewDto = _$ProductViewDto();

class _$ProductViewDto extends DtoSchema<ProductView>
    implements JsonObjectWriter, JsonObjectReader {
  const _$ProductViewDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'id',
    'product_name',
    'price',
    'in_stock',
    'sold_at',
  ]);
  static final JsonRun _idKey = JsonRun('{"id":');
  static final JsonRun _productNameKey = JsonRun(',"product_name":');
  static final JsonRun _priceKey = JsonRun(',"price":');
  static final JsonRun _inStockKey = JsonRun(',"in_stock":');
  static final JsonRun _soldAtKey = JsonRun(',"sold_at":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => ProductView;

  @override
  String get name => 'ProductView';

  @override
  bool get usesRequiredWhen => false;

  @override
  ProductView? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // id: int
    Object? id = state.integer(state.read(input, 'id'), path, 'id', _messages);
    if (id == null || id is Undefined) state.required(path, 'id', _messages);
    // productName: String
    Object? productName = state.string(
      state.read(input, 'product_name'),
      path,
      'product_name',
      _messages,
    );
    if (productName == null || productName is Undefined)
      state.required(path, 'product_name', _messages);
    // price: double
    Object? price = state.decimal(
      state.read(input, 'price'),
      path,
      'price',
      _messages,
    );
    if (price == null || price is Undefined)
      state.required(path, 'price', _messages);
    // inStock: bool
    Object? inStock = state.boolean(
      state.read(input, 'in_stock'),
      path,
      'in_stock',
      _messages,
    );
    if (inStock == null || inStock is Undefined)
      state.required(path, 'in_stock', _messages);
    // soldAt: DateTime?
    Object? soldAt = state.date(
      state.read(input, 'sold_at'),
      path,
      'sold_at',
      _messages,
    );
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return ProductView(
      id: id as int,
      productName: productName as String,
      price: price as double,
      inStock: inStock as bool,
      soldAt: soldAt is Undefined ? null : soldAt as DateTime?,
    );
  }

  @override
  ProductView? readObject(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? id = undefined;
    Object? productName = undefined;
    Object? price = undefined;
    Object? inStock = undefined;
    Object? soldAt = undefined;
    for (
      int $at = $reader.firstKey(_jsonKeys);
      $at != JsonKeys.end;
      $at = $reader.nextKey(_jsonKeys, $at)
    ) {
      switch ($at) {
        case 0:
          id = state.integer($reader.integer(), path, 'id', _messages);
        case 1:
          productName = state.string(
            $reader.string(),
            path,
            'product_name',
            _messages,
          );
        case 2:
          price = state.decimal($reader.number(), path, 'price', _messages);
        case 3:
          inStock = state.boolean(
            $reader.boolean(),
            path,
            'in_stock',
            _messages,
          );
        case 4:
          soldAt = state.date($reader.string(), path, 'sold_at', _messages);
          if (soldAt is Invalid) $reader.giveUp();
        default:
          $reader.skip();
      }
    }
    if (id == null || id is Undefined) $reader.giveUp();
    if (productName == null || productName is Undefined) $reader.giveUp();
    if (price == null || price is Undefined) $reader.giveUp();
    if (inStock == null || inStock is Undefined) $reader.giveUp();
    $reader.end();
    return ProductView(
      id: id as int,
      productName: productName as String,
      price: price as double,
      inStock: inStock as bool,
      soldAt: soldAt is Undefined ? null : soldAt as DateTime?,
    );
  }

  @override
  ProductView fromMap(Map<String, dynamic> map) {
    return ProductView(
      id: (map['id'] as num).toInt(),
      productName: map['product_name'] as String,
      price: (map['price'] as num).toDouble(),
      inStock: map['in_stock'] as bool,
      soldAt: map['sold_at'] == null
          ? null
          : (DateTime.parse(map['sold_at'] as String).toUtc()),
    );
  }

  @override
  Map<String, dynamic> toMap(ProductView dto) {
    DateTime? soldAt = dto.soldAt;
    return <String, dynamic>{
      'id': dto.id,
      'product_name': dto.productName,
      'price': dto.price,
      'in_stock': dto.inStock,
      'sold_at': soldAt == null ? null : soldAt.toIso8601String(),
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeProductView(object as ProductView, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'ProductView',
      'properties': <String, dynamic>{
        'id': <String, dynamic>{'type': 'integer'},
        'product_name': <String, dynamic>{'type': 'string'},
        'price': <String, dynamic>{'type': 'number'},
        'in_stock': <String, dynamic>{'type': 'boolean'},
        'sold_at': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
          'format': 'date-time',
        },
      },
      'required': <dynamic>['id', 'product_name', 'price', 'in_stock'],
    };
  }
}

/// Writes the JSON of [ProductView], as `toMap()` gives it.
void $writeProductView(ProductView dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a226469227b);
    at += 6;
    at = writer.putInt(at, dto.id);
    writer.word(at, 0x6375646f7270222c);
    writer.word(at + 8, 0x3a22656d616e5f74);
    writer.word(at + 16, 0x22);
    at += 17;
    at = writer.putText(at, dto.productName);
    writer.word(at, 0x6563697270222c22);
    writer.word(at + 8, 0x3a22);
    at += 10;
    writer.end(at);
    writer.value(dto.price);
    at = writer.begin();
    writer.word(at, 0x6f74735f6e69222c);
    writer.word(at + 8, 0x3a226b63);
    at += 12;
    {
      bool $v = dto.inStock;
      writer.word(at, $v ? 0x65757274 : 0x65736c6166);
      at += $v ? 4 : 5;
    }
    writer.word(at, 0x615f646c6f73222c);
    writer.word(at + 8, 0x3a2274);
    at += 11;
    writer.end(at);
    writer.dateTime(dto.soldAt);
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$ProductViewDto._idKey);
  writer.integer(dto.id);
  writer.run(_$ProductViewDto._productNameKey);
  writer.string(dto.productName);
  writer.run(_$ProductViewDto._priceKey);
  writer.value(dto.price);
  writer.run(_$ProductViewDto._inStockKey);
  writer.boolean(dto.inStock);
  writer.run(_$ProductViewDto._soldAtKey);
  writer.dateTime(dto.soldAt);
  writer.run(_$ProductViewDto._end);
}

/// The checks, the converter and the JSON Schema of [SecretProductView].
const DtoSchema<SecretProductView> $SecretProductViewDto =
    _$SecretProductViewDto();

class _$SecretProductViewDto extends DtoSchema<SecretProductView>
    implements JsonObjectWriter, JsonObjectReader {
  const _$SecretProductViewDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'id',
    'product_name',
    'price',
    'in_stock',
    'sold_at',
    'secret',
  ]);
  static final JsonRun _idKey = JsonRun('{"id":');
  static final JsonRun _productNameKey = JsonRun(',"product_name":');
  static final JsonRun _priceKey = JsonRun(',"price":');
  static final JsonRun _inStockKey = JsonRun(',"in_stock":');
  static final JsonRun _soldAtKey = JsonRun(',"sold_at":');
  static final JsonRun _secretKey = JsonRun(',"secret":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => SecretProductView;

  @override
  String get name => 'SecretProductView';

  @override
  bool get usesRequiredWhen => false;

  @override
  SecretProductView? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // id: int
    Object? id = state.integer(state.read(input, 'id'), path, 'id', _messages);
    if (id == null || id is Undefined) state.required(path, 'id', _messages);
    // productName: String
    Object? productName = state.string(
      state.read(input, 'product_name'),
      path,
      'product_name',
      _messages,
    );
    if (productName == null || productName is Undefined)
      state.required(path, 'product_name', _messages);
    // price: double
    Object? price = state.decimal(
      state.read(input, 'price'),
      path,
      'price',
      _messages,
    );
    if (price == null || price is Undefined)
      state.required(path, 'price', _messages);
    // inStock: bool
    Object? inStock = state.boolean(
      state.read(input, 'in_stock'),
      path,
      'in_stock',
      _messages,
    );
    if (inStock == null || inStock is Undefined)
      state.required(path, 'in_stock', _messages);
    // soldAt: DateTime?
    Object? soldAt = state.date(
      state.read(input, 'sold_at'),
      path,
      'sold_at',
      _messages,
    );
    // secret: String
    Object? secret = state.string(
      state.read(input, 'secret'),
      path,
      'secret',
      _messages,
    );
    if (secret == null || secret is Undefined)
      state.required(path, 'secret', _messages);
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return SecretProductView(
      id: id as int,
      productName: productName as String,
      price: price as double,
      inStock: inStock as bool,
      secret: secret as String,
      soldAt: soldAt is Undefined ? null : soldAt as DateTime?,
    );
  }

  @override
  SecretProductView? readObject(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? id = undefined;
    Object? productName = undefined;
    Object? price = undefined;
    Object? inStock = undefined;
    Object? soldAt = undefined;
    Object? secret = undefined;
    for (
      int $at = $reader.firstKey(_jsonKeys);
      $at != JsonKeys.end;
      $at = $reader.nextKey(_jsonKeys, $at)
    ) {
      switch ($at) {
        case 0:
          id = state.integer($reader.integer(), path, 'id', _messages);
        case 1:
          productName = state.string(
            $reader.string(),
            path,
            'product_name',
            _messages,
          );
        case 2:
          price = state.decimal($reader.number(), path, 'price', _messages);
        case 3:
          inStock = state.boolean(
            $reader.boolean(),
            path,
            'in_stock',
            _messages,
          );
        case 4:
          soldAt = state.date($reader.string(), path, 'sold_at', _messages);
          if (soldAt is Invalid) $reader.giveUp();
        case 5:
          secret = state.string($reader.string(), path, 'secret', _messages);
        default:
          $reader.skip();
      }
    }
    if (id == null || id is Undefined) $reader.giveUp();
    if (productName == null || productName is Undefined) $reader.giveUp();
    if (price == null || price is Undefined) $reader.giveUp();
    if (inStock == null || inStock is Undefined) $reader.giveUp();
    if (secret == null || secret is Undefined) $reader.giveUp();
    $reader.end();
    return SecretProductView(
      id: id as int,
      productName: productName as String,
      price: price as double,
      inStock: inStock as bool,
      secret: secret as String,
      soldAt: soldAt is Undefined ? null : soldAt as DateTime?,
    );
  }

  @override
  SecretProductView fromMap(Map<String, dynamic> map) {
    return SecretProductView(
      id: (map['id'] as num).toInt(),
      productName: map['product_name'] as String,
      price: (map['price'] as num).toDouble(),
      inStock: map['in_stock'] as bool,
      secret: map['secret'] as String,
      soldAt: map['sold_at'] == null
          ? null
          : (DateTime.parse(map['sold_at'] as String).toUtc()),
    );
  }

  @override
  Map<String, dynamic> toMap(SecretProductView dto) {
    DateTime? soldAt = dto.soldAt;
    return <String, dynamic>{
      'id': dto.id,
      'product_name': dto.productName,
      'price': dto.price,
      'in_stock': dto.inStock,
      'sold_at': soldAt == null ? null : soldAt.toIso8601String(),
      'secret': dto.secret,
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeSecretProductView(object as SecretProductView, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'SecretProductView',
      'properties': <String, dynamic>{
        'id': <String, dynamic>{'type': 'integer'},
        'product_name': <String, dynamic>{'type': 'string'},
        'price': <String, dynamic>{'type': 'number'},
        'in_stock': <String, dynamic>{'type': 'boolean'},
        'sold_at': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
          'format': 'date-time',
        },
        'secret': <String, dynamic>{'type': 'string'},
      },
      'required': <dynamic>[
        'id',
        'product_name',
        'price',
        'in_stock',
        'secret',
      ],
    };
  }
}

/// Writes the JSON of [SecretProductView], as `toMap()` gives it.
void $writeSecretProductView(SecretProductView dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a226469227b);
    at += 6;
    at = writer.putInt(at, dto.id);
    writer.word(at, 0x6375646f7270222c);
    writer.word(at + 8, 0x3a22656d616e5f74);
    writer.word(at + 16, 0x22);
    at += 17;
    at = writer.putText(at, dto.productName);
    writer.word(at, 0x6563697270222c22);
    writer.word(at + 8, 0x3a22);
    at += 10;
    writer.end(at);
    writer.value(dto.price);
    at = writer.begin();
    writer.word(at, 0x6f74735f6e69222c);
    writer.word(at + 8, 0x3a226b63);
    at += 12;
    {
      bool $v = dto.inStock;
      writer.word(at, $v ? 0x65757274 : 0x65736c6166);
      at += $v ? 4 : 5;
    }
    writer.word(at, 0x615f646c6f73222c);
    writer.word(at + 8, 0x3a2274);
    at += 11;
    writer.end(at);
    writer.dateTime(dto.soldAt);
    at = writer.begin();
    writer.word(at, 0x746572636573222c);
    writer.word(at + 8, 0x223a22);
    at += 11;
    at = writer.putText(at, dto.secret);
    writer.word(at, 0x7d22);
    at += 2;
    writer.end(at);
    return;
  }
  writer.run(_$SecretProductViewDto._idKey);
  writer.integer(dto.id);
  writer.run(_$SecretProductViewDto._productNameKey);
  writer.string(dto.productName);
  writer.run(_$SecretProductViewDto._priceKey);
  writer.value(dto.price);
  writer.run(_$SecretProductViewDto._inStockKey);
  writer.boolean(dto.inStock);
  writer.run(_$SecretProductViewDto._soldAtKey);
  writer.dateTime(dto.soldAt);
  writer.run(_$SecretProductViewDto._secretKey);
  writer.string(dto.secret);
  writer.run(_$SecretProductViewDto._end);
}

/// The checks, the converter and the JSON Schema of [MixedView].
const DtoSchema<MixedView> $MixedViewDto = _$MixedViewDto();

class _$MixedViewDto extends DtoSchema<MixedView>
    implements JsonObjectWriter, JsonObjectReader {
  const _$MixedViewDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'dates',
    'roles',
    'days',
    'grid',
    'own',
    'owns',
    'product',
    'products',
    'by_name',
    'maybe_products',
    'maybe_by_name',
    'maybe_dates',
    'sparse',
    'sparse_days',
    'xrays',
  ]);
  static final JsonRun _datesKey = JsonRun('{"dates":[');
  static final JsonRun _rolesKey = JsonRun('],"roles":[');
  static final JsonRun _daysKey = JsonRun('],"days":');
  static final JsonRun _gridKey = JsonRun(',"grid":');
  static final JsonRun _ownKey = JsonRun(',"own":');
  static final JsonRun _ownsKey = JsonRun(',"owns":');
  static final JsonRun _productKey = JsonRun(',"product":');
  static final JsonRun _productsKey = JsonRun(',"products":[');
  static final JsonRun _byNameKey = JsonRun('],"by_name":');
  static final JsonRun _maybeProductsKey = JsonRun(',"maybe_products":');
  static final JsonRun _maybeByNameKey = JsonRun(',"maybe_by_name":');
  static final JsonRun _maybeDatesKey = JsonRun(',"maybe_dates":');
  static final JsonRun _sparseKey = JsonRun(',"sparse":');
  static final JsonRun _sparseDaysKey = JsonRun(',"sparse_days":');
  static final JsonRun _xraysKey = JsonRun(',"xrays":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => MixedView;

  @override
  String get name => 'MixedView';

  @override
  bool get usesRequiredWhen => false;

  @override
  MixedView? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // dates: List<DateTime>
    Object? dates = state.list(
      state.read(input, 'dates'),
      path,
      'dates',
      _messages,
    );
    if (dates is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'dates'];
      List<DateTime> o0 = <DateTime>[];
      for (int i0 = 0; i0 < dates.length; i0++) {
        Object? x0 = state.date(dates[i0], q0, i0, _messages);
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as DateTime);
        }
      }
      dates = state.issues.length != b0 ? invalid : o0;
    }
    if (dates == null || dates is Undefined || state.emptyList(dates)) {
      state.required(path, 'dates', _messages);
      dates = invalid;
    }
    // roles: List<Role>
    Object? roles = state.list(
      state.read(input, 'roles'),
      path,
      'roles',
      _messages,
    );
    if (roles is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'roles'];
      List<Role> o0 = <Role>[];
      for (int i0 = 0; i0 < roles.length; i0++) {
        Object? x0 = state.enumName(
          roles[i0],
          q0,
          i0,
          _messages,
          const <String>['admin', 'user'],
        );
        if (x0 is String) {
          x0 = switch (x0) {
            'admin' => Role.admin,
            _ => Role.user,
          };
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as Role);
        }
      }
      roles = state.issues.length != b0 ? invalid : o0;
    }
    if (roles == null || roles is Undefined || state.emptyList(roles)) {
      state.required(path, 'roles', _messages);
      roles = invalid;
    }
    // days: Map<String, DateTime>
    Object? days = state.object(
      state.read(input, 'days'),
      path,
      'days',
      _messages,
    );
    if (days is Map) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'days'];
      Map<String, DateTime> o0 = <String, DateTime>{};
      for (MapEntry<dynamic, dynamic> n0 in days.entries) {
        String k0 = '${n0.key}';
        Object? x0 = state.date(n0.value, q0, k0, _messages);
        if (x0 == null || x0 is Undefined) {
          state.required(q0, k0, _messages);
        } else if (x0 is! Invalid) {
          o0[k0] = x0 as DateTime;
        }
      }
      days = state.issues.length != b0 ? invalid : o0;
    }
    if (days == null || days is Undefined)
      state.required(path, 'days', _messages);
    // grid: List<List<Role>>
    Object? grid = state.list(
      state.read(input, 'grid'),
      path,
      'grid',
      _messages,
    );
    if (grid is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'grid'];
      List<List<Role>> o0 = <List<Role>>[];
      for (int i0 = 0; i0 < grid.length; i0++) {
        Object? x0 = state.list(grid[i0], q0, i0, _messages);
        if (x0 is List) {
          int b1 = state.issues.length;
          List<Object> q1 = <Object>[...q0, i0];
          List<Role> o1 = <Role>[];
          for (int i1 = 0; i1 < x0.length; i1++) {
            Object? x1 = state.enumName(
              x0[i1],
              q1,
              i1,
              _messages,
              const <String>['admin', 'user'],
            );
            if (x1 is String) {
              x1 = switch (x1) {
                'admin' => Role.admin,
                _ => Role.user,
              };
            }
            if (x1 == null || x1 is Undefined) {
              state.required(q1, i1, _messages);
            } else if (x1 is! Invalid) {
              o1.add(x1 as Role);
            }
          }
          x0 = state.issues.length != b1 ? invalid : o1;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as List<Role>);
        }
      }
      grid = state.issues.length != b0 ? invalid : o0;
    }
    if (grid == null || grid is Undefined || state.emptyList(grid)) {
      state.required(path, 'grid', _messages);
      grid = invalid;
    }
    // own: OwnJson
    Object? own = state.object(
      state.read(input, 'own'),
      path,
      'own',
      _messages,
    );
    if (own is Map) {
      own =
          $OwnJsonDto.convert(own, state, <Object>[...path, 'own']) ?? invalid;
    }
    if (own == null || own is Undefined) state.required(path, 'own', _messages);
    // owns: List<OwnJson>
    Object? owns = state.list(
      state.read(input, 'owns'),
      path,
      'owns',
      _messages,
    );
    if (owns is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'owns'];
      List<OwnJson> o0 = <OwnJson>[];
      for (int i0 = 0; i0 < owns.length; i0++) {
        Object? x0 = state.object(owns[i0], q0, i0, _messages);
        if (x0 is Map) {
          x0 = $OwnJsonDto.convert(x0, state, <Object>[...q0, i0]) ?? invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as OwnJson);
        }
      }
      owns = state.issues.length != b0 ? invalid : o0;
    }
    if (owns == null || owns is Undefined || state.emptyList(owns)) {
      state.required(path, 'owns', _messages);
      owns = invalid;
    }
    // product: ProductView?
    Object? product = state.object(
      state.read(input, 'product'),
      path,
      'product',
      _messages,
    );
    if (product is Map) {
      product =
          $ProductViewDto.convert(product, state, <Object>[
            ...path,
            'product',
          ]) ??
          invalid;
    }
    // products: List<ProductView>
    Object? products = state.list(
      state.read(input, 'products'),
      path,
      'products',
      _messages,
    );
    if (products is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'products'];
      List<ProductView> o0 = <ProductView>[];
      for (int i0 = 0; i0 < products.length; i0++) {
        Object? x0 = state.object(products[i0], q0, i0, _messages);
        if (x0 is Map) {
          x0 =
              $ProductViewDto.convert(x0, state, <Object>[...q0, i0]) ??
              invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as ProductView);
        }
      }
      products = state.issues.length != b0 ? invalid : o0;
    }
    if (products == null ||
        products is Undefined ||
        state.emptyList(products)) {
      state.required(path, 'products', _messages);
      products = invalid;
    }
    // byName: Map<String, ProductView>
    Object? byName = state.object(
      state.read(input, 'by_name'),
      path,
      'by_name',
      _messages,
    );
    if (byName is Map) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'by_name'];
      Map<String, ProductView> o0 = <String, ProductView>{};
      for (MapEntry<dynamic, dynamic> n0 in byName.entries) {
        String k0 = '${n0.key}';
        Object? x0 = state.object(n0.value, q0, k0, _messages);
        if (x0 is Map) {
          x0 =
              $ProductViewDto.convert(x0, state, <Object>[...q0, k0]) ??
              invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, k0, _messages);
        } else if (x0 is! Invalid) {
          o0[k0] = x0 as ProductView;
        }
      }
      byName = state.issues.length != b0 ? invalid : o0;
    }
    if (byName == null || byName is Undefined)
      state.required(path, 'by_name', _messages);
    // maybeProducts: List<ProductView>?
    Object? maybeProducts = state.list(
      state.read(input, 'maybe_products'),
      path,
      'maybe_products',
      _messages,
    );
    if (maybeProducts is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'maybe_products'];
      List<ProductView> o0 = <ProductView>[];
      for (int i0 = 0; i0 < maybeProducts.length; i0++) {
        Object? x0 = state.object(maybeProducts[i0], q0, i0, _messages);
        if (x0 is Map) {
          x0 =
              $ProductViewDto.convert(x0, state, <Object>[...q0, i0]) ??
              invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as ProductView);
        }
      }
      maybeProducts = state.issues.length != b0 ? invalid : o0;
    }
    // maybeByName: Map<String, ProductView>?
    Object? maybeByName = state.object(
      state.read(input, 'maybe_by_name'),
      path,
      'maybe_by_name',
      _messages,
    );
    if (maybeByName is Map) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'maybe_by_name'];
      Map<String, ProductView> o0 = <String, ProductView>{};
      for (MapEntry<dynamic, dynamic> n0 in maybeByName.entries) {
        String k0 = '${n0.key}';
        Object? x0 = state.object(n0.value, q0, k0, _messages);
        if (x0 is Map) {
          x0 =
              $ProductViewDto.convert(x0, state, <Object>[...q0, k0]) ??
              invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, k0, _messages);
        } else if (x0 is! Invalid) {
          o0[k0] = x0 as ProductView;
        }
      }
      maybeByName = state.issues.length != b0 ? invalid : o0;
    }
    // maybeDates: List<DateTime>?
    Object? maybeDates = state.list(
      state.read(input, 'maybe_dates'),
      path,
      'maybe_dates',
      _messages,
    );
    if (maybeDates is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'maybe_dates'];
      List<DateTime> o0 = <DateTime>[];
      for (int i0 = 0; i0 < maybeDates.length; i0++) {
        Object? x0 = state.date(maybeDates[i0], q0, i0, _messages);
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as DateTime);
        }
      }
      maybeDates = state.issues.length != b0 ? invalid : o0;
    }
    // sparse: Map<String, ProductView?>
    Object? sparse = state.object(
      state.read(input, 'sparse'),
      path,
      'sparse',
      _messages,
    );
    if (sparse is Map) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'sparse'];
      Map<String, ProductView?> o0 = <String, ProductView?>{};
      for (MapEntry<dynamic, dynamic> n0 in sparse.entries) {
        String k0 = '${n0.key}';
        Object? x0 = state.object(n0.value, q0, k0, _messages);
        if (x0 is Map) {
          x0 =
              $ProductViewDto.convert(x0, state, <Object>[...q0, k0]) ??
              invalid;
        }
        if (x0 == null || x0 is Undefined) {
          o0[k0] = null;
        } else if (x0 is! Invalid) {
          o0[k0] = x0 as ProductView?;
        }
      }
      sparse = state.issues.length != b0 ? invalid : o0;
    }
    if (sparse == null) state.required(path, 'sparse', _messages);
    // sparseDays: Map<String, DateTime?>
    Object? sparseDays = state.object(
      state.read(input, 'sparse_days'),
      path,
      'sparse_days',
      _messages,
    );
    if (sparseDays is Map) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'sparse_days'];
      Map<String, DateTime?> o0 = <String, DateTime?>{};
      for (MapEntry<dynamic, dynamic> n0 in sparseDays.entries) {
        String k0 = '${n0.key}';
        Object? x0 = state.date(n0.value, q0, k0, _messages);
        if (x0 == null || x0 is Undefined) {
          o0[k0] = null;
        } else if (x0 is! Invalid) {
          o0[k0] = x0 as DateTime?;
        }
      }
      sparseDays = state.issues.length != b0 ? invalid : o0;
    }
    if (sparseDays == null) state.required(path, 'sparse_days', _messages);
    // xrays: Map<String, XRay>
    Object? xrays = state.object(
      state.read(input, 'xrays'),
      path,
      'xrays',
      _messages,
    );
    if (xrays is Map) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'xrays'];
      Map<String, XRay> o0 = <String, XRay>{};
      for (MapEntry<dynamic, dynamic> n0 in xrays.entries) {
        String k0 = '${n0.key}';
        Object? x0 = state.object(n0.value, q0, k0, _messages);
        if (x0 is Map) {
          x0 = $XRayDto.convert(x0, state, <Object>[...q0, k0]) ?? invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, k0, _messages);
        } else if (x0 is! Invalid) {
          o0[k0] = x0 as XRay;
        }
      }
      xrays = state.issues.length != b0 ? invalid : o0;
    }
    if (xrays == null) state.required(path, 'xrays', _messages);
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return MixedView(
      dates: dates as List<DateTime>,
      roles: roles as List<Role>,
      days: days as Map<String, DateTime>,
      grid: grid as List<List<Role>>,
      own: own as OwnJson,
      owns: owns as List<OwnJson>,
      products: products as List<ProductView>,
      byName: byName as Map<String, ProductView>,
      product: product is Undefined ? null : product as ProductView?,
      maybeProducts: maybeProducts is Undefined
          ? null
          : maybeProducts as List<ProductView>?,
      maybeByName: maybeByName is Undefined
          ? null
          : maybeByName as Map<String, ProductView>?,
      maybeDates: maybeDates is Undefined
          ? null
          : maybeDates as List<DateTime>?,
      sparse: sparse is Undefined
          ? const <String, ProductView?>{}
          : sparse as Map<String, ProductView?>,
      sparseDays: sparseDays is Undefined
          ? const <String, DateTime?>{}
          : sparseDays as Map<String, DateTime?>,
      xrays: xrays is Undefined
          ? const <String, XRay>{}
          : xrays as Map<String, XRay>,
    );
  }

  @override
  MixedView? readObject(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? dates = undefined;
    Object? roles = undefined;
    Object? days = undefined;
    Object? grid = undefined;
    Object? own = undefined;
    Object? owns = undefined;
    Object? product = undefined;
    Object? products = undefined;
    Object? byName = undefined;
    Object? maybeProducts = undefined;
    Object? maybeByName = undefined;
    Object? maybeDates = undefined;
    Object? sparse = undefined;
    Object? sparseDays = undefined;
    Object? xrays = undefined;
    for (
      int $at = $reader.firstKey(_jsonKeys);
      $at != JsonKeys.end;
      $at = $reader.nextKey(_jsonKeys, $at)
    ) {
      switch ($at) {
        case 0:
          if ($reader.startList()) {
            List<DateTime> o0 = <DateTime>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = state.date($reader.string(), path, 0, _messages);
              if (x0 is Invalid) $reader.giveUp();
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as DateTime);
            }
            dates = o0;
          } else {
            dates = null;
          }
        case 1:
          if ($reader.startList()) {
            List<Role> o0 = <Role>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = state.enumName(
                $reader.string(),
                path,
                0,
                _messages,
                const <String>['admin', 'user'],
              );
              if (x0 is String) {
                x0 = switch (x0) {
                  'admin' => Role.admin,
                  _ => Role.user,
                };
              }
              if (x0 is Invalid) $reader.giveUp();
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as Role);
            }
            roles = o0;
          } else {
            roles = null;
          }
        case 2:
          if ($reader.startObject()) {
            Map<String, DateTime> o0 = <String, DateTime>{};
            for (
              String? k0 = $reader.firstText();
              k0 != null;
              k0 = $reader.nextText()
            ) {
              Object? x0;
              x0 = state.date($reader.string(), path, k0, _messages);
              if (x0 is Invalid) $reader.giveUp();
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0[k0] = x0 as DateTime;
            }
            days = o0;
          } else {
            days = null;
          }
        case 3:
          if ($reader.startList()) {
            List<List<Role>> o0 = <List<Role>>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              if ($reader.startList()) {
                List<Role> o1 = <Role>[];
                for (
                  bool k1 = $reader.firstItem();
                  k1;
                  k1 = $reader.nextItem()
                ) {
                  Object? x1;
                  x1 = state.enumName(
                    $reader.string(),
                    path,
                    0,
                    _messages,
                    const <String>['admin', 'user'],
                  );
                  if (x1 is String) {
                    x1 = switch (x1) {
                      'admin' => Role.admin,
                      _ => Role.user,
                    };
                  }
                  if (x1 is Invalid) $reader.giveUp();
                  if (x1 == null || x1 is Undefined) $reader.giveUp();
                  o1.add(x1 as Role);
                }
                x0 = o1;
              } else {
                x0 = null;
              }
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as List<Role>);
            }
            grid = o0;
          } else {
            grid = null;
          }
        case 4:
          own = $reader.startObject()
              ? $reader.object($OwnJsonDto, state)
              : null;
        case 5:
          if ($reader.startList()) {
            List<OwnJson> o0 = <OwnJson>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = $reader.startObject()
                  ? $reader.object($OwnJsonDto, state)
                  : null;
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as OwnJson);
            }
            owns = o0;
          } else {
            owns = null;
          }
        case 6:
          product = $reader.startObject()
              ? $reader.object($ProductViewDto, state)
              : null;
        case 7:
          if ($reader.startList()) {
            List<ProductView> o0 = <ProductView>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = $reader.startObject()
                  ? $reader.object($ProductViewDto, state)
                  : null;
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as ProductView);
            }
            products = o0;
          } else {
            products = null;
          }
        case 8:
          if ($reader.startObject()) {
            Map<String, ProductView> o0 = <String, ProductView>{};
            for (
              String? k0 = $reader.firstText();
              k0 != null;
              k0 = $reader.nextText()
            ) {
              Object? x0;
              x0 = $reader.startObject()
                  ? $reader.object($ProductViewDto, state)
                  : null;
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0[k0] = x0 as ProductView;
            }
            byName = o0;
          } else {
            byName = null;
          }
        case 9:
          if ($reader.startList()) {
            List<ProductView> o0 = <ProductView>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = $reader.startObject()
                  ? $reader.object($ProductViewDto, state)
                  : null;
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as ProductView);
            }
            maybeProducts = o0;
          } else {
            maybeProducts = null;
          }
        case 10:
          if ($reader.startObject()) {
            Map<String, ProductView> o0 = <String, ProductView>{};
            for (
              String? k0 = $reader.firstText();
              k0 != null;
              k0 = $reader.nextText()
            ) {
              Object? x0;
              x0 = $reader.startObject()
                  ? $reader.object($ProductViewDto, state)
                  : null;
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0[k0] = x0 as ProductView;
            }
            maybeByName = o0;
          } else {
            maybeByName = null;
          }
        case 11:
          if ($reader.startList()) {
            List<DateTime> o0 = <DateTime>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = state.date($reader.string(), path, 0, _messages);
              if (x0 is Invalid) $reader.giveUp();
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as DateTime);
            }
            maybeDates = o0;
          } else {
            maybeDates = null;
          }
        case 12:
          if ($reader.startObject()) {
            Map<String, ProductView?> o0 = <String, ProductView?>{};
            for (
              String? k0 = $reader.firstText();
              k0 != null;
              k0 = $reader.nextText()
            ) {
              Object? x0;
              x0 = $reader.startObject()
                  ? $reader.object($ProductViewDto, state)
                  : null;
              o0[k0] = x0 is Undefined ? null : x0 as ProductView?;
            }
            sparse = o0;
          } else {
            sparse = null;
          }
        case 13:
          if ($reader.startObject()) {
            Map<String, DateTime?> o0 = <String, DateTime?>{};
            for (
              String? k0 = $reader.firstText();
              k0 != null;
              k0 = $reader.nextText()
            ) {
              Object? x0;
              x0 = state.date($reader.string(), path, k0, _messages);
              if (x0 is Invalid) $reader.giveUp();
              o0[k0] = x0 is Undefined ? null : x0 as DateTime?;
            }
            sparseDays = o0;
          } else {
            sparseDays = null;
          }
        case 14:
          if ($reader.startObject()) {
            Map<String, XRay> o0 = <String, XRay>{};
            for (
              String? k0 = $reader.firstText();
              k0 != null;
              k0 = $reader.nextText()
            ) {
              Object? x0;
              x0 = $reader.startObject()
                  ? $reader.object($XRayDto, state)
                  : null;
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0[k0] = x0 as XRay;
            }
            xrays = o0;
          } else {
            xrays = null;
          }
        default:
          $reader.skip();
      }
    }
    if (dates == null || dates is Undefined || state.emptyList(dates))
      $reader.giveUp();
    if (roles == null || roles is Undefined || state.emptyList(roles))
      $reader.giveUp();
    if (days == null || days is Undefined) $reader.giveUp();
    if (grid == null || grid is Undefined || state.emptyList(grid))
      $reader.giveUp();
    if (own == null || own is Undefined) $reader.giveUp();
    if (owns == null || owns is Undefined || state.emptyList(owns))
      $reader.giveUp();
    if (products == null || products is Undefined || state.emptyList(products))
      $reader.giveUp();
    if (byName == null || byName is Undefined) $reader.giveUp();
    if (sparse == null) $reader.giveUp();
    if (sparseDays == null) $reader.giveUp();
    if (xrays == null) $reader.giveUp();
    $reader.end();
    return MixedView(
      dates: dates as List<DateTime>,
      roles: roles as List<Role>,
      days: days as Map<String, DateTime>,
      grid: grid as List<List<Role>>,
      own: own as OwnJson,
      owns: owns as List<OwnJson>,
      products: products as List<ProductView>,
      byName: byName as Map<String, ProductView>,
      product: product is Undefined ? null : product as ProductView?,
      maybeProducts: maybeProducts is Undefined
          ? null
          : maybeProducts as List<ProductView>?,
      maybeByName: maybeByName is Undefined
          ? null
          : maybeByName as Map<String, ProductView>?,
      maybeDates: maybeDates is Undefined
          ? null
          : maybeDates as List<DateTime>?,
      sparse: sparse is Undefined
          ? const <String, ProductView?>{}
          : sparse as Map<String, ProductView?>,
      sparseDays: sparseDays is Undefined
          ? const <String, DateTime?>{}
          : sparseDays as Map<String, DateTime?>,
      xrays: xrays is Undefined
          ? const <String, XRay>{}
          : xrays as Map<String, XRay>,
    );
  }

  @override
  MixedView fromMap(Map<String, dynamic> map) {
    return MixedView(
      dates: <DateTime>[
        for (Object? x0 in map['dates'] as List<dynamic>)
          DateTime.parse(x0 as String).toUtc(),
      ],
      roles: <Role>[
        for (Object? x0 in map['roles'] as List<dynamic>)
          Role.values.byName(x0 as String),
      ],
      days: <String, DateTime>{
        for (MapEntry<dynamic, dynamic> x0
            in (map['days'] as Map<dynamic, dynamic>).entries)
          x0.key as String: DateTime.parse(x0.value as String).toUtc(),
      },
      grid: <List<Role>>[
        for (Object? x0 in map['grid'] as List<dynamic>)
          <Role>[
            for (Object? x1 in x0 as List<dynamic>)
              Role.values.byName(x1 as String),
          ],
      ],
      own: $OwnJsonDto.fromMap(map['own'] as Map<String, dynamic>),
      owns: <OwnJson>[
        for (Object? x0 in map['owns'] as List<dynamic>)
          $OwnJsonDto.fromMap(x0 as Map<String, dynamic>),
      ],
      products: <ProductView>[
        for (Object? x0 in map['products'] as List<dynamic>)
          $ProductViewDto.fromMap(x0 as Map<String, dynamic>),
      ],
      byName: <String, ProductView>{
        for (MapEntry<dynamic, dynamic> x0
            in (map['by_name'] as Map<dynamic, dynamic>).entries)
          x0.key as String: $ProductViewDto.fromMap(
            x0.value as Map<String, dynamic>,
          ),
      },
      product: map['product'] == null
          ? null
          : ($ProductViewDto.fromMap(map['product'] as Map<String, dynamic>)),
      maybeProducts: map['maybe_products'] == null
          ? null
          : (<ProductView>[
              for (Object? x0 in map['maybe_products'] as List<dynamic>)
                $ProductViewDto.fromMap(x0 as Map<String, dynamic>),
            ]),
      maybeByName: map['maybe_by_name'] == null
          ? null
          : (<String, ProductView>{
              for (MapEntry<dynamic, dynamic> x0
                  in (map['maybe_by_name'] as Map<dynamic, dynamic>).entries)
                x0.key as String: $ProductViewDto.fromMap(
                  x0.value as Map<String, dynamic>,
                ),
            }),
      maybeDates: map['maybe_dates'] == null
          ? null
          : (<DateTime>[
              for (Object? x0 in map['maybe_dates'] as List<dynamic>)
                DateTime.parse(x0 as String).toUtc(),
            ]),
      sparse: map.containsKey('sparse')
          ? <String, ProductView?>{
              for (MapEntry<dynamic, dynamic> x0
                  in (map['sparse'] as Map<dynamic, dynamic>).entries)
                x0.key as String: x0.value == null
                    ? null
                    : ($ProductViewDto.fromMap(
                        x0.value as Map<String, dynamic>,
                      )),
            }
          : const <String, ProductView?>{},
      sparseDays: map.containsKey('sparse_days')
          ? <String, DateTime?>{
              for (MapEntry<dynamic, dynamic> x0
                  in (map['sparse_days'] as Map<dynamic, dynamic>).entries)
                x0.key as String: x0.value == null
                    ? null
                    : (DateTime.parse(x0.value as String).toUtc()),
            }
          : const <String, DateTime?>{},
      xrays: map.containsKey('xrays')
          ? <String, XRay>{
              for (MapEntry<dynamic, dynamic> x0
                  in (map['xrays'] as Map<dynamic, dynamic>).entries)
                x0.key as String: $XRayDto.fromMap(
                  x0.value as Map<String, dynamic>,
                ),
            }
          : const <String, XRay>{},
    );
  }

  @override
  Map<String, dynamic> toMap(MixedView dto) {
    ProductView? product = dto.product;
    List<ProductView>? maybeProducts = dto.maybeProducts;
    Map<String, ProductView>? maybeByName = dto.maybeByName;
    List<DateTime>? maybeDates = dto.maybeDates;
    return <String, dynamic>{
      'dates': <dynamic>[for (DateTime x0 in dto.dates) x0.toIso8601String()],
      'roles': <dynamic>[for (Role x0 in dto.roles) x0.name],
      'days': <String, dynamic>{
        for (MapEntry<String, DateTime> x0 in dto.days.entries)
          x0.key: x0.value.toIso8601String(),
      },
      'grid': <dynamic>[
        for (List<Role> x0 in dto.grid) <dynamic>[for (Role x1 in x0) x1.name],
      ],
      'own': $OwnJsonDto.toMap(dto.own),
      'owns': <dynamic>[for (OwnJson x0 in dto.owns) $OwnJsonDto.toMap(x0)],
      'product': product == null ? null : $ProductViewDto.toMap(product),
      'products': <dynamic>[
        for (ProductView x0 in dto.products) $ProductViewDto.toMap(x0),
      ],
      'by_name': <String, dynamic>{
        for (MapEntry<String, ProductView> x0 in dto.byName.entries)
          x0.key: $ProductViewDto.toMap(x0.value),
      },
      'maybe_products': maybeProducts == null
          ? null
          : <dynamic>[
              for (ProductView x0 in maybeProducts) $ProductViewDto.toMap(x0),
            ],
      'maybe_by_name': maybeByName == null
          ? null
          : <String, dynamic>{
              for (MapEntry<String, ProductView> x0 in maybeByName.entries)
                x0.key: $ProductViewDto.toMap(x0.value),
            },
      'maybe_dates': maybeDates == null
          ? null
          : <dynamic>[for (DateTime x0 in maybeDates) x0.toIso8601String()],
      'sparse': <String, dynamic>{
        for (MapEntry<String, ProductView?> x0 in dto.sparse.entries)
          x0.key: switch (x0.value) {
            ProductView? v0 => v0 == null ? null : $ProductViewDto.toMap(v0),
          },
      },
      'sparse_days': <String, dynamic>{
        for (MapEntry<String, DateTime?> x0 in dto.sparseDays.entries)
          x0.key: switch (x0.value) {
            DateTime? v0 => v0 == null ? null : v0.toIso8601String(),
          },
      },
      'xrays': <String, dynamic>{
        for (MapEntry<String, XRay> x0 in dto.xrays.entries)
          x0.key: $XRayDto.toMap(x0.value),
      },
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeMixedView(object as MixedView, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'MixedView',
      'properties': <String, dynamic>{
        'dates': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'type': 'string', 'format': 'date-time'},
        },
        'roles': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{
            'type': 'string',
            'enum': <dynamic>['admin', 'user'],
          },
        },
        'days': <String, dynamic>{
          'type': 'object',
          'additionalProperties': <String, dynamic>{
            'type': 'string',
            'format': 'date-time',
          },
        },
        'grid': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{
            'type': 'array',
            'items': <String, dynamic>{
              'type': 'string',
              'enum': <dynamic>['admin', 'user'],
            },
          },
        },
        'own': <String, dynamic>{'\$ref': '#/\$defs/OwnJson'},
        'owns': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'\$ref': '#/\$defs/OwnJson'},
        },
        'product': <String, dynamic>{
          'anyOf': <dynamic>[
            <String, dynamic>{'\$ref': '#/\$defs/ProductView'},
            <String, dynamic>{'type': 'null'},
          ],
        },
        'products': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'\$ref': '#/\$defs/ProductView'},
        },
        'by_name': <String, dynamic>{
          'type': 'object',
          'additionalProperties': <String, dynamic>{
            '\$ref': '#/\$defs/ProductView',
          },
        },
        'maybe_products': <String, dynamic>{
          'type': <dynamic>['array', 'null'],
          'items': <String, dynamic>{'\$ref': '#/\$defs/ProductView'},
        },
        'maybe_by_name': <String, dynamic>{
          'type': <dynamic>['object', 'null'],
          'additionalProperties': <String, dynamic>{
            '\$ref': '#/\$defs/ProductView',
          },
        },
        'maybe_dates': <String, dynamic>{
          'type': <dynamic>['array', 'null'],
          'items': <String, dynamic>{'type': 'string', 'format': 'date-time'},
        },
        'sparse': <String, dynamic>{
          'type': 'object',
          'additionalProperties': <String, dynamic>{
            'anyOf': <dynamic>[
              <String, dynamic>{'\$ref': '#/\$defs/ProductView'},
              <String, dynamic>{'type': 'null'},
            ],
          },
          'default': <String, dynamic>{},
        },
        'sparse_days': <String, dynamic>{
          'type': 'object',
          'additionalProperties': <String, dynamic>{
            'type': <dynamic>['string', 'null'],
            'format': 'date-time',
          },
          'default': <String, dynamic>{},
        },
        'xrays': <String, dynamic>{
          'type': 'object',
          'additionalProperties': <String, dynamic>{'\$ref': '#/\$defs/XRay'},
          'default': <String, dynamic>{},
        },
      },
      'required': <dynamic>[
        'dates',
        'roles',
        'days',
        'grid',
        'own',
        'owns',
        'products',
        'by_name',
      ],
      '\$defs': <String, dynamic>{
        'OwnJson': <String, dynamic>{
          'type': 'object',
          'title': 'OwnJson',
          'properties': <String, dynamic>{
            'id': <String, dynamic>{'type': 'integer'},
          },
          'required': <dynamic>['id'],
        },
        'ProductView': <String, dynamic>{
          'type': 'object',
          'title': 'ProductView',
          'properties': <String, dynamic>{
            'id': <String, dynamic>{'type': 'integer'},
            'product_name': <String, dynamic>{'type': 'string'},
            'price': <String, dynamic>{'type': 'number'},
            'in_stock': <String, dynamic>{'type': 'boolean'},
            'sold_at': <String, dynamic>{
              'type': <dynamic>['string', 'null'],
              'format': 'date-time',
            },
          },
          'required': <dynamic>['id', 'product_name', 'price', 'in_stock'],
        },
        'XRay': <String, dynamic>{
          'type': 'object',
          'title': 'XRay',
          'properties': <String, dynamic>{
            'id': <String, dynamic>{'type': 'integer'},
          },
          'required': <dynamic>['id'],
        },
      },
    };
  }
}

/// Writes the JSON of [MixedView], as `toMap()` gives it.
void $writeMixedView(MixedView dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x227365746164227b);
    writer.word(at + 8, 0x5b3a);
    at += 10;
    {
      List<DateTime> dates = dto.dates;
      for (int i = 0; i < dates.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.end(at);
        writer.dateTime(dates[i]);
        at = writer.begin();
      }
    }
    writer.room(at);
    writer.word(at, 0x73656c6f72222c5d);
    writer.word(at + 8, 0x5b3a22);
    at += 11;
    {
      List<Role> roles = dto.roles;
      for (int i = 0; i < roles.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.word(at, 0x22);
        at += 1;
        at = writer.putText(at, roles[i].name);
        writer.word(at, 0x22);
        at += 1;
      }
    }
    writer.room(at);
    writer.word(at, 0x2273796164222c5d);
    writer.word(at + 8, 0x3a);
    at += 9;
    writer.end(at);
    writer.value(<String, dynamic>{
      for (MapEntry<String, DateTime> x0 in dto.days.entries)
        x0.key: x0.value.toIso8601String(),
    });
    at = writer.begin();
    writer.word(at, 0x3a2264697267222c);
    at += 8;
    writer.end(at);
    writer.value(<dynamic>[
      for (List<Role> x0 in dto.grid) <dynamic>[for (Role x1 in x0) x1.name],
    ]);
    at = writer.begin();
    writer.word(at, 0x3a226e776f222c);
    at += 7;
    writer.end(at);
    writer.value($OwnJsonDto.toMap(dto.own));
    at = writer.begin();
    writer.word(at, 0x3a22736e776f222c);
    at += 8;
    writer.end(at);
    writer.value(<dynamic>[for (OwnJson x0 in dto.owns) $OwnJsonDto.toMap(x0)]);
    at = writer.begin();
    writer.word(at, 0x6375646f7270222c);
    writer.word(at + 8, 0x3a2274);
    at += 11;
    writer.end(at);
    if (dto.product case final $v?) {
      $writeProductView($v, writer);
    } else {
      writer.value(null);
    }
    at = writer.begin();
    writer.word(at, 0x6375646f7270222c);
    writer.word(at + 8, 0x5b3a227374);
    at += 13;
    {
      List<ProductView> products = dto.products;
      for (int i = 0; i < products.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.end(at);
        $writeProductView(products[i], writer);
        at = writer.begin();
      }
    }
    writer.room(at);
    writer.word(at, 0x616e5f7962222c5d);
    writer.word(at + 8, 0x3a22656d);
    at += 12;
    writer.end(at);
    writer.value(<String, dynamic>{
      for (MapEntry<String, ProductView> x0 in dto.byName.entries)
        x0.key: $ProductViewDto.toMap(x0.value),
    });
    at = writer.begin();
    writer.word(at, 0x5f656279616d222c);
    writer.word(at + 8, 0x73746375646f7270);
    writer.word(at + 16, 0x3a22);
    at += 18;
    writer.end(at);
    {
      List<ProductView>? maybeProducts = dto.maybeProducts;
      writer.value(
        maybeProducts == null
            ? null
            : <dynamic>[
                for (ProductView x0 in maybeProducts) $ProductViewDto.toMap(x0),
              ],
      );
    }
    at = writer.begin();
    writer.word(at, 0x5f656279616d222c);
    writer.word(at + 8, 0x22656d616e5f7962);
    writer.word(at + 16, 0x3a);
    at += 17;
    writer.end(at);
    {
      Map<String, ProductView>? maybeByName = dto.maybeByName;
      writer.value(
        maybeByName == null
            ? null
            : <String, dynamic>{
                for (MapEntry<String, ProductView> x0 in maybeByName.entries)
                  x0.key: $ProductViewDto.toMap(x0.value),
              },
      );
    }
    at = writer.begin();
    writer.word(at, 0x5f656279616d222c);
    writer.word(at + 8, 0x3a227365746164);
    at += 15;
    writer.end(at);
    {
      List<DateTime>? maybeDates = dto.maybeDates;
      writer.value(
        maybeDates == null
            ? null
            : <dynamic>[for (DateTime x0 in maybeDates) x0.toIso8601String()],
      );
    }
    at = writer.begin();
    writer.word(at, 0x657372617073222c);
    writer.word(at + 8, 0x3a22);
    at += 10;
    writer.end(at);
    writer.value(<String, dynamic>{
      for (MapEntry<String, ProductView?> x0 in dto.sparse.entries)
        x0.key: switch (x0.value) {
          ProductView? v0 => v0 == null ? null : $ProductViewDto.toMap(v0),
        },
    });
    at = writer.begin();
    writer.word(at, 0x657372617073222c);
    writer.word(at + 8, 0x3a22737961645f);
    at += 15;
    writer.end(at);
    writer.value(<String, dynamic>{
      for (MapEntry<String, DateTime?> x0 in dto.sparseDays.entries)
        x0.key: switch (x0.value) {
          DateTime? v0 => v0 == null ? null : v0.toIso8601String(),
        },
    });
    at = writer.begin();
    writer.word(at, 0x227379617278222c);
    writer.word(at + 8, 0x3a);
    at += 9;
    writer.end(at);
    writer.value(<String, dynamic>{
      for (MapEntry<String, XRay> x0 in dto.xrays.entries)
        x0.key: $XRayDto.toMap(x0.value),
    });
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$MixedViewDto._datesKey);
  {
    List<DateTime> dates = dto.dates;
    for (int i = 0; i < dates.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      writer.dateTime(dates[i]);
    }
  }
  writer.run(_$MixedViewDto._rolesKey);
  {
    List<Role> roles = dto.roles;
    for (int i = 0; i < roles.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      writer.string(roles[i].name);
    }
  }
  writer.run(_$MixedViewDto._daysKey);
  writer.value(<String, dynamic>{
    for (MapEntry<String, DateTime> x0 in dto.days.entries)
      x0.key: x0.value.toIso8601String(),
  });
  writer.run(_$MixedViewDto._gridKey);
  writer.value(<dynamic>[
    for (List<Role> x0 in dto.grid) <dynamic>[for (Role x1 in x0) x1.name],
  ]);
  writer.run(_$MixedViewDto._ownKey);
  writer.value($OwnJsonDto.toMap(dto.own));
  writer.run(_$MixedViewDto._ownsKey);
  writer.value(<dynamic>[for (OwnJson x0 in dto.owns) $OwnJsonDto.toMap(x0)]);
  writer.run(_$MixedViewDto._productKey);
  if (dto.product case final $v?) {
    $writeProductView($v, writer);
  } else {
    writer.value(null);
  }
  writer.run(_$MixedViewDto._productsKey);
  {
    List<ProductView> products = dto.products;
    for (int i = 0; i < products.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      $writeProductView(products[i], writer);
    }
  }
  writer.run(_$MixedViewDto._byNameKey);
  writer.value(<String, dynamic>{
    for (MapEntry<String, ProductView> x0 in dto.byName.entries)
      x0.key: $ProductViewDto.toMap(x0.value),
  });
  writer.run(_$MixedViewDto._maybeProductsKey);
  {
    List<ProductView>? maybeProducts = dto.maybeProducts;
    writer.value(
      maybeProducts == null
          ? null
          : <dynamic>[
              for (ProductView x0 in maybeProducts) $ProductViewDto.toMap(x0),
            ],
    );
  }
  writer.run(_$MixedViewDto._maybeByNameKey);
  {
    Map<String, ProductView>? maybeByName = dto.maybeByName;
    writer.value(
      maybeByName == null
          ? null
          : <String, dynamic>{
              for (MapEntry<String, ProductView> x0 in maybeByName.entries)
                x0.key: $ProductViewDto.toMap(x0.value),
            },
    );
  }
  writer.run(_$MixedViewDto._maybeDatesKey);
  {
    List<DateTime>? maybeDates = dto.maybeDates;
    writer.value(
      maybeDates == null
          ? null
          : <dynamic>[for (DateTime x0 in maybeDates) x0.toIso8601String()],
    );
  }
  writer.run(_$MixedViewDto._sparseKey);
  writer.value(<String, dynamic>{
    for (MapEntry<String, ProductView?> x0 in dto.sparse.entries)
      x0.key: switch (x0.value) {
        ProductView? v0 => v0 == null ? null : $ProductViewDto.toMap(v0),
      },
  });
  writer.run(_$MixedViewDto._sparseDaysKey);
  writer.value(<String, dynamic>{
    for (MapEntry<String, DateTime?> x0 in dto.sparseDays.entries)
      x0.key: switch (x0.value) {
        DateTime? v0 => v0 == null ? null : v0.toIso8601String(),
      },
  });
  writer.run(_$MixedViewDto._xraysKey);
  writer.value(<String, dynamic>{
    for (MapEntry<String, XRay> x0 in dto.xrays.entries)
      x0.key: $XRayDto.toMap(x0.value),
  });
  writer.run(_$MixedViewDto._end);
}

/// The checks, the converter and the JSON Schema of [XRay].
const DtoSchema<XRay> $XRayDto = _$XRayDto();

class _$XRayDto extends DtoSchema<XRay>
    implements JsonObjectWriter, JsonObjectReader {
  const _$XRayDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>['id']);
  static final JsonRun _idKey = JsonRun('{"id":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => XRay;

  @override
  String get name => 'XRay';

  @override
  bool get usesRequiredWhen => false;

  @override
  XRay? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // id: int
    Object? id = state.integer(state.read(input, 'id'), path, 'id', _messages);
    if (id == null || id is Undefined) state.required(path, 'id', _messages);
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return XRay(id: id as int);
  }

  @override
  XRay? readObject(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? id = undefined;
    for (
      int $at = $reader.firstKey(_jsonKeys);
      $at != JsonKeys.end;
      $at = $reader.nextKey(_jsonKeys, $at)
    ) {
      switch ($at) {
        case 0:
          id = state.integer($reader.integer(), path, 'id', _messages);
        default:
          $reader.skip();
      }
    }
    if (id == null || id is Undefined) $reader.giveUp();
    $reader.end();
    return XRay(id: id as int);
  }

  @override
  XRay fromMap(Map<String, dynamic> map) {
    return XRay(id: (map['id'] as num).toInt());
  }

  @override
  Map<String, dynamic> toMap(XRay dto) {
    return <String, dynamic>{'id': dto.id};
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeXRay(object as XRay, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'XRay',
      'properties': <String, dynamic>{
        'id': <String, dynamic>{'type': 'integer'},
      },
      'required': <dynamic>['id'],
    };
  }
}

/// Writes the JSON of [XRay], as `toMap()` gives it.
void $writeXRay(XRay dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a226469227b);
    at += 6;
    at = writer.putInt(at, dto.id);
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$XRayDto._idKey);
  writer.integer(dto.id);
  writer.run(_$XRayDto._end);
}

/// The checks, the converter and the JSON Schema of [RunsView].
const DtoSchema<RunsView> $RunsViewDto = _$RunsViewDto();

class _$RunsViewDto extends DtoSchema<RunsView>
    implements JsonObjectWriter, JsonObjectReader {
  const _$RunsViewDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'id',
    'tags',
    'notes',
    'numbers',
    'flags',
    'main',
    'products',
    'a "key" é \\ \$x',
    'active',
  ]);
  static final JsonRun _idKey = JsonRun('{"id":');
  static final JsonRun _tagsKey = JsonRun(',"tags":[');
  static final JsonRun _notesKey = JsonRun('],"notes":[');
  static final JsonRun _numbersKey = JsonRun('],"numbers":[');
  static final JsonRun _flagsKey = JsonRun('],"flags":[');
  static final JsonRun _mainKey = JsonRun('],"main":');
  static final JsonRun _productsKey = JsonRun(',"products":[');
  static final JsonRun _oddKey = JsonRun('],"a \\"key\\" é \\\\ \$x":');
  static final JsonRun _activeKey = JsonRun(',"active":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => RunsView;

  @override
  String get name => 'RunsView';

  @override
  bool get usesRequiredWhen => false;

  @override
  RunsView? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // id: int
    Object? id = state.integer(state.read(input, 'id'), path, 'id', _messages);
    if (id == null || id is Undefined) state.required(path, 'id', _messages);
    // tags: List<String>
    Object? tags = state.list(
      state.read(input, 'tags'),
      path,
      'tags',
      _messages,
    );
    if (tags is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'tags'];
      List<String> o0 = <String>[];
      for (int i0 = 0; i0 < tags.length; i0++) {
        Object? x0 = state.string(tags[i0], q0, i0, _messages);
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as String);
        }
      }
      tags = state.issues.length != b0 ? invalid : o0;
    }
    if (tags == null || tags is Undefined || state.emptyList(tags)) {
      state.required(path, 'tags', _messages);
      tags = invalid;
    }
    // notes: List<String?>
    Object? notes = state.list(
      state.read(input, 'notes'),
      path,
      'notes',
      _messages,
    );
    if (notes is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'notes'];
      List<String?> o0 = <String?>[];
      for (int i0 = 0; i0 < notes.length; i0++) {
        Object? x0 = state.string(notes[i0], q0, i0, _messages);
        if (x0 == null || x0 is Undefined) {
          o0.add(null);
        } else if (x0 is! Invalid) {
          o0.add(x0 as String?);
        }
      }
      notes = state.issues.length != b0 ? invalid : o0;
    }
    if (notes == null || notes is Undefined || state.emptyList(notes)) {
      state.required(path, 'notes', _messages);
      notes = invalid;
    }
    // numbers: List<int>
    Object? numbers = state.list(
      state.read(input, 'numbers'),
      path,
      'numbers',
      _messages,
    );
    if (numbers is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'numbers'];
      List<int> o0 = <int>[];
      for (int i0 = 0; i0 < numbers.length; i0++) {
        Object? x0 = state.integer(numbers[i0], q0, i0, _messages);
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as int);
        }
      }
      numbers = state.issues.length != b0 ? invalid : o0;
    }
    if (numbers == null || numbers is Undefined || state.emptyList(numbers)) {
      state.required(path, 'numbers', _messages);
      numbers = invalid;
    }
    // flags: List<bool>
    Object? flags = state.list(
      state.read(input, 'flags'),
      path,
      'flags',
      _messages,
    );
    if (flags is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'flags'];
      List<bool> o0 = <bool>[];
      for (int i0 = 0; i0 < flags.length; i0++) {
        Object? x0 = state.boolean(flags[i0], q0, i0, _messages);
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as bool);
        }
      }
      flags = state.issues.length != b0 ? invalid : o0;
    }
    if (flags == null || flags is Undefined || state.emptyList(flags)) {
      state.required(path, 'flags', _messages);
      flags = invalid;
    }
    // main: ProductView
    Object? main = state.object(
      state.read(input, 'main'),
      path,
      'main',
      _messages,
    );
    if (main is Map) {
      main =
          $ProductViewDto.convert(main, state, <Object>[...path, 'main']) ??
          invalid;
    }
    if (main == null || main is Undefined)
      state.required(path, 'main', _messages);
    // products: List<ProductView>
    Object? products = state.list(
      state.read(input, 'products'),
      path,
      'products',
      _messages,
    );
    if (products is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'products'];
      List<ProductView> o0 = <ProductView>[];
      for (int i0 = 0; i0 < products.length; i0++) {
        Object? x0 = state.object(products[i0], q0, i0, _messages);
        if (x0 is Map) {
          x0 =
              $ProductViewDto.convert(x0, state, <Object>[...q0, i0]) ??
              invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as ProductView);
        }
      }
      products = state.issues.length != b0 ? invalid : o0;
    }
    if (products == null ||
        products is Undefined ||
        state.emptyList(products)) {
      state.required(path, 'products', _messages);
      products = invalid;
    }
    // odd: String
    Object? odd = state.string(
      state.read(input, 'a "key" é \\ \$x'),
      path,
      'a "key" é \\ \$x',
      _messages,
    );
    if (odd == null || odd is Undefined)
      state.required(path, 'a "key" é \\ \$x', _messages);
    // active: bool
    Object? active = state.boolean(
      state.read(input, 'active'),
      path,
      'active',
      _messages,
    );
    if (active == null || active is Undefined)
      state.required(path, 'active', _messages);
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return RunsView(
      id: id as int,
      tags: tags as List<String>,
      notes: notes as List<String?>,
      numbers: numbers as List<int>,
      flags: flags as List<bool>,
      main: main as ProductView,
      products: products as List<ProductView>,
      odd: odd as String,
      active: active as bool,
    );
  }

  @override
  RunsView? readObject(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? id = undefined;
    Object? tags = undefined;
    Object? notes = undefined;
    Object? numbers = undefined;
    Object? flags = undefined;
    Object? main = undefined;
    Object? products = undefined;
    Object? odd = undefined;
    Object? active = undefined;
    for (
      int $at = $reader.firstKey(_jsonKeys);
      $at != JsonKeys.end;
      $at = $reader.nextKey(_jsonKeys, $at)
    ) {
      switch ($at) {
        case 0:
          id = state.integer($reader.integer(), path, 'id', _messages);
        case 1:
          if ($reader.startList()) {
            List<String> o0 = <String>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = state.string($reader.string(), path, 0, _messages);
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as String);
            }
            tags = o0;
          } else {
            tags = null;
          }
        case 2:
          if ($reader.startList()) {
            List<String?> o0 = <String?>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = state.string($reader.string(), path, 0, _messages);
              o0.add(x0 is Undefined ? null : x0 as String?);
            }
            notes = o0;
          } else {
            notes = null;
          }
        case 3:
          if ($reader.startList()) {
            List<int> o0 = <int>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = state.integer($reader.integer(), path, 0, _messages);
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as int);
            }
            numbers = o0;
          } else {
            numbers = null;
          }
        case 4:
          if ($reader.startList()) {
            List<bool> o0 = <bool>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = state.boolean($reader.boolean(), path, 0, _messages);
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as bool);
            }
            flags = o0;
          } else {
            flags = null;
          }
        case 5:
          main = $reader.startObject()
              ? $reader.object($ProductViewDto, state)
              : null;
        case 6:
          if ($reader.startList()) {
            List<ProductView> o0 = <ProductView>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = $reader.startObject()
                  ? $reader.object($ProductViewDto, state)
                  : null;
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as ProductView);
            }
            products = o0;
          } else {
            products = null;
          }
        case 7:
          odd = state.string(
            $reader.string(),
            path,
            'a "key" é \\ \$x',
            _messages,
          );
        case 8:
          active = state.boolean($reader.boolean(), path, 'active', _messages);
        default:
          $reader.skip();
      }
    }
    if (id == null || id is Undefined) $reader.giveUp();
    if (tags == null || tags is Undefined || state.emptyList(tags))
      $reader.giveUp();
    if (notes == null || notes is Undefined || state.emptyList(notes))
      $reader.giveUp();
    if (numbers == null || numbers is Undefined || state.emptyList(numbers))
      $reader.giveUp();
    if (flags == null || flags is Undefined || state.emptyList(flags))
      $reader.giveUp();
    if (main == null || main is Undefined) $reader.giveUp();
    if (products == null || products is Undefined || state.emptyList(products))
      $reader.giveUp();
    if (odd == null || odd is Undefined) $reader.giveUp();
    if (active == null || active is Undefined) $reader.giveUp();
    $reader.end();
    return RunsView(
      id: id as int,
      tags: tags as List<String>,
      notes: notes as List<String?>,
      numbers: numbers as List<int>,
      flags: flags as List<bool>,
      main: main as ProductView,
      products: products as List<ProductView>,
      odd: odd as String,
      active: active as bool,
    );
  }

  @override
  RunsView fromMap(Map<String, dynamic> map) {
    return RunsView(
      id: (map['id'] as num).toInt(),
      tags: <String>[
        for (Object? x0 in map['tags'] as List<dynamic>) x0 as String,
      ],
      notes: <String?>[
        for (Object? x0 in map['notes'] as List<dynamic>)
          x0 == null ? null : (x0 as String),
      ],
      numbers: <int>[
        for (Object? x0 in map['numbers'] as List<dynamic>) (x0 as num).toInt(),
      ],
      flags: <bool>[
        for (Object? x0 in map['flags'] as List<dynamic>) x0 as bool,
      ],
      main: $ProductViewDto.fromMap(map['main'] as Map<String, dynamic>),
      products: <ProductView>[
        for (Object? x0 in map['products'] as List<dynamic>)
          $ProductViewDto.fromMap(x0 as Map<String, dynamic>),
      ],
      odd: map['a "key" é \\ \$x'] as String,
      active: map['active'] as bool,
    );
  }

  @override
  Map<String, dynamic> toMap(RunsView dto) {
    return <String, dynamic>{
      'id': dto.id,
      'tags': dto.tags,
      'notes': dto.notes,
      'numbers': dto.numbers,
      'flags': dto.flags,
      'main': $ProductViewDto.toMap(dto.main),
      'products': <dynamic>[
        for (ProductView x0 in dto.products) $ProductViewDto.toMap(x0),
      ],
      'a "key" é \\ \$x': dto.odd,
      'active': dto.active,
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeRunsView(object as RunsView, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'RunsView',
      'properties': <String, dynamic>{
        'id': <String, dynamic>{'type': 'integer'},
        'tags': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'type': 'string'},
        },
        'notes': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{
            'type': <dynamic>['string', 'null'],
          },
        },
        'numbers': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'type': 'integer'},
        },
        'flags': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'type': 'boolean'},
        },
        'main': <String, dynamic>{'\$ref': '#/\$defs/ProductView'},
        'products': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'\$ref': '#/\$defs/ProductView'},
        },
        'a "key" é \\ \$x': <String, dynamic>{'type': 'string'},
        'active': <String, dynamic>{'type': 'boolean'},
      },
      'required': <dynamic>[
        'id',
        'tags',
        'notes',
        'numbers',
        'flags',
        'main',
        'products',
        'a "key" é \\ \$x',
        'active',
      ],
      '\$defs': <String, dynamic>{
        'ProductView': <String, dynamic>{
          'type': 'object',
          'title': 'ProductView',
          'properties': <String, dynamic>{
            'id': <String, dynamic>{'type': 'integer'},
            'product_name': <String, dynamic>{'type': 'string'},
            'price': <String, dynamic>{'type': 'number'},
            'in_stock': <String, dynamic>{'type': 'boolean'},
            'sold_at': <String, dynamic>{
              'type': <dynamic>['string', 'null'],
              'format': 'date-time',
            },
          },
          'required': <dynamic>['id', 'product_name', 'price', 'in_stock'],
        },
      },
    };
  }
}

/// Writes the JSON of [RunsView], as `toMap()` gives it.
void $writeRunsView(RunsView dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a226469227b);
    at += 6;
    at = writer.putInt(at, dto.id);
    writer.word(at, 0x3a2273676174222c);
    writer.word(at + 8, 0x5b);
    at += 9;
    {
      List<String> tags = dto.tags;
      for (int i = 0; i < tags.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.word(at, 0x22);
        at += 1;
        at = writer.putText(at, tags[i]);
        writer.word(at, 0x22);
        at += 1;
      }
    }
    writer.room(at);
    writer.word(at, 0x7365746f6e222c5d);
    writer.word(at + 8, 0x5b3a22);
    at += 11;
    {
      List<String?> notes = dto.notes;
      for (int i = 0; i < notes.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.end(at);
        writer.string(notes[i]);
        at = writer.begin();
      }
    }
    writer.room(at);
    writer.word(at, 0x65626d756e222c5d);
    writer.word(at + 8, 0x5b3a227372);
    at += 13;
    {
      List<int> numbers = dto.numbers;
      for (int i = 0; i < numbers.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        at = writer.putInt(at, numbers[i]);
      }
    }
    writer.room(at);
    writer.word(at, 0x7367616c66222c5d);
    writer.word(at + 8, 0x5b3a22);
    at += 11;
    {
      List<bool> flags = dto.flags;
      for (int i = 0; i < flags.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        {
          bool $v = flags[i];
          writer.word(at, $v ? 0x65757274 : 0x65736c6166);
          at += $v ? 4 : 5;
        }
      }
    }
    writer.room(at);
    writer.word(at, 0x226e69616d222c5d);
    writer.word(at + 8, 0x3a);
    at += 9;
    writer.end(at);
    $writeProductView(dto.main, writer);
    at = writer.begin();
    writer.word(at, 0x6375646f7270222c);
    writer.word(at + 8, 0x5b3a227374);
    at += 13;
    {
      List<ProductView> products = dto.products;
      for (int i = 0; i < products.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.end(at);
        $writeProductView(products[i], writer);
        at = writer.begin();
      }
    }
    writer.room(at);
    writer.word(at, 0x6b225c2061222c5d);
    writer.word(at + 8, 0x20a9c320225c7965);
    writer.word(at + 16, 0x223a227824205c5c);
    at += 24;
    at = writer.putText(at, dto.odd);
    writer.word(at, 0x7669746361222c22);
    writer.word(at + 8, 0x3a2265);
    at += 11;
    {
      bool $v = dto.active;
      writer.word(at, $v ? 0x65757274 : 0x65736c6166);
      at += $v ? 4 : 5;
    }
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$RunsViewDto._idKey);
  writer.integer(dto.id);
  writer.run(_$RunsViewDto._tagsKey);
  {
    List<String> tags = dto.tags;
    for (int i = 0; i < tags.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      writer.string(tags[i]);
    }
  }
  writer.run(_$RunsViewDto._notesKey);
  {
    List<String?> notes = dto.notes;
    for (int i = 0; i < notes.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      writer.string(notes[i]);
    }
  }
  writer.run(_$RunsViewDto._numbersKey);
  {
    List<int> numbers = dto.numbers;
    for (int i = 0; i < numbers.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      writer.integer(numbers[i]);
    }
  }
  writer.run(_$RunsViewDto._flagsKey);
  {
    List<bool> flags = dto.flags;
    for (int i = 0; i < flags.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      writer.boolean(flags[i]);
    }
  }
  writer.run(_$RunsViewDto._mainKey);
  $writeProductView(dto.main, writer);
  writer.run(_$RunsViewDto._productsKey);
  {
    List<ProductView> products = dto.products;
    for (int i = 0; i < products.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      $writeProductView(products[i], writer);
    }
  }
  writer.run(_$RunsViewDto._oddKey);
  writer.string(dto.odd);
  writer.run(_$RunsViewDto._activeKey);
  writer.boolean(dto.active);
  writer.run(_$RunsViewDto._end);
}

/// The checks, the converter and the JSON Schema of [Xray].
const DtoSchema<Xray> $XrayDto = _$XrayDto();

class _$XrayDto extends DtoSchema<Xray>
    implements JsonObjectWriter, JsonObjectReader {
  const _$XrayDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>['id']);
  static final JsonRun _idKey = JsonRun('{"id":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => Xray;

  @override
  String get name => 'Xray';

  @override
  bool get usesRequiredWhen => false;

  @override
  Xray? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // id: int
    Object? id = state.integer(state.read(input, 'id'), path, 'id', _messages);
    if (id == null || id is Undefined) state.required(path, 'id', _messages);
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return Xray(id: id as int);
  }

  @override
  Xray? readObject(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? id = undefined;
    for (
      int $at = $reader.firstKey(_jsonKeys);
      $at != JsonKeys.end;
      $at = $reader.nextKey(_jsonKeys, $at)
    ) {
      switch ($at) {
        case 0:
          id = state.integer($reader.integer(), path, 'id', _messages);
        default:
          $reader.skip();
      }
    }
    if (id == null || id is Undefined) $reader.giveUp();
    $reader.end();
    return Xray(id: id as int);
  }

  @override
  Xray fromMap(Map<String, dynamic> map) {
    return Xray(id: (map['id'] as num).toInt());
  }

  @override
  Map<String, dynamic> toMap(Xray dto) {
    return <String, dynamic>{'id': dto.id};
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeXray(object as Xray, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'Xray',
      'properties': <String, dynamic>{
        'id': <String, dynamic>{'type': 'integer'},
      },
      'required': <dynamic>['id'],
    };
  }
}

/// Writes the JSON of [Xray], as `toMap()` gives it.
void $writeXray(Xray dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a226469227b);
    at += 6;
    at = writer.putInt(at, dto.id);
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$XrayDto._idKey);
  writer.integer(dto.id);
  writer.run(_$XrayDto._end);
}

/// The checks, the converter and the JSON Schema of [NullableView].
const DtoSchema<NullableView> $NullableViewDto = _$NullableViewDto();

class _$NullableViewDto extends DtoSchema<NullableView>
    implements JsonObjectWriter, JsonObjectReader {
  const _$NullableViewDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'num',
    'days',
    'roles',
    'owns',
    'xray',
    'items',
  ]);
  static final JsonRun _numKey = JsonRun('{"num":');
  static final JsonRun _daysKey = JsonRun(',"days":');
  static final JsonRun _rolesKey = JsonRun(',"roles":');
  static final JsonRun _ownsKey = JsonRun(',"owns":');
  static final JsonRun _xrayKey = JsonRun(',"xray":');
  static final JsonRun _itemsKey = JsonRun(',"items":[');
  static final JsonRun _end = JsonRun(']}');

  @override
  Type get type => NullableView;

  @override
  String get name => 'NullableView';

  @override
  bool get usesRequiredWhen => false;

  @override
  NullableView? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // num: int
    Object? numValue = state.integer(
      state.read(input, 'num'),
      path,
      'num',
      _messages,
    );
    if (numValue == null || numValue is Undefined)
      state.required(path, 'num', _messages);
    // days: List<DateTime>?
    Object? days = state.list(
      state.read(input, 'days'),
      path,
      'days',
      _messages,
    );
    if (days is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'days'];
      List<DateTime> o0 = <DateTime>[];
      for (int i0 = 0; i0 < days.length; i0++) {
        Object? x0 = state.date(days[i0], q0, i0, _messages);
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as DateTime);
        }
      }
      days = state.issues.length != b0 ? invalid : o0;
    }
    // roles: List<Role>?
    Object? roles = state.list(
      state.read(input, 'roles'),
      path,
      'roles',
      _messages,
    );
    if (roles is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'roles'];
      List<Role> o0 = <Role>[];
      for (int i0 = 0; i0 < roles.length; i0++) {
        Object? x0 = state.enumName(
          roles[i0],
          q0,
          i0,
          _messages,
          const <String>['admin', 'user'],
        );
        if (x0 is String) {
          x0 = switch (x0) {
            'admin' => Role.admin,
            _ => Role.user,
          };
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as Role);
        }
      }
      roles = state.issues.length != b0 ? invalid : o0;
    }
    // owns: List<OwnJson>?
    Object? owns = state.list(
      state.read(input, 'owns'),
      path,
      'owns',
      _messages,
    );
    if (owns is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'owns'];
      List<OwnJson> o0 = <OwnJson>[];
      for (int i0 = 0; i0 < owns.length; i0++) {
        Object? x0 = state.object(owns[i0], q0, i0, _messages);
        if (x0 is Map) {
          x0 = $OwnJsonDto.convert(x0, state, <Object>[...q0, i0]) ?? invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as OwnJson);
        }
      }
      owns = state.issues.length != b0 ? invalid : o0;
    }
    // xray: Xray
    Object? xray = state.object(
      state.read(input, 'xray'),
      path,
      'xray',
      _messages,
    );
    if (xray is Map) {
      xray =
          $XrayDto.convert(xray, state, <Object>[...path, 'xray']) ?? invalid;
    }
    if (xray == null || xray is Undefined)
      state.required(path, 'xray', _messages);
    // items: List<Xray>
    Object? items = state.list(
      state.read(input, 'items'),
      path,
      'items',
      _messages,
    );
    if (items is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'items'];
      List<Xray> o0 = <Xray>[];
      for (int i0 = 0; i0 < items.length; i0++) {
        Object? x0 = state.object(items[i0], q0, i0, _messages);
        if (x0 is Map) {
          x0 = $XrayDto.convert(x0, state, <Object>[...q0, i0]) ?? invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as Xray);
        }
      }
      items = state.issues.length != b0 ? invalid : o0;
    }
    if (items == null || items is Undefined || state.emptyList(items)) {
      state.required(path, 'items', _messages);
      items = invalid;
    }
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return NullableView(
      num: numValue as int,
      xray: xray as Xray,
      items: items as List<Xray>,
      days: days is Undefined ? null : days as List<DateTime>?,
      roles: roles is Undefined ? null : roles as List<Role>?,
      owns: owns is Undefined ? null : owns as List<OwnJson>?,
    );
  }

  @override
  NullableView? readObject(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? numValue = undefined;
    Object? days = undefined;
    Object? roles = undefined;
    Object? owns = undefined;
    Object? xray = undefined;
    Object? items = undefined;
    for (
      int $at = $reader.firstKey(_jsonKeys);
      $at != JsonKeys.end;
      $at = $reader.nextKey(_jsonKeys, $at)
    ) {
      switch ($at) {
        case 0:
          numValue = state.integer($reader.integer(), path, 'num', _messages);
        case 1:
          if ($reader.startList()) {
            List<DateTime> o0 = <DateTime>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = state.date($reader.string(), path, 0, _messages);
              if (x0 is Invalid) $reader.giveUp();
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as DateTime);
            }
            days = o0;
          } else {
            days = null;
          }
        case 2:
          if ($reader.startList()) {
            List<Role> o0 = <Role>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = state.enumName(
                $reader.string(),
                path,
                0,
                _messages,
                const <String>['admin', 'user'],
              );
              if (x0 is String) {
                x0 = switch (x0) {
                  'admin' => Role.admin,
                  _ => Role.user,
                };
              }
              if (x0 is Invalid) $reader.giveUp();
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as Role);
            }
            roles = o0;
          } else {
            roles = null;
          }
        case 3:
          if ($reader.startList()) {
            List<OwnJson> o0 = <OwnJson>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = $reader.startObject()
                  ? $reader.object($OwnJsonDto, state)
                  : null;
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as OwnJson);
            }
            owns = o0;
          } else {
            owns = null;
          }
        case 4:
          xray = $reader.startObject() ? $reader.object($XrayDto, state) : null;
        case 5:
          if ($reader.startList()) {
            List<Xray> o0 = <Xray>[];
            for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
              Object? x0;
              x0 = $reader.startObject()
                  ? $reader.object($XrayDto, state)
                  : null;
              if (x0 == null || x0 is Undefined) $reader.giveUp();
              o0.add(x0 as Xray);
            }
            items = o0;
          } else {
            items = null;
          }
        default:
          $reader.skip();
      }
    }
    if (numValue == null || numValue is Undefined) $reader.giveUp();
    if (xray == null || xray is Undefined) $reader.giveUp();
    if (items == null || items is Undefined || state.emptyList(items))
      $reader.giveUp();
    $reader.end();
    return NullableView(
      num: numValue as int,
      xray: xray as Xray,
      items: items as List<Xray>,
      days: days is Undefined ? null : days as List<DateTime>?,
      roles: roles is Undefined ? null : roles as List<Role>?,
      owns: owns is Undefined ? null : owns as List<OwnJson>?,
    );
  }

  @override
  NullableView fromMap(Map<String, dynamic> map) {
    return NullableView(
      num: (map['num'] as num).toInt(),
      xray: $XrayDto.fromMap(map['xray'] as Map<String, dynamic>),
      items: <Xray>[
        for (Object? x0 in map['items'] as List<dynamic>)
          $XrayDto.fromMap(x0 as Map<String, dynamic>),
      ],
      days: map['days'] == null
          ? null
          : (<DateTime>[
              for (Object? x0 in map['days'] as List<dynamic>)
                DateTime.parse(x0 as String).toUtc(),
            ]),
      roles: map['roles'] == null
          ? null
          : (<Role>[
              for (Object? x0 in map['roles'] as List<dynamic>)
                Role.values.byName(x0 as String),
            ]),
      owns: map['owns'] == null
          ? null
          : (<OwnJson>[
              for (Object? x0 in map['owns'] as List<dynamic>)
                $OwnJsonDto.fromMap(x0 as Map<String, dynamic>),
            ]),
    );
  }

  @override
  Map<String, dynamic> toMap(NullableView dto) {
    List<DateTime>? days = dto.days;
    List<Role>? roles = dto.roles;
    List<OwnJson>? owns = dto.owns;
    return <String, dynamic>{
      'num': dto.num,
      'days': days == null
          ? null
          : <dynamic>[for (DateTime x0 in days) x0.toIso8601String()],
      'roles': roles == null ? null : <dynamic>[for (Role x0 in roles) x0.name],
      'owns': owns == null
          ? null
          : <dynamic>[for (OwnJson x0 in owns) $OwnJsonDto.toMap(x0)],
      'xray': $XrayDto.toMap(dto.xray),
      'items': <dynamic>[for (Xray x0 in dto.items) $XrayDto.toMap(x0)],
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeNullableView(object as NullableView, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'NullableView',
      'properties': <String, dynamic>{
        'num': <String, dynamic>{'type': 'integer'},
        'days': <String, dynamic>{
          'type': <dynamic>['array', 'null'],
          'items': <String, dynamic>{'type': 'string', 'format': 'date-time'},
        },
        'roles': <String, dynamic>{
          'type': <dynamic>['array', 'null'],
          'items': <String, dynamic>{
            'type': 'string',
            'enum': <dynamic>['admin', 'user'],
          },
        },
        'owns': <String, dynamic>{
          'type': <dynamic>['array', 'null'],
          'items': <String, dynamic>{'\$ref': '#/\$defs/OwnJson'},
        },
        'xray': <String, dynamic>{'\$ref': '#/\$defs/Xray'},
        'items': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'\$ref': '#/\$defs/Xray'},
        },
      },
      'required': <dynamic>['num', 'xray', 'items'],
      '\$defs': <String, dynamic>{
        'OwnJson': <String, dynamic>{
          'type': 'object',
          'title': 'OwnJson',
          'properties': <String, dynamic>{
            'id': <String, dynamic>{'type': 'integer'},
          },
          'required': <dynamic>['id'],
        },
        'Xray': <String, dynamic>{
          'type': 'object',
          'title': 'Xray',
          'properties': <String, dynamic>{
            'id': <String, dynamic>{'type': 'integer'},
          },
          'required': <dynamic>['id'],
        },
      },
    };
  }
}

/// Writes the JSON of [NullableView], as `toMap()` gives it.
void $writeNullableView(NullableView dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a226d756e227b);
    at += 7;
    at = writer.putInt(at, dto.num);
    writer.word(at, 0x3a2273796164222c);
    at += 8;
    writer.end(at);
    {
      List<DateTime>? days = dto.days;
      writer.value(
        days == null
            ? null
            : <dynamic>[for (DateTime x0 in days) x0.toIso8601String()],
      );
    }
    at = writer.begin();
    writer.word(at, 0x2273656c6f72222c);
    writer.word(at + 8, 0x3a);
    at += 9;
    writer.end(at);
    {
      List<Role>? roles = dto.roles;
      writer.value(
        roles == null ? null : <dynamic>[for (Role x0 in roles) x0.name],
      );
    }
    at = writer.begin();
    writer.word(at, 0x3a22736e776f222c);
    at += 8;
    writer.end(at);
    {
      List<OwnJson>? owns = dto.owns;
      writer.value(
        owns == null
            ? null
            : <dynamic>[for (OwnJson x0 in owns) $OwnJsonDto.toMap(x0)],
      );
    }
    at = writer.begin();
    writer.word(at, 0x3a2279617278222c);
    at += 8;
    writer.end(at);
    $writeXray(dto.xray, writer);
    at = writer.begin();
    writer.word(at, 0x22736d657469222c);
    writer.word(at + 8, 0x5b3a);
    at += 10;
    {
      List<Xray> items = dto.items;
      for (int i = 0; i < items.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.end(at);
        $writeXray(items[i], writer);
        at = writer.begin();
      }
    }
    writer.room(at);
    writer.word(at, 0x7d5d);
    at += 2;
    writer.end(at);
    return;
  }
  writer.run(_$NullableViewDto._numKey);
  writer.integer(dto.num);
  writer.run(_$NullableViewDto._daysKey);
  {
    List<DateTime>? days = dto.days;
    writer.value(
      days == null
          ? null
          : <dynamic>[for (DateTime x0 in days) x0.toIso8601String()],
    );
  }
  writer.run(_$NullableViewDto._rolesKey);
  {
    List<Role>? roles = dto.roles;
    writer.value(
      roles == null ? null : <dynamic>[for (Role x0 in roles) x0.name],
    );
  }
  writer.run(_$NullableViewDto._ownsKey);
  {
    List<OwnJson>? owns = dto.owns;
    writer.value(
      owns == null
          ? null
          : <dynamic>[for (OwnJson x0 in owns) $OwnJsonDto.toMap(x0)],
    );
  }
  writer.run(_$NullableViewDto._xrayKey);
  $writeXray(dto.xray, writer);
  writer.run(_$NullableViewDto._itemsKey);
  {
    List<Xray> items = dto.items;
    for (int i = 0; i < items.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      $writeXray(items[i], writer);
    }
  }
  writer.run(_$NullableViewDto._end);
}
