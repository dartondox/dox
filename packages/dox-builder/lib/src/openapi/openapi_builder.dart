import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:build/build.dart';
import 'package:dart_style/dart_style.dart';
import 'package:glob/glob.dart';
import 'package:source_gen/source_gen.dart';

import '../schema/json_schema_reader.dart';
import '../schema/subclass_index.dart';
import '../util.dart';
import 'annotation_reader.dart';
import 'controller_reader.dart';
import 'registry_writer.dart';
import 'route_scanner.dart';
import 'security_data.dart';

/// Writes `lib/generated/openapi.g.dart` with the OpenAPI docs of the app.
///
/// It reads every library in `lib/`:
/// - `Route.get(...)` and `Route.resource(...)` calls give the
///   controller classes and which method each route calls,
/// - classes with `@DoxController()` are added too,
/// - each controller method gives one operation,
/// - classes with `@Security(...)` (middleware) give login schemes.
///
/// Nothing is written when the package has no controllers and no
/// `@Security` classes.
///
/// Dox finds operations by controller class name, and login schemes by
/// middleware class name. So two controllers (or two `@Security`
/// classes, or two schemas) with one name in two files stop the build
/// with a clear error. A new name like `UserController2` would not match
/// at runtime.
class DoxOpenApiBuilder implements Builder {
  const DoxOpenApiBuilder();

  static const String output = 'lib/generated/openapi.g.dart';

  @override
  Map<String, List<String>> get buildExtensions {
    return const <String, List<String>>{
      r'$lib$': <String>['generated/openapi.g.dart'],
    };
  }

  @override
  Future<void> build(BuildStep buildStep) async {
    Resolver resolver = buildStep.resolver;
    RouteScanner scanner = RouteScanner();
    AnnotationReader annotations = const AnnotationReader();
    List<ClassElement> controllers = <ClassElement>[];
    Map<String, SecurityData> security = <String, SecurityData>{};
    Map<String, ClassElement> securityClasses = <String, ClassElement>{};
    List<LibraryElement> libraries = <LibraryElement>[];
    List<AssetId> ids = await buildStep
        .findAssets(Glob('lib/**.dart'))
        .toList();
    // a stable order, so the file does not change between builds
    ids.sort(_byPath);
    Set<String> extended = <String>{};
    Map<String, Set<Uri>> classes = <String, Set<Uri>>{};
    for (AssetId id in ids) {
      if (isGenerated(id)) continue;
      // resolving is slow: first a quick look at the text
      String text = await buildStep.readAsString(id);
      _addClasses(text, id.uri, classes, extended);
      if (!mayHave(text, _words)) continue;
      if (!await resolver.isLibrary(id)) continue;
      LibraryElement library = await resolver.libraryFor(id);
      libraries.add(library);
      for (LibraryFragment fragment in library.fragments) {
        // generated parts have no routes
        if (fragment.source.uri.path.endsWith('.g.dart')) continue;
        AstNode? unit = await resolver.astNodeFor(fragment, resolve: true);
        if (unit != null) scanner.add(unit);
      }
      for (ClassElement element in library.classes) {
        if (annotations.has(element, 'DoxController')) {
          controllers.add(element);
        }
        DartObject? secured = annotations.first(element, 'Security');
        if (secured != null) {
          _checkName(securityClasses, element, '@Security classes');
          security[element.displayName] = SecurityData.read(
            element.displayName,
            secured,
          );
        }
      }
    }
    scanner.scan();
    for (RouteCall call in scanner.calls) {
      if (!controllers.contains(call.controller)) {
        controllers.add(call.controller);
      }
    }
    if (controllers.isEmpty && security.isEmpty) return;
    Map<String, ClassElement> controllerNames = <String, ClassElement>{};
    for (ClassElement controller in controllers) {
      _checkName(controllerNames, controller, 'controllers');
    }

    JsonSchemaReader types = JsonSchemaReader(
      AstLoader(resolver),
      extended: extended,
      classes: classes,
      subclasses: SubclassIndex(libraries),
    );
    ControllerReader reader = ControllerReader(types);
    List<OperationData> operations = <OperationData>[];
    for (ClassElement controller in controllers) {
      operations.addAll(await reader.read(controller));
    }
    _warnUnknownPaths(scanner.calls, operations);
    ClassElement? binding = await doxCoreClass(resolver, 'OpenApiRouteBinding');
    String code = RegistryWriter(
      // false for an older dox_openapi
      writeFullPath: binding?.getField('fullPath') != null,
    ).write(operations, scanner.calls, types.components, security);
    DartFormatter formatter = DartFormatter(
      languageVersion: DartFormatter.latestLanguageVersion,
    );
    await buildStep.writeAsString(
      AssetId(buildStep.inputId.package, output),
      formatter.format(code),
    );
  }

