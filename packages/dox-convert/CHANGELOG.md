## Unreleased

- Changed: the encoder gives a `JsonUnsupportedObjectError` with the text `nested too deep` for a value that has too many levels for the stack. Before, it gave a `StackOverflowError`.
- Faster: numbers in the JSON decoder. In a test with lists of numbers, IDs of 19 digits and numbers with 8 or 16 decimals used approximately 40% to 45% less time. Timestamps used 20% to 30% less time, and short numbers and numbers with an exponent approximately 20% less. A list of usual rows with an ID, a time, a name, a price and a bool used approximately 15% less time. Bodies with mostly text used the same time or up to 8% less. The values and the errors do not change.

## 0.0.1

- First version: the JSON and UTF-8 code of `dox_core` and `dox_http_server`, for all Dox packages.
- `package:dox_convert/dox_convert.dart` replaces `dart:convert`. Change only the import. The results and the errors are the same, and JSON and UTF-8 are faster.
