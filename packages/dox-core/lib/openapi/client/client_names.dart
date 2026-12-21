/// Makes names that are fine in the generated code, and never the same
/// name twice.
class ClientNames {
  ClientNames(this.reserved);

  /// Names that can not be used. They get `Value` at the end.
  final Set<String> reserved;
  final Set<String> _taken = <String>{};

  static final RegExp _local = RegExp(r'^v[0-9]+$');
  static final RegExp _word = RegExp('[A-Za-z0-9]+');

  /// [text] as `PascalCase`: `Pagination_Post` gives `PaginationPost`.
  static String pascal(String text) {
    StringBuffer out = StringBuffer();
    for (RegExpMatch match in _word.allMatches(text)) {
      String word = match.group(0)!;
      out.write(word[0].toUpperCase());
      out.write(word.substring(1));
    }
    String name = out.toString();
    if (name.isEmpty) return 'Value';
    return name.startsWith(RegExp('[0-9]')) ? 'N$name' : name;
  }

  /// [text] as `camelCase`: `per_page` gives `perPage`.
  static String camel(String text) {
    String name = pascal(text);
    return '${name[0].toLowerCase()}${name.substring(1)}';
  }

  /// [name], or [name] with `Value` or a number when it can not be used.
  String unique(String name) {
    String base = name;
    // the suffix can make a reserved name too
    while (_reserved(base)) {
      base = '${base}Value';
    }
    String result = base;
    for (int n = 2; _reserved(result) || !_taken.add(result); n++) {
      result = '$base$n';
    }
    return result;
  }

  /// `v0` is a variable of the generated code
  bool _reserved(String name) {
    return reserved.contains(name) || _local.hasMatch(name);
  }
}
