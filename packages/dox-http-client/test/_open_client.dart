import 'package:dox_http_client/dox_http_client.dart';

/// For edge_test.dart: one request, and no close of the client.
Future<void> main(List<String> args) async {
  DoxHttpClient client = DoxHttpClient();
  await client.get(Uri.parse(args.single));
  print(DateTime.now().millisecondsSinceEpoch);
}
