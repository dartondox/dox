import 'package:dox_core/dox_core.dart';

import 'prefix/at_city.dart' as at;
import 'prefix/dto_city.dart' as dto;
import 'prefix/items_city.dart' as items;
import 'prefix/serializer_city.dart' as serializer;
import 'prefix/writer_city.dart' as writer;

part 'prefixed.g.dart';

/// Its import prefixes are the names that the generated code would use.
/// If the code hid one, this file would not compile.
@Dto()
class PrefixedAt {
  final at.AtCity home;
  final List<at.AtCity> all;
  final int count;

  const PrefixedAt({
    required this.home,
    required this.all,
    required this.count,
  });

  void validate(DtoErrors errors) {}
}

@Dto()
class PrefixedDto {
  final dto.DtoCity? home;
  final List<dto.DtoCity> all;

  const PrefixedDto({this.home, required this.all});

  void validate(DtoErrors errors) {}
}

class Taken extends AsyncRule<String> {
  final String table;

  const Taken(this.table);

  @override
  String get name => 'taken';

  @override
  String get defaultMessage => 'The {field} is taken';

  @override
  Future<bool> checkAsync(String value, RuleContext context) async {
    return value != table;
  }
}

/// The prefix is only in the text of an async rule.
@Dto()
class PrefixedRule {
  @Taken('my ${dto.table}')
  final String name;

  const PrefixedRule({required this.name});
}

@Dto()
class PrefixedWriter {
  final writer.WriterCity home;
  final List<writer.WriterCity> all;

  const PrefixedWriter({required this.home, required this.all});
}

/// `convert()` names no prefix: they come only from the types.
@Serialize()
class PrefixedAtSerializer extends Serializer<PrefixedAt> {
  PrefixedAtSerializer(super.data);

  @override
  Map<String, dynamic> convert(PrefixedAt m) {
    return <String, dynamic>{'home': m.home, 'all': m.all, 'count': m.count};
  }
}

@Serialize()
class PrefixedItems extends Serializer<items.ItemsCity> {
  PrefixedItems(super.data);

  @override
  Map<String, dynamic> convert(items.ItemsCity m) {
    return <String, dynamic>{'name': m.name, 'self': m};
  }
}

@Serialize()
class PrefixedSerializer extends Serializer<serializer.SerializerCity> {
  PrefixedSerializer(super.data, this.mark);

  final String mark;

  @override
  Map<String, dynamic> convert(serializer.SerializerCity m) {
    return <String, dynamic>{'name': '$mark${m.name}', 'self': m};
  }
}
