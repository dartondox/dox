## Unreleased

- Changed: the encoder gives a `JsonUnsupportedObjectError` with the text `nested too deep` for a value that has too many levels for the stack. Before, it gave a `StackOverflowError`.
- Faster: the JSON decoder, for numbers with a maximum of 7 digits before the dot and 7 digits after it. In a test, a list of 50 objects with many numbers (5.7 KB) used approximately 12% less time. Other JSON used 1% to 8% less time. The values and the errors do not change.

## 0.0.1

- First version: the JSON and UTF-8 code of `dox_core` and `dox_http_server`, for all Dox packages.
- `package:dox_convert/dox_convert.dart` replaces `dart:convert`. Change only the import. The results and the errors are the same, and JSON and UTF-8 are faster.
