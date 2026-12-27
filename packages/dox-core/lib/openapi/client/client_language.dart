/// The languages that `Dox().writeClient` can write.
enum ClientLanguage {
  /// One Dart file for Flutter and Dart. It needs `package:http`.
  dart,

  /// One TypeScript file that only uses `fetch`.
  typescript,
}
