import 'package:dox_core/dox_core.dart';

part 'dto_city.g.dart';

/// a constant for a rule of prefixed.dart
const String table = 'cities';

@Dto()
class DtoCity {
  final String name;

  const DtoCity({required this.name});
}