  /// a library with none of these words has no route, controller or
  /// login scheme
  static const List<String> _words = <String>[
    'route',
    'controller',
    'security',
  ];

  static final RegExp _comment = RegExp(r'//.*');
  static final RegExp _header = RegExp(r'\b(?:class|mixin|enum)\s[^{;]*');
  static final RegExp _parents = RegExp(
    r'\b(?:extends|implements|with|on)\s([^{;]*)',
  );
  static final RegExp _name = RegExp(r'\w+');
  static final RegExp _class = RegExp(r'^(?:mixin\s+)?class\s+(\w+)');

  /// Adds the names of the classes in [text], the code of [file], and the
  /// names that they extend or implement.
  ///
  /// ponytail: text only, so it also finds names that are not a parent,
  /// like a type argument. That makes the docs less exact, never wrong.
  void _addClasses(
    String text,
    Uri file,
    Map<String, Set<Uri>> classes,
    Set<String> extended,
  ) {
    String code = text.replaceAll(_comment, '');
    for (RegExpMatch header in _header.allMatches(code)) {
      String? name = _class.firstMatch(header.group(0)!)?.group(1);
      if (name != null) (classes[name] ??= <Uri>{}).add(file);
      String? parents = _parents.firstMatch(header.group(0)!)?.group(1);
      if (parents == null) continue;
      for (RegExpMatch name in _name.allMatches(parents)) {
        extended.add(name.group(0)!);
      }
    }
  }

  /// Warns about the routes whose full path is not known at build time.
  /// Their docs need the method name in the text of a function, and not
  /// every compiler gives it.
  void _warnUnknownPaths(
    List<RouteCall> calls,
    List<OperationData> operations,
  ) {
    Set<String> ids = <String>{
      for (OperationData op in operations)
        if (!op.ignore) op.id,
    };
    Set<String> unknown = <String>{};
    for (RouteCall call in calls) {
      if (!call.fullPath && ids.contains(call.id)) {
        unknown.add('${call.method} ${call.path ?? ''} (${call.id})');
      }
    }
    if (unknown.isEmpty) return;
    log.warning(
      'The build cannot read the full path of these routes: '
      '${unknown.join(', ')}. In an obfuscated build, or with another '
      'compiler, they can have no OpenAPI docs. Add them in register() of '
      'a Router, or in a function that it calls. Use constant strings for '
      'the path, the group prefix and the router prefix.',
    );
  }

  /// stop the build when two classes of one kind have one name
  void _checkName(
    Map<String, ClassElement> seen,
    ClassElement element,
    String what,
  ) {
    String name = element.displayName;
    ClassElement? other = seen[name];
    if (other != null && other != element) {
      throw InvalidGenerationSourceError(
        'Two $what are named $name: in ${other.library.uri} and '
        '${element.library.uri}. The OpenAPI docs find them by name, so '
        'rename one.',
        element: element,
      );
    }
    seen[name] = element;
  }

  static int _byPath(AssetId a, AssetId b) {
    return a.path.compareTo(b.path);
  }
}
