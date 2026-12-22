## 0.0.1

- First version: the socket code and the HPACK code of `dox_http_server`, for all Dox packages.
- `package:dox_io/dox_io.dart` replaces `dart:io`. Change only the import. `Socket`, `ServerSocket`, `RawSocket` and `RawServerSocket` use the poller of this package. The README lists the differences.
