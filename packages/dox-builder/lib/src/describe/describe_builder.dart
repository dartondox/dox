import 'dart:convert';

import 'package:analyzer/dart/element/element.dart';
import 'package:build/build.dart';
import 'package:glob/glob.dart';

import '../openapi/annotation_reader.dart';
import '../schema/json_schema_reader.dart';
import '../util.dart';
import 'model_describer.dart';

/// Writes `lib/generated/describe.g.json`: every `@DoxModel` of the app as
/// JSON. The command `dox describe` reads it, so an AI agent can see the
/// models with no run of the app.
///
/// Nothing is written when the package has no models.
class DoxDescribeBuilder implements Builder {
  const DoxDescribeBuilder({this.annotations = const AnnotationReader()});

  final AnnotationReader annotations;

  static const String output = 'lib/generated/describe.g.json';

  /// The version of the format. Raise it when a key changes its meaning or
  /// goes away, not for a new key.
  static const int format = 1;

  @override
  Map<String, List<String>> get buildExtensions {
    return const <String, List<String>>{
      r'$lib$': <String>['generated/describe.g.json'],
    };
  }

  @override
  Future<void> build(BuildStep buildStep) async {
    Resolver resolver = buildStep.resolver;
    ModelDescriber describer = ModelDescriber(AstLoader(resolver));
    List<Map<String, dynamic>> models = <Map<String, dynamic>>[];
    List<AssetId> ids = await buildStep
        .findAssets(Glob('lib/**.dart'))
        .toList();
    // a stable order, so the file does not change between builds
    ids.sort();
    for (AssetId id in ids) {
      if (isGenerated(id)) continue;
      // resolving is slow: first a quick look at the text
      String text = await buildStep.readAsString(id);
      if (!mayHave(text, const <String>['doxmodel'])) continue;
      if (!await resolver.isLibrary(id)) continue;
      LibraryElement library = await resolver.libraryFor(id);
      for (ClassElement element in library.classes) {
        if (!annotations.has(element, 'DoxModel')) continue;
        models.add(await describer.describe(element, _file(element, id)));
      }
    }
    if (models.isEmpty) return;
    String json = const JsonEncoder.withIndent('  ')
        .convert(<String, dynamic>{'describe': format, 'models': models});
    await buildStep.writeAsString(
      AssetId(buildStep.inputId.package, output),
      '$json\n',
    );
  }

  /// The file of [element]: a model can be in a `part` of the library [id].
  String _file(ClassElement element, AssetId id) {
    Uri uri = element.firstFragment.libraryFragment.source.uri;
    return uri.scheme == 'package' ? AssetId.resolve(uri).path : id.path;
  }
}
