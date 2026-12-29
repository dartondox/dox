## Unreleased

- New: the switch `-Ddox.convert.default=true`. Add it to `dart run`. `dart build cli` has no option for it. The package then runs the JSON and UTF-8 code of `dart:convert` for `utf8`, `json`, `jsonEncode`, `jsonDecode`, `JsonUtf8Encoder` and JSON from and to bytes. It is a constant of the compiler, thus it has no cost when the program runs. `JsonReader.decode` and `JsonReader.decodeBody` run this code too. `JsonReader` as a reader for a DTO and `JsonBytesEncoder` do not change.

## 0.1.0

- Changed: the encoder gives a `JsonUnsupportedObjectError` with the text `nested too deep` for a value that has too many levels for the stack. Before, it gave a `StackOverflowError`.
- Faster: numbers in the JSON decoder. In a test with lists of numbers, IDs of 19 digits and numbers with 8 or 16 decimals used approximately 40% less time. Timestamps used 20% to 30% less time. Numbers of 1 to 7 digits used approximately 25% less time, and numbers with an exponent 20% less. A list with only numbers of one digit used the same time. A list of usual rows with an ID, a time, a name, a price and a bool used approximately 15% less time. Bodies with mostly text used the same time or up to 8% less. The values and the errors do not change.
- Faster: the UTF-8 encoder for ASCII text with less than 8 characters, such as a short answer.

## 0.0.1

- First version: the JSON and UTF-8 code of `dox_core` and `dox_http_server`, for all Dox packages.
- `package:dox_convert/dox_convert.dart` replaces `dart:convert`. Change only the import. The results and the errors are the same, and JSON and UTF-8 are faster.
