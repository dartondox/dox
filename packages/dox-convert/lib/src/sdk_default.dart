/// True when the program is built or run with `-Ddox.convert.default=true`.
/// Then JSON and UTF-8 run the code of `dart:convert`, and not the code of
/// this package.
///
/// It is a constant of the compiler: the code that is not used is not in the
/// program, so the switch has no cost at run time.
const bool sdkDefault = bool.fromEnvironment('dox.convert.default');
