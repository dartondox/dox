## Unreleased

- Changed: the encoder gives a `JsonUnsupportedObjectError` with the text `nested too deep` for a value that has too many levels for the stack. Before, it gave a `StackOverflowError`.

## 0.0.1

- First version: the JSON and UTF-8 code of `dox_core` and `dox_http_server`, for all Dox packages.
- `package:dox_convert/dox_convert.dart` replaces `dart:convert`. Change only the import. The results and the errors are the same, and JSON and UTF-8 are faster.
