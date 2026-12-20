// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'nested.dto.dart';

// **************************************************************************
// DoxDtoGenerator
// **************************************************************************

// ignore_for_file: type=lint

/// The checks, the converter and the JSON Schema of [Address].
const DtoSchema<Address> $AddressDto = _$AddressDto();

class _$AddressDto extends DtoSchema<Address>
    implements JsonObjectWriter, JsonObjectReader {
  const _$AddressDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'city',
    'post_code',
  ]);
  static final JsonRun _cityKey = JsonRun('{"city":');
  static final JsonRun _postCodeKey = JsonRun(',"post_code":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => Address;

  @override
  String get name => 'Address';

  @override
  bool get hasChecks => true;

  @override
  bool get usesRequiredWhen => false;

  @override
  Address? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // city: String
    Object? city = state.string(
      state.read(input, 'city'),
      path,
      'city',
      _messages,
    );
    if (city == null || city is Undefined)
      state.required(path, 'city', _messages);
    // postCode: String
    Object? postCode = state.string(
      state.read(input, 'post_code'),
      path,
      'post_code',
      _messages,
    );
    if (postCode == null || postCode is Undefined)
      state.required(path, 'post_code', _messages);
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (postCode is String) {
      if (!(postCode.runes.length == 5)) {
        state.fail(
          path,
          'post_code',
          IssueCodes.length,
          DefaultMessages.length,
          postCode,
          params: const <String, Object?>{'length': 5},
          messages: _messages,
        );
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return Address(city: city as String, postCode: postCode as String);
  }

  @override
  Address? readObject(JsonBodyReader $reader, DtoState state) {
    String? city;
    String? postCode;
    int $p = $reader.here;
    int $last = 0;
    inOrder:
    {
      if ($reader.wordAt($p) == 0x203a227974696322) {
        $p += 8;
      } else if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a227974696322) {
        $p += 7;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
        city = $reader.textAt($p + 1);
        $p = $reader.to;
      } else {
        $reader.here = $p;
        city = _read0($reader, state);
        $p = $reader.here;
      }
      $last = 1;
      if ($reader.wordAt($p) == 0x635f74736f70222c &&
          $reader.wordAt($p + 5) == 0x3a2265646f635f74) {
        $p += 13;
      } else if ($reader.wordAt($p) == 0x5f74736f7022202c &&
          $reader.wordAt($p + 7) == 0x203a2265646f635f) {
        $p += 15;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
        postCode = $reader.textAt($p + 1);
        $p = $reader.to;
      } else {
        $reader.here = $p;
        postCode = _read1($reader, state);
        $p = $reader.here;
      }
      $last = 2;
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make($reader, state, city, postCode);
    }
    return _readRest($reader, state, $last, $p, city, postCode);
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static Address? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    String? city,
    String? postCode,
  ) {
    _$AddressDraft $o = _$AddressDraft()
      ..city = city
      ..postCode = postCode;
    JsonKeys $keys = _jsonKeys;
    $p = $last == 0 ? $reader.firstAt($p) : $reader.nextAt($p);
    loop:
    while ($p != 0) {
      switch ($keys.after($last)) {
        case 0:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a227974696322) {
            int $at = $reader.spaceAt($p + 7);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.city = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 1;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 1:
          if ($reader.wordAt($p) == 0x6f635f74736f7022 &&
              $reader.wordAt($p + 4) == 0x3a2265646f635f74) {
            int $at = $reader.spaceAt($p + 12);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.postCode = $reader.textAt($at + 1);
              $p = $reader.to;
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
          $o.city = _read0($reader, state);
        case 1:
          $o.postCode = _read1($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make($reader, state, $o.city, $o.postCode);
  }

  static String _read0(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? city;
    city = state.string($reader.string(), path, 'city', _messages);
    if (city == null || city is Undefined) $reader.giveUp();

    return city as String;
  }

  static String _read1(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? postCode;
    postCode = state.string($reader.string(), path, 'post_code', _messages);
    if (postCode == null || postCode is Undefined) $reader.giveUp();

    return postCode as String;
  }

  @pragma('vm:prefer-inline')
  static Address? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? city,
    Object? postCode,
  ) {
    const List<Object> path = <Object>[];
    if (city == null) $reader.giveUp();
    if (postCode == null) $reader.giveUp();
    $reader.end();
    int issuesBefore = state.issues.length;
    if (postCode is String) {
      if (!(postCode.runes.length == 5)) {
        state.fail(
          path,
          'post_code',
          IssueCodes.length,
          DefaultMessages.length,
          postCode,
          params: const <String, Object?>{'length': 5},
          messages: _messages,
        );
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return Address(city: city as String, postCode: postCode as String);
  }

  @override
  void crossCheck(Address dto, DtoState state, List<Object> path) {
    dto.validate(DtoErrors(state, path));
  }

  @override
  Address fromMap(Map<String, dynamic> map) {
    return Address(
      city: map['city'] as String,
      postCode: map['post_code'] as String,
    );
  }

  @override
  Map<String, dynamic> toMap(Address dto) {
    return <String, dynamic>{'city': dto.city, 'post_code': dto.postCode};
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeAddress(object as Address, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'Address',
      'properties': <String, dynamic>{
        'city': <String, dynamic>{'type': 'string'},
        'post_code': <String, dynamic>{
          'type': 'string',
          'minLength': 5,
          'maxLength': 5,
        },
      },
      'required': <dynamic>['city', 'post_code'],
    };
  }
}

/// Writes the JSON of [Address], as `toMap()` gives it.
void $writeAddress(Address dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a2279746963227b);
    writer.word(at + 8, 0x22);
    at += 9;
    at = writer.putText(at, dto.city);
    writer.word(at, 0x5f74736f70222c22);
    writer.word(at + 8, 0x223a2265646f63);
    at += 15;
    at = writer.putText(at, dto.postCode);
    writer.word(at, 0x7d22);
    at += 2;
    writer.end(at);
    return;
  }
  writer.run(_$AddressDto._cityKey);
  writer.string(dto.city);
  writer.run(_$AddressDto._postCodeKey);
  writer.string(dto.postCode);
  writer.run(_$AddressDto._end);
}

/// The values of a [Address] while its JSON is read.
final class _$AddressDraft {
  String? city;
  String? postCode;
}

/// The checks, the converter and the JSON Schema of [OrderItem].
const DtoSchema<OrderItem> $OrderItemDto = _$OrderItemDto();

class _$OrderItemDto extends DtoSchema<OrderItem>
    implements JsonObjectWriter, JsonObjectReader {
  const _$OrderItemDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'name',
    'quantity',
  ]);
  static final JsonRun _nameKey = JsonRun('{"name":');
  static final JsonRun _quantityKey = JsonRun(',"quantity":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => OrderItem;

  @override
  String get name => 'OrderItem';

  @override
  bool get usesRequiredWhen => false;

  @override
  OrderItem? convert(Object? input, DtoState state, List<Object> path) {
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
    // quantity: int
    Object? quantity = state.integer(
      state.read(input, 'quantity'),
      path,
      'quantity',
      _messages,
    );
    if (quantity == null || quantity is Undefined)
      state.required(path, 'quantity', _messages);
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (quantity is int) {
      if (!(quantity > 0)) {
        state.fail(
          path,
          'quantity',
          IssueCodes.greaterThan,
          DefaultMessages.greaterThan,
          quantity,
          params: const <String, Object?>{'min': 0},
          messages: _messages,
        );
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return OrderItem(name: name as String, quantity: quantity as int);
  }

  @override
  OrderItem? readObject(JsonBodyReader $reader, DtoState state) {
    String? name;
    int? quantity;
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
      if ($reader.wordAt($p) == 0x69746e617571222c &&
          $reader.wordAt($p + 4) == 0x3a22797469746e61) {
        $p += 12;
      } else if ($reader.wordAt($p) == 0x746e61757122202c &&
          $reader.wordAt($p + 6) == 0x203a22797469746e) {
        $p += 14;
      } else {
        break inOrder;
      }
      {
        int $value = $reader.integerAt($p);
        if ($reader.to != 0) {
          quantity = $value;
          $p = $reader.to;
        } else {
          $reader.here = $p;
          quantity = _read1($reader, state);
          $p = $reader.here;
        }
      }
      $last = 2;
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make($reader, state, name, quantity);
    }
    return _readRest($reader, state, $last, $p, name, quantity);
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static OrderItem? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    String? name,
    int? quantity,
  ) {
    _$OrderItemDraft $o = _$OrderItemDraft()
      ..name = name
      ..quantity = quantity;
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
          if ($reader.wordAt($p) == 0x7469746e61757122 &&
              $reader.wordAt($p + 3) == 0x3a22797469746e61) {
            int $at = $reader.spaceAt($p + 11);
            {
              int $value = $reader.integerAt($at);
              if ($reader.to != 0) {
                $o.quantity = $value;
                $p = $reader.to;
                $last = 2;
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
          $o.name = _read0($reader, state);
        case 1:
          $o.quantity = _read1($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make($reader, state, $o.name, $o.quantity);
  }

  static String _read0(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? name;
    name = state.string($reader.string(), path, 'name', _messages);
    if (name == null || name is Undefined) $reader.giveUp();

    return name as String;
  }

  static int _read1(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? quantity;
    quantity = state.integer($reader.integer(), path, 'quantity', _messages);
    if (quantity == null || quantity is Undefined) $reader.giveUp();

    return quantity as int;
  }

  @pragma('vm:prefer-inline')
  static OrderItem? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? name,
    Object? quantity,
  ) {
    const List<Object> path = <Object>[];
    if (name == null) $reader.giveUp();
    if (quantity == null) $reader.giveUp();
    $reader.end();
    int issuesBefore = state.issues.length;
    if (quantity is int) {
      if (!(quantity > 0)) {
        state.fail(
          path,
          'quantity',
          IssueCodes.greaterThan,
          DefaultMessages.greaterThan,
          quantity,
          params: const <String, Object?>{'min': 0},
          messages: _messages,
        );
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return OrderItem(name: name as String, quantity: quantity as int);
  }

  @override
  OrderItem fromMap(Map<String, dynamic> map) {
    return OrderItem(
      name: map['name'] as String,
      quantity: (map['quantity'] as num).toInt(),
    );
  }

  @override
  Map<String, dynamic> toMap(OrderItem dto) {
    return <String, dynamic>{'name': dto.name, 'quantity': dto.quantity};
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeOrderItem(object as OrderItem, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'OrderItem',
      'properties': <String, dynamic>{
        'name': <String, dynamic>{'type': 'string'},
        'quantity': <String, dynamic>{'type': 'integer', 'exclusiveMinimum': 0},
      },
      'required': <dynamic>['name', 'quantity'],
    };
  }
}

/// Writes the JSON of [OrderItem], as `toMap()` gives it.
void $writeOrderItem(OrderItem dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a22656d616e227b);
    writer.word(at + 8, 0x22);
    at += 9;
    at = writer.putText(at, dto.name);
    writer.word(at, 0x746e617571222c22);
    writer.word(at + 8, 0x3a22797469);
    at += 13;
    at = writer.putInt(at, dto.quantity);
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$OrderItemDto._nameKey);
  writer.string(dto.name);
  writer.run(_$OrderItemDto._quantityKey);
  writer.integer(dto.quantity);
  writer.run(_$OrderItemDto._end);
}

/// The values of a [OrderItem] while its JSON is read.
final class _$OrderItemDraft {
  String? name;
  int? quantity;
}

/// The checks, the converter and the JSON Schema of [CreateOrder].
const DtoSchema<CreateOrder> $CreateOrderDto = _$CreateOrderDto();

class _$CreateOrderDto extends DtoSchema<CreateOrder>
    implements JsonObjectWriter, JsonObjectReader {
  const _$CreateOrderDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'address',
    'items',
    'billing',
  ]);
  static final JsonRun _addressKey = JsonRun('{"address":');
  static final JsonRun _itemsKey = JsonRun(',"items":[');
  static final JsonRun _billingKey = JsonRun('],"billing":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => CreateOrder;

  @override
  String get name => 'CreateOrder';

  @override
  bool get hasChecks => true;

  @override
  bool get usesRequiredWhen => false;

  @override
  CreateOrder? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // address: Address
    Object? address = state.object(
      state.read(input, 'address'),
      path,
      'address',
      _messages,
    );
    if (address is Map) {
      address =
          $AddressDto.convert(address, state, <Object>[...path, 'address']) ??
          invalid;
    }
    if (address == null || address is Undefined)
      state.required(path, 'address', _messages);
    // items: List<OrderItem>
    Object? items = state.list(
      state.read(input, 'items'),
      path,
      'items',
      _messages,
    );
    if (items is List) {
      int b0 = state.issues.length;
      List<Object> q0 = <Object>[...path, 'items'];
      List<OrderItem> o0 = <OrderItem>[];
      for (int i0 = 0; i0 < items.length; i0++) {
        Object? x0 = state.object(items[i0], q0, i0, _messages);
        if (x0 is Map) {
          x0 = $OrderItemDto.convert(x0, state, <Object>[...q0, i0]) ?? invalid;
        }
        if (x0 == null || x0 is Undefined) {
          state.required(q0, i0, _messages);
        } else if (x0 is! Invalid) {
          o0.add(x0 as OrderItem);
        }
      }
      items = state.issues.length != b0 ? invalid : o0;
    }
    if (items == null || items is Undefined || state.emptyList(items)) {
      state.required(path, 'items', _messages);
      items = invalid;
    }
    // billing: Address?
    Object? billing = state.object(
      state.read(input, 'billing'),
      path,
      'billing',
      _messages,
    );
    if (billing is Map) {
      billing =
          $AddressDto.convert(billing, state, <Object>[...path, 'billing']) ??
          invalid;
    }
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (items is List<OrderItem>) {
      if (!(items.length >= 1)) {
        state.fail(
          path,
          'items',
          IssueCodes.minItems,
          DefaultMessages.minItems,
          items,
          params: const <String, Object?>{'min': 1},
          messages: _messages,
        );
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return CreateOrder(
      address: address as Address,
      items: items as List<OrderItem>,
      billing: billing is Undefined ? null : billing as Address?,
    );
  }

  @override
  CreateOrder? readObject(JsonBodyReader $reader, DtoState state) {
    Address? address;
    List<OrderItem>? items;
    Object? billing = undefined;
    int $p = $reader.here;
    int $last = 0;
    inOrder:
    {
      if ($reader.wordAt($p) == 0x7373657264646122 &&
          $reader.wordAt($p + 3) == 0x203a227373657264) {
        $p += 11;
      } else if ($reader.wordAt($p) == 0x7373657264646122 &&
          $reader.wordAt($p + 2) == 0x3a22737365726464) {
        $p += 10;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x7b) {
        $reader.enter($p + 1);
        address = $reader.object($AddressDto, state) as Address;
        $p = $reader.here;
      } else {
        $reader.here = $p;
        address = _read0($reader, state);
        $p = $reader.here;
      }
      $last = 1;
      if ($reader.wordAt($p) == 0x22736d657469222c &&
          $reader.wordAt($p + 1) == 0x3a22736d65746922) {
        $p += 9;
      } else if ($reader.wordAt($p) == 0x736d65746922202c &&
          $reader.wordAt($p + 3) == 0x203a22736d657469) {
        $p += 11;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x5b) {
        List<OrderItem> $list = <OrderItem>[];
        $p = $reader.spaceAt($p + 1);
        if ($reader.byteAt($p) != 0x5d) {
          while (true) {
            if ($reader.byteAt($p) != 0x7b) $reader.giveUp();
            $reader.enter($p + 1);
            $list.add($reader.object($OrderItemDto, state) as OrderItem);
            $p = $reader.spaceAt($reader.here);
            if ($reader.byteAt($p) != 0x2c) break;
            $p = $reader.spaceAt($p + 1);
          }
          if ($reader.byteAt($p) != 0x5d) $reader.giveUp();
        }
        $p++;
        items = $list;
      } else {
        $reader.here = $p;
        items = _read1($reader, state);
        $p = $reader.here;
      }
      $last = 2;
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x6e696c6c6962222c &&
            $reader.wordAt($p + 3) == 0x3a22676e696c6c69) {
          $p += 11;
        } else if ($reader.wordAt($p) == 0x696c6c696222202c &&
            $reader.wordAt($p + 5) == 0x203a22676e696c6c) {
          $p += 13;
        }
        if ($p != $key) {
          if ($reader.byteAt($p) == 0x7b) {
            $reader.enter($p + 1);
            billing = $reader.object($AddressDto, state) as Address;
            $p = $reader.here;
          } else {
            $reader.here = $p;
            billing = _read2($reader, state);
            $p = $reader.here;
          }
          $last = 3;
        }
      }
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make($reader, state, address, items, billing);
    }
    return _readRest($reader, state, $last, $p, address, items, billing);
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static CreateOrder? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    Address? address,
    List<OrderItem>? items,
    Object? billing,
  ) {
    _$CreateOrderDraft $o = _$CreateOrderDraft()
      ..address = address
      ..items = items
      ..billing = billing;
    JsonKeys $keys = _jsonKeys;
    $p = $last == 0 ? $reader.firstAt($p) : $reader.nextAt($p);
    loop:
    while ($p != 0) {
      switch ($keys.after($last)) {
        case 0:
          if ($reader.wordAt($p) == 0x7373657264646122 &&
              $reader.wordAt($p + 2) == 0x3a22737365726464) {
            int $at = $reader.spaceAt($p + 10);
            if ($reader.byteAt($at) == 0x7b) {
              $reader.enter($at + 1);
              $o.address = $reader.object($AddressDto, state) as Address;
              $p = $reader.here;
              $last = 1;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 1:
          if ($reader.wordAt($p) == 0x3a22736d65746922) {
            int $at = $reader.spaceAt($p + 8);
            if ($reader.byteAt($at) == 0x5b) {
              List<OrderItem> $list = <OrderItem>[];
              $p = $reader.spaceAt($at + 1);
              if ($reader.byteAt($p) != 0x5d) {
                while (true) {
                  if ($reader.byteAt($p) != 0x7b) $reader.giveUp();
                  $reader.enter($p + 1);
                  $list.add($reader.object($OrderItemDto, state) as OrderItem);
                  $p = $reader.spaceAt($reader.here);
                  if ($reader.byteAt($p) != 0x2c) break;
                  $p = $reader.spaceAt($p + 1);
                }
                if ($reader.byteAt($p) != 0x5d) $reader.giveUp();
              }
              $p++;
              $o.items = $list;
              $last = 2;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 2:
          if ($reader.wordAt($p) == 0x676e696c6c696222 &&
              $reader.wordAt($p + 2) == 0x3a22676e696c6c69) {
            int $at = $reader.spaceAt($p + 10);
            if ($reader.byteAt($at) == 0x7b) {
              $reader.enter($at + 1);
              $o.billing = $reader.object($AddressDto, state) as Address;
              $p = $reader.here;
              $last = 3;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            } else {
              $reader.here = $at;
              $o.billing = _read2($reader, state);
              $p = $reader.here;
              $last = 3;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
      }
      int $key = $reader.otherKey($keys, $last, $p);
      switch ($key) {
        case 0:
          $o.address = _read0($reader, state);
        case 1:
          $o.items = _read1($reader, state);
        case 2:
          $o.billing = _read2($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make($reader, state, $o.address, $o.items, $o.billing);
  }

  static Address _read0(JsonBodyReader $reader, DtoState state) {
    Object? address;
    address = $reader.startObject() ? $reader.object($AddressDto, state) : null;
    if (address == null || address is Undefined) $reader.giveUp();

    return address as Address;
  }

  static List<OrderItem> _read1(JsonBodyReader $reader, DtoState state) {
    Object? items;
    if ($reader.startList()) {
      List<OrderItem> o0 = <OrderItem>[];
      for (bool k0 = $reader.firstItem(); k0; k0 = $reader.nextItem()) {
        Object? x0;
        x0 = $reader.startObject()
            ? $reader.object($OrderItemDto, state)
            : null;
        if (x0 == null || x0 is Undefined) $reader.giveUp();
        o0.add(x0 as OrderItem);
      }
      items = o0;
    } else {
      items = null;
    }
    if (items == null || items is Undefined) $reader.giveUp();

    return items as List<OrderItem>;
  }

  static Object? _read2(JsonBodyReader $reader, DtoState state) {
    Object? billing;
    billing = $reader.startObject() ? $reader.object($AddressDto, state) : null;

    return billing;
  }

  @pragma('vm:prefer-inline')
  static CreateOrder? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? address,
    Object? items,
    Object? billing,
  ) {
    const List<Object> path = <Object>[];
    if (address == null) $reader.giveUp();
    if (items == null || state.emptyList(items)) $reader.giveUp();
    $reader.end();
    int issuesBefore = state.issues.length;
    if (items is List<OrderItem>) {
      if (!(items.length >= 1)) {
        state.fail(
          path,
          'items',
          IssueCodes.minItems,
          DefaultMessages.minItems,
          items,
          params: const <String, Object?>{'min': 1},
          messages: _messages,
        );
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return CreateOrder(
      address: address as Address,
      items: items as List<OrderItem>,
      billing: billing is Undefined ? null : billing as Address?,
    );
  }

  @override
  void crossCheck(CreateOrder dto, DtoState state, List<Object> path) {
    {
      Address value = dto.address;
      $AddressDto.crossCheck(value, state, <Object>[...path, 'address']);
    }
    {
      Address? value = dto.billing;
      if (value != null) {
        $AddressDto.crossCheck(value, state, <Object>[...path, 'billing']);
      }
    }
  }

  @override
  CreateOrder fromMap(Map<String, dynamic> map) {
    return CreateOrder(
      address: $AddressDto.fromMap(map['address'] as Map<String, dynamic>),
      items: <OrderItem>[
        for (Object? x0 in map['items'] as List<dynamic>)
          $OrderItemDto.fromMap(x0 as Map<String, dynamic>),
      ],
      billing: map['billing'] == null
          ? null
          : ($AddressDto.fromMap(map['billing'] as Map<String, dynamic>)),
    );
  }

  @override
  Map<String, dynamic> toMap(CreateOrder dto) {
    Address? billing = dto.billing;
    return <String, dynamic>{
      'address': $AddressDto.toMap(dto.address),
      'items': <dynamic>[
        for (OrderItem x0 in dto.items) $OrderItemDto.toMap(x0),
      ],
      'billing': billing == null ? null : $AddressDto.toMap(billing),
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeCreateOrder(object as CreateOrder, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'CreateOrder',
      'properties': <String, dynamic>{
        'address': <String, dynamic>{'\$ref': '#/\$defs/Address'},
        'items': <String, dynamic>{
          'type': 'array',
          'items': <String, dynamic>{'\$ref': '#/\$defs/OrderItem'},
          'minItems': 1,
        },
        'billing': <String, dynamic>{
          'anyOf': <dynamic>[
            <String, dynamic>{'\$ref': '#/\$defs/Address'},
            <String, dynamic>{'type': 'null'},
          ],
        },
      },
      'required': <dynamic>['address', 'items'],
      '\$defs': <String, dynamic>{
        'Address': <String, dynamic>{
          'type': 'object',
          'title': 'Address',
          'properties': <String, dynamic>{
            'city': <String, dynamic>{'type': 'string'},
            'post_code': <String, dynamic>{
              'type': 'string',
              'minLength': 5,
              'maxLength': 5,
            },
          },
          'required': <dynamic>['city', 'post_code'],
        },
        'OrderItem': <String, dynamic>{
          'type': 'object',
          'title': 'OrderItem',
          'properties': <String, dynamic>{
            'name': <String, dynamic>{'type': 'string'},
            'quantity': <String, dynamic>{
              'type': 'integer',
              'exclusiveMinimum': 0,
            },
          },
          'required': <dynamic>['name', 'quantity'],
        },
      },
    };
  }
}

/// Writes the JSON of [CreateOrder], as `toMap()` gives it.
void $writeCreateOrder(CreateOrder dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x736572646461227b);
    writer.word(at + 8, 0x3a2273);
    at += 11;
    writer.end(at);
    $writeAddress(dto.address, writer);
    at = writer.begin();
    writer.word(at, 0x22736d657469222c);
    writer.word(at + 8, 0x5b3a);
    at += 10;
    {
      List<OrderItem> items = dto.items;
      for (int i = 0; i < items.length; i++) {
        writer.room(at);
        if (i > 0) {
          writer.word(at, 0x2c);
          at += 1;
        }
        writer.end(at);
        $writeOrderItem(items[i], writer);
        at = writer.begin();
      }
    }
    writer.room(at);
    writer.word(at, 0x696c6c6962222c5d);
    writer.word(at + 8, 0x3a22676e);
    at += 12;
    writer.end(at);
    if (dto.billing case final $v?) {
      $writeAddress($v, writer);
    } else {
      writer.value(null);
    }
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$CreateOrderDto._addressKey);
  $writeAddress(dto.address, writer);
  writer.run(_$CreateOrderDto._itemsKey);
  {
    List<OrderItem> items = dto.items;
    for (int i = 0; i < items.length; i++) {
      if (i > 0) writer.run(JsonRun.comma);
      $writeOrderItem(items[i], writer);
    }
  }
  writer.run(_$CreateOrderDto._billingKey);
  if (dto.billing case final $v?) {
    $writeAddress($v, writer);
  } else {
    writer.value(null);
  }
  writer.run(_$CreateOrderDto._end);
}

/// The values of a [CreateOrder] while its JSON is read.
final class _$CreateOrderDraft {
  Address? address;
  List<OrderItem>? items;
  Object? billing = undefined;
}

/// The checks, the converter and the JSON Schema of [SignUp].
const DtoSchema<SignUp> $SignUpDto = _$SignUpDto();

class _$SignUpDto extends DtoSchema<SignUp>
    implements JsonObjectWriter, JsonObjectReader {
  const _$SignUpDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>[
    'password',
    'password_confirmation',
    'starts_at',
    'ends_at',
  ]);
  static final JsonRun _passwordKey = JsonRun('{"password":');
  static final JsonRun _passwordConfirmationKey = JsonRun(
    ',"password_confirmation":',
  );
  static final JsonRun _startsAtKey = JsonRun(',"starts_at":');
  static final JsonRun _endsAtKey = JsonRun(',"ends_at":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => SignUp;

  @override
  String get name => 'SignUp';

  @override
  bool get hasChecks => true;

  @override
  bool get usesRequiredWhen => false;

  @override
  SignUp? convert(Object? input, DtoState state, List<Object> path) {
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
    // passwordConfirmation: String
    Object? passwordConfirmation = state.string(
      state.read(input, 'password_confirmation'),
      path,
      'password_confirmation',
      _messages,
    );
    if (passwordConfirmation == null || passwordConfirmation is Undefined)
      state.required(path, 'password_confirmation', _messages);
    // startsAt: DateTime?
    Object? startsAt = state.date(
      state.read(input, 'starts_at'),
      path,
      'starts_at',
      _messages,
    );
    // endsAt: DateTime?
    Object? endsAt = state.date(
      state.read(input, 'ends_at'),
      path,
      'ends_at',
      _messages,
    );
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (password is String) {
      if (!(password.runes.length >= 8)) {
        state.fail(
          path,
          'password',
          IssueCodes.minLength,
          DefaultMessages.minLength,
          password,
          params: const <String, Object?>{'min': 8},
          messages: _messages,
        );
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return SignUp(
      password: password as String,
      passwordConfirmation: passwordConfirmation as String,
      startsAt: startsAt is Undefined ? null : startsAt as DateTime?,
      endsAt: endsAt is Undefined ? null : endsAt as DateTime?,
    );
  }

  @override
  SignUp? readObject(JsonBodyReader $reader, DtoState state) {
    String? password;
    String? passwordConfirmation;
    Object? startsAt = undefined;
    Object? endsAt = undefined;
    int $p = $reader.here;
    int $last = 0;
    inOrder:
    {
      if ($reader.wordAt($p) == 0x726f777373617022 &&
          $reader.wordAt($p + 4) == 0x203a2264726f7773) {
        $p += 12;
      } else if ($reader.wordAt($p) == 0x726f777373617022 &&
          $reader.wordAt($p + 3) == 0x3a2264726f777373) {
        $p += 11;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
        password = $reader.textAt($p + 1);
        $p = $reader.to;
      } else {
        $reader.here = $p;
        password = _read0($reader, state);
        $p = $reader.here;
      }
      $last = 1;
      if ($reader.wordAt($p) == 0x6f7773736170222c &&
          $reader.wordAt($p + 8) == 0x69666e6f635f6472 &&
          $reader.wordAt($p + 16) == 0x226e6f6974616d72 &&
          $reader.wordAt($p + 17) == 0x3a226e6f6974616d) {
        $p += 25;
      } else if ($reader.wordAt($p) == 0x777373617022202c &&
          $reader.wordAt($p + 8) == 0x666e6f635f64726f &&
          $reader.wordAt($p + 16) == 0x6e6f6974616d7269 &&
          $reader.wordAt($p + 19) == 0x203a226e6f697461) {
        $p += 27;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
        passwordConfirmation = $reader.textAt($p + 1);
        $p = $reader.to;
      } else {
        $reader.here = $p;
        passwordConfirmation = _read1($reader, state);
        $p = $reader.here;
      }
      $last = 2;
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x737472617473222c &&
            $reader.wordAt($p + 5) == 0x3a2274615f737472) {
          $p += 13;
        } else if ($reader.wordAt($p) == 0x747261747322202c &&
            $reader.wordAt($p + 7) == 0x203a2274615f7374) {
          $p += 15;
        }
        if ($p != $key) {
          $reader.here = $p;
          startsAt = _read2($reader, state);
          $p = $reader.here;
          $last = 3;
        }
      }
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x615f73646e65222c &&
            $reader.wordAt($p + 3) == 0x3a2274615f73646e) {
          $p += 11;
        } else if ($reader.wordAt($p) == 0x5f73646e6522202c &&
            $reader.wordAt($p + 5) == 0x203a2274615f7364) {
          $p += 13;
        }
        if ($p != $key) {
          $reader.here = $p;
          endsAt = _read3($reader, state);
          $p = $reader.here;
          $last = 4;
        }
      }
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make(
        $reader,
        state,
        password,
        passwordConfirmation,
        startsAt,
        endsAt,
      );
    }
    return _readRest(
      $reader,
      state,
      $last,
      $p,
      password,
      passwordConfirmation,
      startsAt,
      endsAt,
    );
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static SignUp? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    String? password,
    String? passwordConfirmation,
    Object? startsAt,
    Object? endsAt,
  ) {
    _$SignUpDraft $o = _$SignUpDraft()
      ..password = password
      ..passwordConfirmation = passwordConfirmation
      ..startsAt = startsAt
      ..endsAt = endsAt;
    JsonKeys $keys = _jsonKeys;
    $p = $last == 0 ? $reader.firstAt($p) : $reader.nextAt($p);
    loop:
    while ($p != 0) {
      switch ($keys.after($last)) {
        case 0:
          if ($reader.wordAt($p) == 0x726f777373617022 &&
              $reader.wordAt($p + 3) == 0x3a2264726f777373) {
            int $at = $reader.spaceAt($p + 11);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.password = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 1;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 1:
          if ($reader.wordAt($p) == 0x726f777373617022 &&
              $reader.wordAt($p + 8) == 0x7269666e6f635f64 &&
              $reader.wordAt($p + 16) == 0x3a226e6f6974616d) {
            int $at = $reader.spaceAt($p + 24);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.passwordConfirmation = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 2;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 2:
          if ($reader.wordAt($p) == 0x5f73747261747322 &&
              $reader.wordAt($p + 4) == 0x3a2274615f737472) {
            int $at = $reader.spaceAt($p + 12);
            $reader.here = $at;
            $o.startsAt = _read2($reader, state);
            $p = $reader.here;
            $last = 3;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
        case 3:
          if ($reader.wordAt($p) == 0x74615f73646e6522 &&
              $reader.wordAt($p + 2) == 0x3a2274615f73646e) {
            int $at = $reader.spaceAt($p + 10);
            $reader.here = $at;
            $o.endsAt = _read3($reader, state);
            $p = $reader.here;
            $last = 4;
            $p = $reader.nextAt($p);
            if ($p == 0) break loop;
            continue loop;
          }
      }
      int $key = $reader.otherKey($keys, $last, $p);
      switch ($key) {
        case 0:
          $o.password = _read0($reader, state);
        case 1:
          $o.passwordConfirmation = _read1($reader, state);
        case 2:
          $o.startsAt = _read2($reader, state);
        case 3:
          $o.endsAt = _read3($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make(
      $reader,
      state,
      $o.password,
      $o.passwordConfirmation,
      $o.startsAt,
      $o.endsAt,
    );
  }

  static String _read0(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? password;
    password = state.string($reader.string(), path, 'password', _messages);
    if (password == null || password is Undefined) $reader.giveUp();

    return password as String;
  }

  static String _read1(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? passwordConfirmation;
    passwordConfirmation = state.string(
      $reader.string(),
      path,
      'password_confirmation',
      _messages,
    );
    if (passwordConfirmation == null || passwordConfirmation is Undefined)
      $reader.giveUp();

    return passwordConfirmation as String;
  }

  static Object? _read2(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? startsAt;
    startsAt = state.date($reader.string(), path, 'starts_at', _messages);
    if (startsAt is Invalid) $reader.giveUp();

    return startsAt;
  }

  static Object? _read3(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? endsAt;
    endsAt = state.date($reader.string(), path, 'ends_at', _messages);
    if (endsAt is Invalid) $reader.giveUp();

    return endsAt;
  }

  @pragma('vm:prefer-inline')
  static SignUp? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? password,
    Object? passwordConfirmation,
    Object? startsAt,
    Object? endsAt,
  ) {
    const List<Object> path = <Object>[];
    if (password == null) $reader.giveUp();
    if (passwordConfirmation == null) $reader.giveUp();
    $reader.end();
    int issuesBefore = state.issues.length;
    if (password is String) {
      if (!(password.runes.length >= 8)) {
        state.fail(
          path,
          'password',
          IssueCodes.minLength,
          DefaultMessages.minLength,
          password,
          params: const <String, Object?>{'min': 8},
          messages: _messages,
        );
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return SignUp(
      password: password as String,
      passwordConfirmation: passwordConfirmation as String,
      startsAt: startsAt is Undefined ? null : startsAt as DateTime?,
      endsAt: endsAt is Undefined ? null : endsAt as DateTime?,
    );
  }

  @override
  void crossCheck(SignUp dto, DtoState state, List<Object> path) {
    dto.validate(DtoErrors(state, path));
  }

  @override
  SignUp fromMap(Map<String, dynamic> map) {
    return SignUp(
      password: map['password'] as String,
      passwordConfirmation: map['password_confirmation'] as String,
      startsAt: map['starts_at'] == null
          ? null
          : (DateTime.parse(map['starts_at'] as String).toUtc()),
      endsAt: map['ends_at'] == null
          ? null
          : (DateTime.parse(map['ends_at'] as String).toUtc()),
    );
  }

  @override
  Map<String, dynamic> toMap(SignUp dto) {
    DateTime? startsAt = dto.startsAt;
    DateTime? endsAt = dto.endsAt;
    return <String, dynamic>{
      'password': dto.password,
      'password_confirmation': dto.passwordConfirmation,
      'starts_at': startsAt == null ? null : startsAt.toIso8601String(),
      'ends_at': endsAt == null ? null : endsAt.toIso8601String(),
    };
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeSignUp(object as SignUp, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'SignUp',
      'properties': <String, dynamic>{
        'password': <String, dynamic>{'type': 'string', 'minLength': 8},
        'password_confirmation': <String, dynamic>{'type': 'string'},
        'starts_at': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
          'format': 'date-time',
        },
        'ends_at': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
          'format': 'date-time',
        },
      },
      'required': <dynamic>['password', 'password_confirmation'],
    };
  }
}

/// Writes the JSON of [SignUp], as `toMap()` gives it.
void $writeSignUp(SignUp dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x6f7773736170227b);
    writer.word(at + 8, 0x223a226472);
    at += 13;
    at = writer.putText(at, dto.password);
    writer.word(at, 0x7773736170222c22);
    writer.word(at + 8, 0x666e6f635f64726f);
    writer.word(at + 16, 0x6e6f6974616d7269);
    writer.word(at + 24, 0x223a22);
    at += 27;
    at = writer.putText(at, dto.passwordConfirmation);
    writer.word(at, 0x7472617473222c22);
    writer.word(at + 8, 0x3a2274615f73);
    at += 14;
    writer.end(at);
    writer.dateTime(dto.startsAt);
    at = writer.begin();
    writer.word(at, 0x615f73646e65222c);
    writer.word(at + 8, 0x3a2274);
    at += 11;
    writer.end(at);
    writer.dateTime(dto.endsAt);
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$SignUpDto._passwordKey);
  writer.string(dto.password);
  writer.run(_$SignUpDto._passwordConfirmationKey);
  writer.string(dto.passwordConfirmation);
  writer.run(_$SignUpDto._startsAtKey);
  writer.dateTime(dto.startsAt);
  writer.run(_$SignUpDto._endsAtKey);
  writer.dateTime(dto.endsAt);
  writer.run(_$SignUpDto._end);
}

/// The values of a [SignUp] while its JSON is read.
final class _$SignUpDraft {
  String? password;
  String? passwordConfirmation;
  Object? startsAt = undefined;
  Object? endsAt = undefined;
}

/// The checks, the converter and the JSON Schema of [AsyncCheck].
const DtoSchema<AsyncCheck> $AsyncCheckDto = _$AsyncCheckDto();

class _$AsyncCheckDto extends DtoSchema<AsyncCheck>
    implements JsonObjectWriter, JsonObjectReader {
  const _$AsyncCheckDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>['code']);
  static final JsonRun _codeKey = JsonRun('{"code":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => AsyncCheck;

  @override
  String get name => 'AsyncCheck';

  @override
  bool get hasChecks => true;

  @override
  bool get usesRequiredWhen => false;

  @override
  bool get isAsync => true;

  @override
  AsyncCheck? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // code: String
    Object? code = state.string(
      state.read(input, 'code'),
      path,
      'code',
      _messages,
    );
    if (code == null || code is Undefined)
      state.required(path, 'code', _messages);
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (state.issues.length != issuesBefore) return null;
    return AsyncCheck(code: code as String);
  }

  @override
  AsyncCheck? readObject(JsonBodyReader $reader, DtoState state) {
    String? code;
    int $p = $reader.here;
    int $last = 0;
    inOrder:
    {
      if ($reader.wordAt($p) == 0x203a2265646f6322) {
        $p += 8;
      } else if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a2265646f6322) {
        $p += 7;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
        code = $reader.textAt($p + 1);
        $p = $reader.to;
      } else {
        $reader.here = $p;
        code = _read0($reader, state);
        $p = $reader.here;
      }
      $last = 1;
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make($reader, state, code);
    }
    return _readRest($reader, state, $last, $p, code);
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static AsyncCheck? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    String? code,
  ) {
    _$AsyncCheckDraft $o = _$AsyncCheckDraft()..code = code;
    JsonKeys $keys = _jsonKeys;
    $p = $last == 0 ? $reader.firstAt($p) : $reader.nextAt($p);
    loop:
    while ($p != 0) {
      switch ($keys.after($last)) {
        case 0:
          if (($reader.wordAt($p) & 0xffffffffffffff) == 0x3a2265646f6322) {
            int $at = $reader.spaceAt($p + 7);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.code = $reader.textAt($at + 1);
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
          $o.code = _read0($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make($reader, state, $o.code);
  }

  static String _read0(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? code;
    code = state.string($reader.string(), path, 'code', _messages);
    if (code == null || code is Undefined) $reader.giveUp();

    return code as String;
  }

  @pragma('vm:prefer-inline')
  static AsyncCheck? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? code,
  ) {
    if (code == null) $reader.giveUp();
    $reader.end();
    return AsyncCheck(code: code as String);
  }

  @override
  Future<void> crossCheck(
    AsyncCheck dto,
    DtoState state,
    List<Object> path,
  ) async {
    await dto.validate(DtoErrors(state, path));
  }

  @override
  AsyncCheck fromMap(Map<String, dynamic> map) {
    return AsyncCheck(code: map['code'] as String);
  }

  @override
  Map<String, dynamic> toMap(AsyncCheck dto) {
    return <String, dynamic>{'code': dto.code};
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeAsyncCheck(object as AsyncCheck, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'AsyncCheck',
      'properties': <String, dynamic>{
        'code': <String, dynamic>{'type': 'string'},
      },
      'required': <dynamic>['code'],
    };
  }
}

/// Writes the JSON of [AsyncCheck], as `toMap()` gives it.
void $writeAsyncCheck(AsyncCheck dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x3a2265646f63227b);
    writer.word(at + 8, 0x22);
    at += 9;
    at = writer.putText(at, dto.code);
    writer.word(at, 0x7d22);
    at += 2;
    writer.end(at);
    return;
  }
  writer.run(_$AsyncCheckDto._codeKey);
  writer.string(dto.code);
  writer.run(_$AsyncCheckDto._end);
}

/// The values of a [AsyncCheck] while its JSON is read.
final class _$AsyncCheckDraft {
  String? code;
}
