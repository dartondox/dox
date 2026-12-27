import 'package:dox_core/dox_core.dart';

part 'json_values.dto.g.dart';

/// One field of each kind, so one JSON value can go through the code that
/// dox_builder makes for each of them.
@Dto()
class JsonValues {
  final String? text;
  final int? whole;
  final num? number;
  final double? decimal;
  final bool? yes;
  final Object? any;
  final List<String>? texts;
  final List<int>? wholes;
  final List<dynamic>? list;
  final Map<String, dynamic>? map;
  final JsonValues? inner;
  final List<JsonValues>? inners;

  const JsonValues({
    this.text,
    this.whole,
    this.number,
    this.decimal,
    this.yes,
    this.any,
    this.texts,
    this.wholes,
    this.list,
    this.map,
    this.inner,
    this.inners,
  });
}
