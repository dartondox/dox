import 'package:dox_core/dox_core.dart';

part 'body.dto.g.dart';

enum Level { low, high }

/// counts its calls: a rule of the app must run one time for a request
class Even extends Rule<int> {
  const Even();

  static int calls = 0;

  @override
  String get name => 'even';

  @override
  String get defaultMessage => 'The {field} must be even';

  @override
  bool check(int value, RuleContext context) {
    calls++;
    return value.isEven;
  }
}

/// passes when the raw input of the body has the key `level`
class NeedsLevel extends Rule<String> {
  const NeedsLevel();

  @override
  String get name => 'needs_level';

  @override
  String get defaultMessage => 'The {field} needs a level';

  @override
  bool check(String value, RuleContext context) =>
      context.sibling('level') is String;
}

@Dto(strict: true, attributes: <String, String>{'name': 'tag name'})
class BodyTag {
  @MaxLength(5)
  final String name;

  final List<BodyTag>? children;

  const BodyTag({required this.name, this.children});
}

/// Each kind of field that can be read from the bytes of a body.
@Dto(
  messages: <String, String>{'tags.*.name.required': 'Give the tag a name'},
  attributes: <String, String>{'count': 'total'},
)
class BodyAll {
  @Trim()
  @MinLength(2)
  final String name;

  @Even()
  final int count;

  final double price;
  final num? size;
  final bool active;
  final DateTime? at;
  final Level? level;
  final Object? extra;
  final Map<String, dynamic>? meta;

  @MaxItems(3)
  final List<String> words;

  final List<int?>? numbers;
  final List<List<double>>? grid;
  final Map<String, int>? scores;
  final Map<String, List<BodyTag>>? groups;
  final BodyTag? tag;
  final List<BodyTag> tags;

  @Min(1)
  final int page;

  @OrDefault()
  @Max(50)
  final int limit;

  final Maybe<int> rank;
  final Maybe<String?> note;

  @NeedsLevel()
  final String? code;

  /// a key with a letter that is not ASCII, and the names that the
  /// generated code uses for itself
  @Name('größe')
  final int? state;

  final String? path;

  const BodyAll({
    required this.name,
    required this.count,
    required this.price,
    this.size,
    this.active = true,
    this.at,
    this.level,
    this.extra,
    this.meta,
    required this.words,
    this.numbers,
    this.grid,
    this.scores,
    this.groups,
    this.tag,
    this.tags = const <BodyTag>[],
    this.page = 1,
    this.limit = 10,
    this.rank = const Maybe<int>.missing(),
    this.note = const Maybe<String?>.missing(),
    this.code,
    this.state,
    this.path,
  });
}

@Dto(emptyStringsToNull: true, trim: true, coerce: true)
class BodyBlank {
  final String? text;
  final DateTime? at;
  final int? count;
  final bool? on;

  const BodyBlank({this.text, this.at, this.count, this.on});

  void validate(DtoErrors errors) {
    if (text == 'no') errors.add('text', 'Not this text');
  }
}

/// reads another field of the input: it keeps the map path
@Dto()
class BodyConfirmed {
  @Confirmed()
  final String password;

  const BodyConfirmed({required this.password});
}
