import 'package:dox_core/openapi/client/client_language.dart';
import 'package:dox_core/openapi/client/client_model.dart';
import 'package:dox_core/openapi/client/client_reader.dart';
import 'package:dox_core/openapi/client/dart_client_writer.dart';
import 'package:dox_core/openapi/client/typescript_client_writer.dart';

/// Makes a typed API client from the OpenAPI document of the app.
///
/// `Dox().writeClient(...)` uses it.
class ClientGenerator {
  const ClientGenerator(this.document);

  /// The OpenAPI document as JSON.
  final Map<String, dynamic> document;

  /// The code of the client, as one file.
  String generate(ClientLanguage language) {
    ClientModel model = ClientReader(document).read();
    return switch (language) {
      ClientLanguage.dart => DartClientWriter(model).write(),
      ClientLanguage.typescript => TypescriptClientWriter(model).write(),
    };
  }
}
