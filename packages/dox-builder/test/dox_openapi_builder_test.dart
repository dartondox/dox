import 'dart:io';
import 'dart:isolate';

import 'package:build/build.dart';
import 'package:build_test/build_test.dart';
import 'package:dox_builder/dox_builder.dart';
import 'package:test/test.dart';

/// a small copy of dox_core: the builder finds things by class name.
const String _core = '''
export 'package:dox_annotation/dox_annotation.dart';
export 'package:dox_validation/src/dto/dto_annotations.dart';

class DoxRequest {
  T validate<T>() => throw UnimplementedError();
  dynamic validateSchema(dynamic schema) => null;
}
abstract class IDoxRequest {
  dynamic validateSchema(dynamic schema);
}
abstract class IHttpException {}
class UnAuthorizedException extends IHttpException {}
class DoxResponse {
  DoxResponse(dynamic data);
  DoxResponse statusCode(int code) => this;
  DoxResponse header(String key, dynamic value) => this;
}
DoxResponse response([dynamic content]) => DoxResponse(content);
class StreamFile {}
class Serializer<T> {
  Serializer(dynamic data);
  Map<String, dynamic> convert(T m) => <String, dynamic>{};
}
class Column {
  final String? name;
  final Function? beforeSave;
  final Function? beforeGet;
  final Object? cast;
  const Column({this.name, this.beforeSave, this.beforeGet, this.cast});
}
class Computed {
  const Computed();
}
class BelongsTo {
  final Type model;
  const BelongsTo(this.model);
}
class MorphMany {
  final Type model;
  final String name;
  const MorphMany(this.model, this.name);
}
class MorphTo {
  const MorphTo();
}
class Router {
  String get prefix => '';
}
class Route {
  static void group(String prefix, Function() callback) {}
  static void prefix(String prefix) {}
  static Route get<T extends Object>(String path, dynamic c) => Route();
  static Route post(String path, dynamic c, {Object? body}) => Route();
  static Route any(String path, dynamic c) => Route();
  static Route match(List<String> m, String path, dynamic c) => Route();
  static Route resource(String path, dynamic c, {String parameter = 'id'}) =>
      Route();
  static Route delete(String path, dynamic c) => Route();
  static void middleware(List<dynamic> m, Function() callback) {}
}
class OpenApiRouteBinding {
  final bool fullPath = false;
}
''';

const String _models = '''
import 'package:dox_core/dox_core.dart';

/// A person.
@DoxModel(table: 'users')
class User {
  List<String> get hidden => <String>['password'];

  @Column()
  String? name;

  @Column(name: 'mail')
  String? email;

  @Column()
  String? password;

  @BelongsTo(User)
  User? parent;

  @MorphMany(User, 'commentable')
  List<User> comments = <User>[];

  @MorphTo()
  Object? commentable;

  @Computed()
  String get fullName => name ?? '';
}

enum Role { admin, user }

@Dto()
class Address {
  final String city;
  const Address({required this.city});
}

@Dto()
class CreateUser {
  @Length(min: 2, max: 50)
  @Trim()
  final String name;

  @Email()
  final String email;

  /// Short text about the user.
  final String? bio;

  @Min(18)
  @Max(130)
  final int age;

  final Role role;

  @Regex('[a-z]+')
  final String host;

  @AlphaDash()
  final String slug;

  final String? firstName;

  @MinItems(1)
  @MaxItems(3)
  final List<Address> addresses;

  const CreateUser({
    required this.name,
    required this.email,
    this.bio,
    this.age = 18,
    this.role = Role.user,
    required this.host,
    required this.slug,
    required this.addresses,
    this.firstName,
  });
}

class UserSerializer extends Serializer<User> {
  UserSerializer(super.data);

  @override
  Map<String, dynamic> convert(User m) {
    return <String, dynamic>{'id': 1, 'name': m.name};
  }
}
''';

const String _controllers = '''
import 'package:dox_core/dox_core.dart';
import 'package:dox_orm/dox_orm.dart';
import 'models.dart';

class UserController {
  /// List users
  ///
  /// All users, newest first.
  Future<List<User>> index(DoxRequest req) async => <User>[];

  /// Create a user
  Future<User> store(CreateUser body) async => User();

  Future<User?> show(DoxRequest req, int id) async => null;

  Future<dynamic> update(DoxRequest req, String id) async {
    CreateUser data = req.validate<CreateUser>();
    if (data.name.isEmpty) return UnAuthorizedException();
    return <String, dynamic>{'status': 'ok', 'count': 1};
  }

  @summary('Remove a user')
  @tags(<String>['Admin'])
  @ApiDeprecated()
  @Response(204, null, description: 'Deleted')
  Future<void> destroy(DoxRequest req, String id) async {}

  @ApiIgnore()
  String secret(DoxRequest req) => 'x';

  String _helper() => '';
}

@DoxController(tag: 'Me')
class ProfileController {
  @Request(Address)
  UserSerializer me(DoxRequest req) => UserSerializer(User());

  @Query(CreateUser)
  @Response(200, List<User>)
  dynamic search(DoxRequest req) => null;

  Pagination page(DoxRequest req) => Pagination();
}

class Routes {
  void register() {
    UserController users = UserController();
    Route.resource('users', users);
    Route.get('/users/{id}/again', <dynamic>[Object(), users.show]);
  }
}

class TeamController {
  /// List teams
  Future<List<User>> index() async => <User>[];
}

class ApiRoutes extends Router {
  String get prefix => 'api';

  void register() {
    Route.group('/teams', () {
      Route.get('/', TeamController().index);
    });
    Route.group('blogs', () {
      Route.get('all', TeamController().index);
    });
    Route.get<TeamController>('typed', (TeamController c) => c.index);
    Route.get<TeamController>('untyped', (c) => c.index);
    Route.resource('teams', TeamController);
    Route.group('/auth', registerAuth);
  }

  void registerAuth() {
    Route.post('/login', (AuthController c) => c.login);
  }
}

class AuthController {
  /// Token login
  Map<String, dynamic> login(DoxRequest req) => <String, dynamic>{};
}

class WebAuthController {
  /// Session login
  Map<String, dynamic> login(DoxRequest req) => <String, dynamic>{};
}

/// The callback is above its group call, and has a group of its own.
void registerWebAuth() {
  Route.post('/login', (WebAuthController c) => c.login);
  Route.group('v2', registerWebAuthV2);
}

void registerWebAuthV2() {
  Route.post('login', (WebAuthController c) => c.login);
}

class WebRoutes extends Router {
  void register() {
    Route.group('/web-auth', registerWebAuth);
  }
}
''';

const String _orm = '''
class Pagination<T> {}

abstract class Cast<T> {
  const Cast();
}
class JsonCast extends Cast<dynamic> {
  const JsonCast();
}
class ListCast<E> extends Cast<List<E>> {
  const ListCast();
}
class BoolCast extends Cast<bool> {
  const BoolCast();
}
class EnumCast<E extends Enum> extends Cast<E> {
  final List<E> values;
  final bool byIndex;
  const EnumCast(this.values, {this.byIndex = false});
}
''';

/// a page class of another package, with only a `toJson()`
const String _page = '''
class CursorPage<T> {
  String? next;
  List<T> data = <T>[];

  Map<String, dynamic> toJson() {
    return <String, dynamic>{'next': next, 'data': data};
  }
}
''';

const String _answers = '''
import 'dart:io';
import 'package:dox_core/dox_core.dart';
import 'package:dox_orm/dox_orm.dart';
import 'package:dox_orm/page.dart';
import 'models.dart';

abstract class Store {
  Map<String, dynamic> read();
}

class BaseService {
  Map<String, dynamic> read() => <String, dynamic>{'id': 1};
}

class OtherService extends BaseService {
  Map<String, dynamic> read() => <String, dynamic>{'name': 'x'};
}

class Service {
  Future<Map<String, dynamic>> login(String name) async {
    String token = name;
    if (name.isEmpty) throw Exception('no');
    return <String, dynamic>{'token': token, 'user': User()};
  }

  Map<String, dynamic> again() => again();
}

void change(Map<String, dynamic> data) => data.remove('id');

const int accepted = 202;

@DoxController()
class AnswerController {
  AnswerController(this.service, this.store, this.base);
  final Service service;
  final Store store;
  final BaseService base;

  Future<Pagination<User>> page() async => Pagination<User>();

  Pagination<Map<String, dynamic>> rows() => throw Exception();

  Future<Map<String, dynamic>> cursor() async {
    return (await _cursor()).toJson();
  }

  Future<CursorPage<User>> _cursor() async => CursorPage<User>();

  Future<DoxResponse> created() async {
    User user = User();
    return response(user).statusCode(201).header('a', 'b');
  }

  DoxResponse constStatus() => response(User()).statusCode(accepted);

  DoxResponse anyStatus(DoxRequest req, int status) {
    return response(User()).statusCode(status);
  }

  DoxResponse serialized() {
    List<User> users = <User>[];
    return response(UserSerializer(users)).statusCode(201);
  }

  File file() => File('a');

  Future<StreamFile> stream() async => StreamFile();

  Future<Map<String, dynamic>> login() async {
    return await service.login('a');
  }

  @Response(200, Map<String, dynamic>)
  Future<Map<String, dynamic>> annotated() async => service.login('a');

  Map<String, dynamic> local(DoxRequest req, bool late) {
    Map<String, dynamic> data = <String, dynamic>{'id': 1};
    data['note'] = 'text';
    if (late) data['late'] = true;
    return data;
  }

  List<Map<String, dynamic>> items() {
    List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
    for (String name in <String>['a']) {
      out.add(<String, dynamic>{'name': name});
    }
    return out;
  }

  Map<String, dynamic> maybe(DoxRequest req, bool full) {
    return <String, dynamic>{'id': 1, if (full) 'name': 'a'};
  }

  Map<String, dynamic> spread(DoxRequest req, Map<String, dynamic> more) {
    return <String, dynamic>{'id': 1, ...more, 'ok': true};
  }

  Map<String, dynamic> branches(DoxRequest req, bool a) {
    if (a) return <String, dynamic>{'a': 1};
    return <String, dynamic>{'b': 'x'};
  }

  Map<String, dynamic> escapes() {
    Map<String, dynamic> data = <String, dynamic>{'id': 1};
    change(data);
    return data;
  }

  Map<String, dynamic> nested() {
    Map<String, dynamic> data = <String, dynamic>{
      'user': <String, dynamic>{'name': 'x'},
    };
    data['user']['name'] = 1;
    return data;
  }

  Map<String, dynamic> abstractCall() => store.read();

  Map<String, dynamic> replaced() => base.read();

  Map<String, dynamic> endless() => service.again();

  Map<String, bool> explicit() => <String, bool>{'ok': true};
}
''';

/// like the your-qr app: an `api` router and a web router with the
/// same paths and the same method names on two controllers, and a
/// bearer API key middleware
const String _qrApp = '''
import 'package:dox_core/dox_core.dart';

@Security.bearer(format: 'API key')
class ApiKeyAuthMiddleware {}

@Security.apiKey(header: 'X-Key', scheme: 'keyHeader')
class HeaderKeyMiddleware {}

class LinkApiController {
  /// API links
  List<String> index(DoxRequest req) => <String>[];

  /// API delete
  void destroy(DoxRequest req, String id) {}
}

class LinkPageController {
  /// Page links
  List<String> index(DoxRequest req) => <String>[];

  /// Page delete
  void destroy(DoxRequest req, String id) {}
}

class ApiRouter extends Router {
  String get prefix => 'api';

  void register() {
    Route.get('/links', (LinkApiController c) => c.index);
    Route.delete('/links/{id}', (LinkApiController c) => c.destroy);
  }
}

class WebRouter extends Router {
  void register() {
    Route.middleware(<dynamic>[Object()], registerDashboard);
  }

  void registerDashboard() {
    Route.get('/links', (LinkPageController c) => c.index);
    Route.delete('/links/{id}', (LinkPageController c) => c.destroy);
  }
}
''';

/// answers with a type that is easy to get wrong
const String _exact = '''
import 'package:dox_core/dox_core.dart';
import 'models.dart';

class UserSerializer extends Serializer<User> {
  UserSerializer(super.data);
  Map<String, dynamic> convert(User m) => <String, dynamic>{'id': 1};
}

class ViewerSerializer extends Serializer<User> {
  ViewerSerializer(this.viewer, List<User> users) : super(users);
  final User viewer;
  Map<String, dynamic> convert(User m) => <String, dynamic>{'id': 1};
}

class RawSerializer extends Serializer<User> {
  RawSerializer(super.data);
  Map<String, dynamic> convert(User m) => throw Exception();
}

class UserService {
  UserSerializer many(List<User> users) => UserSerializer(users);
}

enum Level {
  low(1);

  const Level(this.code);
  final int code;
  int toJson() => code;
}

@Dto()
class HasLevel {
  final Level level;
  const HasLevel({required this.level});
}

class Pagination<T> {
  Pagination(this.rows);
  final List<T> rows;
  Map<String, dynamic> toJson() => <String, dynamic>{'rows': rows};
}

class Money {
  const Money(this.cents);
  final int cents;
  String toJson() => '\$cents';
}

@DoxController()
class ExactController {
  final UserService service = UserService();
  final List<User> users = <User>[];

  UserSerializer one() => UserSerializer(User());
  UserSerializer maybeOne(DoxRequest req, User? user) => UserSerializer(user);
  UserSerializer variable() {
    final UserSerializer s = UserSerializer(users);
    return s;
  }
  UserSerializer called() => service.many(users);
  Map<String, dynamic> inMap() {
    final UserSerializer s = UserSerializer(users);
    return <String, dynamic>{'users': s};
  }
  dynamic json() => UserSerializer(users).toJson();
  UserSerializer unknown(DoxRequest req, dynamic data) => UserSerializer(data);
  ViewerSerializer viewer() => ViewerSerializer(User(), users);
  RawSerializer raw() => RawSerializer(User());

  dynamic bare(DoxRequest req, bool none) {
    if (none) return;
    return <String, dynamic>{'a': 1};
  }

  Map<String, dynamic> closure() {
    return <String, dynamic>{
      'items': <int>[1].map((int i) {
        if (i == 1) return <String, dynamic>{'i': i};
      }).toList(),
    };
  }

  dynamic stopped(DoxRequest req, UserService? service) => service?.any();

  dynamic local() {
    Map<String, dynamic> make() => <String, dynamic>{'id': 1};
    return make();
  }

  dynamic notCalled() => local;

  DoxResponse empty() => response('').statusCode(204);

  @Response(204, User)
  dynamic emptyDoc() => null;

  Level level() => Level.low;
  HasLevel dtoLevel() => const HasLevel(level: Level.low);

  Pagination<User> ownPage() => Pagination<User>(users);

  Map<String, dynamic> added() {
    return <String, dynamic>{...ownPage().toJson(), 'price': const Money(1)};
  }
}

extension on UserService {
  dynamic any() => <String, dynamic>{'a': 1};
}
''';

/// a package that the app shares with its client
const String _shared = '''
class BaseEvent {
  Map<String, dynamic> toJson() => toMap();
  Map<String, dynamic> toMap() => <String, dynamic>{'id': 1};
}

class ClickEvent extends BaseEvent {
  Map<String, dynamic> toMap() => <String, dynamic>{'id': 'c-1'};
}

class Plan {
  Map<String, dynamic> toJson() => <String, dynamic>{'id': 1};
}
''';

/// values that the server sends as something else than their Dart type
const String _sent = '''
import 'package:dox_core/dox_core.dart';
import 'package:dox_orm/dox_orm.dart';
import 'package:shared/shared.dart';

enum Level { low, high }

class CsvCast extends Cast<List<String>> {
  const CsvCast();
}

/// not the one of dox_orm
class BoolCast extends Cast<bool> {
  const BoolCast();
}

@Dto()
class Own {
  final int id;
  const Own({required this.id});
  Map<String, dynamic> toJson() => <String, dynamic>{'id': 'x', 'more': true};
}

@Dto()
class Holder {
  final Own own;
  const Holder({required this.own});
}

@DoxModel(timestamps: false)
class Item {
  @Column(cast: JsonCast())
  Map<String, int>? meta;

  @Column(cast: ListCast<String>())
  List<String>? tags;

  @Column(cast: EnumCast<Level>(Level.values, byIndex: true))
  Level? place;

  @Column(cast: EnumCast<Level>(Level.values))
  Level? level;

  @Column()
  Level? plain;

  @Column()
  Own? own;

  @Column(cast: CsvCast())
  List<String>? csv;

  @Column(cast: BoolCast())
  bool? flag;

  @Column(beforeSave: joined)
  List<String>? joins;

  static String joined(Map<String, dynamic> map) => '';
}

@DoxModel(timestamps: false)
class Over {
  @Column()
  int? price;
  Map<String, dynamic> toJson() => <String, dynamic>{'price': 'x'};
}

@DoxModel(timestamps: false)
class Mapped {
  @Column()
  int? price;
  Map<String, dynamic> toMap() => <String, dynamic>{'price': 'x'};
}

class Writer implements JsonWritable {
  void writeJson(JsonWriter w) => w.string('x');
  Map<String, dynamic> toJson() => <String, dynamic>{'id': 1};
}

class NullSerializer extends Serializer<int?> {
  NullSerializer(super.data);
  Map<String, dynamic> convert(int? m) => <String, dynamic>{'v': m};
}

@DoxController()
class SentController {
  Item item() => Item();
  Own own(DoxRequest req, Own body) => body;
  Holder holder() => const Holder(own: Own(id: 1));
  Over over() => Over();
  Mapped mapped() => Mapped();
  Writer writer() => Writer();
  NullSerializer nullItem() => NullSerializer(null);

  BaseEvent event() => BaseEvent();
  ClickEvent click() => ClickEvent();
  Plan plan() => Plan();

  Map<String, dynamic> inLoop() {
    Map<String, dynamic> m = <String, dynamic>{'a': 1};
    for (Map<String, dynamic> x in <Map<String, dynamic>>[m]) {
      x['a'] = 'x';
    }
    return m;
  }

  Map<String, dynamic> chosen(DoxRequest req, bool yes) {
    Map<String, dynamic> m = <String, dynamic>{'a': 1};
    Map<String, dynamic> o = yes ? m : <String, dynamic>{};
    o['a'] = 'x';
    return m;
  }

  Map<String, dynamic> orElse(DoxRequest req, Map<String, dynamic>? n) {
    Map<String, dynamic> m = <String, dynamic>{'a': 1};
    Map<String, dynamic> o = n ?? m;
    o['a'] = 'x';
    return m;
  }

  Map<String, dynamic> inside() {
    Map<String, dynamic> i = <String, dynamic>{'a': 1};
    Map<String, dynamic> outer = <String, dynamic>{'in': i};
    outer['in']['a'] = 'x';
    return i;
  }

  Map<String, dynamic> castList() {
    List<Object> l = <Object>[1];
    Map<String, dynamic> g = <String, dynamic>{'a': l};
    (g['a'] as List<Object>).add('s');
    return <String, dynamic>{'l': l};
  }

  Map<String, dynamic> readOnly(DoxRequest req, bool yes) {
    Map<String, dynamic> m = <String, dynamic>{'a': 1};
    Map<String, dynamic> outer = <String, dynamic>{'in': m};
    outer['b'] = 'x';
    if (yes) return outer;
    return <String, dynamic>{'in': m, 'b': 'x'};
  }

  DoxResponse answered() {
    Map<String, dynamic> m = <String, dynamic>{'a': 1};
    return response(<String, dynamic>{'in': m, 'b': 'x'});
  }

  List<dynamic> inClosure() {
    Map<String, dynamic> m = <String, dynamic>{'a': 1};
    return <int>[1]
        .map((int i) => <String, dynamic>{'in': m, 'b': 'x'})
        .toList();
  }
}
''';

/// [count] classes that all point to each other
String _circle(int count) {
  StringBuffer out = StringBuffer()
    ..writeln("import 'package:dox_core/dox_core.dart';")
    ..writeln('@DoxController()')
    ..writeln('class CircleController {')
    ..writeln('  C0 index() => const C0();')
    ..writeln('  Map<String, dynamic> maps() => map0();');
  for (int i = 0; i < count; i++) {
    out.writeln('  Map<String, dynamic> map$i() => <String, dynamic>{');
    for (int j = 0; j < count; j++) {
      if (j != i) out.writeln("    'm$j': map$j(),");
    }
    out.writeln('  };');
  }
  out.writeln('}');
  for (int i = 0; i < count; i++) {
    out
      ..writeln('class C$i {')
      ..writeln('  const C$i();');
    for (int j = 0; j < count; j++) {
      if (j != i) out.writeln('  C$j? get c$j => null;');
    }
    out.writeln(
      "  Map<String, dynamic> toJson() => <String, dynamic>{'id': 1,",
    );
    for (int j = 0; j < count; j++) {
      if (j != i) out.writeln("    'c$j': c$j,");
    }
    out
      ..writeln('  };')
      ..writeln('}');
  }
  return out.toString();
}

String _annotationFile(String name) {
  return File('../dox-annotation/lib/src/$name').readAsStringSync();
}

Future<String> _generate(
  Map<String, String> sources, {
  List<String>? logs,
}) async {
  String output = '';
  await testBuilder(
    buildDoxOpenApi(BuilderOptions.empty),
    <String, String>{
      'dox_annotation|lib/dox_annotation.dart': '''
export 'src/dox_model.dart';
export 'src/openapi_annotation.dart';
export 'src/serialize.dart';
export 'src/json_writer.dart';
export 'src/inject_annotation.dart';
''',
      'dox_annotation|lib/src/dox_model.dart': _annotationFile(
        'dox_model.dart',
      ),
      'dox_annotation|lib/src/inject_annotation.dart': _annotationFile(
        'inject_annotation.dart',
      ),
      'dox_annotation|lib/src/serialize.dart': _annotationFile(
        'serialize.dart',
      ),
      'dox_annotation|lib/src/json_writer.dart': _annotationFile(
        'json_writer.dart',
      ),
      'dox_validation|lib/src/dto/dto_annotations.dart': File.fromUri(
        // dox_validation lives in its own repo: find it through the package config
        Isolate.resolvePackageUriSync(
          Uri.parse('package:dox_validation/src/dto/dto_annotations.dart'),
        )!,
      ).readAsStringSync(),
      'dox_annotation|lib/src/openapi_annotation.dart': _annotationFile(
        'openapi_annotation.dart',
      ),
      'dox_core|lib/dox_core.dart': _core,
      'dox_orm|lib/dox_orm.dart': _orm,
      ...sources,
    },
    rootPackage: 'a',
    onLog: logs == null ? null : (log) => logs.add(log.message),
    outputs: <String, Object>{
      'a|lib/generated/openapi.g.dart': decodedMatches(
        predicate<String>((String s) {
          output = s;
          return true;
        }),
      ),
    },
  );
  return _flat(output);
}

/// [code] without white space, to compare with the generated file
/// and without trailing commas, so formatting does not matter
String _flat(String code) {
  return code
      .replaceAll(RegExp(r'\s'), '')
      .replaceAllMapped(RegExp(r',([\]})])'), _closing);
}

String _closing(Match match) {
  return match.group(1)!;
}

void main() {
  group('DoxOpenApiBuilder |', () {
    late String out;

    setUpAll(() async {
      out = await _generate(<String, String>{
        'a|lib/models.dart': _models,
        'a|lib/controllers.dart': _controllers,
      });
    });

    test('route calls give the controller of each route', () {
      expect(out, startsWith(_flat('// GENERATED CODE')));
      expect(
        out,
        contains(
          _flat("OpenApiRouteBinding('GET', 'users', 'UserController.index')"),
        ),
      );
      expect(
        out,
        contains(
          _flat(
            "OpenApiRouteBinding('PATCH', 'users/{id}', 'UserController.update')",
          ),
        ),
      );
      expect(
        out,
        contains(
          _flat(
            "OpenApiRouteBinding('GET', '/users/{id}/again', 'UserController.show')",
          ),
        ),
      );
      // the router prefix and the group are in the path
      expect(
        out,
        contains(
          _flat(
            "OpenApiRouteBinding('GET', 'api/teams/', 'TeamController.index', fullPath: true)",
          ),
        ),
      );
      // typed routes and a resource of a controller class
      expect(
        out,
        contains(
          _flat(
            "OpenApiRouteBinding('GET', 'api/typed', 'TeamController.index', fullPath: true)",
          ),
        ),
      );
      expect(
        out,
        contains(
          _flat(
            "OpenApiRouteBinding('GET', 'api/untyped', 'TeamController.index', fullPath: true)",
          ),
        ),
      );
      expect(
        out,
        contains(
          _flat(
            "OpenApiRouteBinding('GET', 'api/teams', 'TeamController.index', fullPath: true)",
          ),
        ),
      );
      // a group without slashes still gets one between the parts
      expect(
        out,
        contains(
          _flat(
            "OpenApiRouteBinding('GET', 'api/blogs/all', 'TeamController.index', fullPath: true)",
          ),
        ),
      );
    });

    test('a group callback that is a method or function gets the prefix', () {
      expect(
        out,
        contains(
          _flat(
            "OpenApiRouteBinding('POST', 'api/auth/login', 'AuthController.login', fullPath: true)",
          ),
        ),
      );
      expect(
        out,
        contains(
          _flat(
            "OpenApiRouteBinding('POST', '/web-auth/login', "
            "'WebAuthController.login', fullPath: true)",
          ),
        ),
      );
      expect(
        out,
        contains(
          _flat(
            "OpenApiRouteBinding('POST', '/web-auth/v2/login', "
            "'WebAuthController.login', fullPath: true)",
          ),
        ),
      );
      // no binding without the group prefix
      expect(out, isNot(contains(_flat("'POST', '/login'"))));
      expect(out, isNot(contains(_flat("'POST', 'api/login'"))));
    });

    test('constants in a path are read, other paths give a warning', () async {
      List<String> logs = <String>[];
      String code = await _generate(<String, String>{
        'a|lib/paths.dart': """
const String api = 'api';
class Paths {
  static const String users = '/users';
  static String now = '/now';
}
""",
        'a|lib/routes.dart': r"""
import 'package:dox_core/dox_core.dart';
import 'paths.dart';
import 'paths.dart' as p;

class HomeController {
  String index(DoxRequest req) => '';
  String late(DoxRequest req) => '';
}

class ApiRouter extends Router {
  String get prefix => api;
  void register() {
    HomeController home = HomeController();
    Route.get(Paths.users, home.index);
    Route.group('v1${Paths.users}', () {
      Route.get('/{id}', home.index);
      Route.get(p.Paths.users, home.index);
    });
    Route.post(Paths.now, home.late);
    Route.post('/x${Paths.now}', home.late);
  }
}
""",
      }, logs: logs);
      for (String path in <String>[
        'api/users',
        'api/v1/users/{id}',
        'api/v1/users/users',
      ]) {
        expect(
          code,
          contains(
            _flat(
              "OpenApiRouteBinding('GET', '$path', 'HomeController.index', fullPath: true)",
            ),
          ),
        );
      }
      expect(
        code,
        contains(
          _flat("OpenApiRouteBinding('POST', null, 'HomeController.late')"),
        ),
      );
      String warning = logs.singleWhere(
        (String line) => line.contains('cannot read the full path'),
      );
      expect(warning, contains('POST  (HomeController.late).'));
      expect(warning, isNot(contains('HomeController.index')));
    });

    group('the full path of a route |', () {
      Future<String> routes(
        Map<String, String> files, {
        List<String>? logs,
      }) async {
        String code = await _generate(<String, String>{
          'a|lib/home.dart': """
import 'package:dox_core/dox_core.dart';
class HomeController {
  String index(DoxRequest req) => '';
  String show(DoxRequest req, String id) => '';
}
HomeController home = HomeController();
""",
          for (MapEntry<String, String> file in files.entries)
            'a|lib/${file.key}.dart':
                "import 'package:dox_core/dox_core.dart';\n"
                "import 'home.dart';\n${file.value}",
        }, logs: logs);
        int start = code.indexOf('routes:<OpenApiRouteBinding>');
        return code.substring(start, code.indexOf('schemas:', start));
      }

      Matcher full(String method, String path, [String name = 'index']) {
        return contains(
          _flat(
            "OpenApiRouteBinding('$method', '$path', "
            "'HomeController.$name', fullPath: true)",
          ),
        );
      }

      Matcher unsure(String method, String path) {
        return contains(
          _flat(
            "OpenApiRouteBinding('$method', '$path', 'HomeController.index')",
          ),
        );
      }

      test('groups and calls go on in other files', () async {
        String code = await routes(<String, String>{
          'a_users': """
void userRoutes() {
  Route.get('/', home.index);
}
class PostRoutes {
  void register() => more();
  void more() => Route.get('/posts', home.index);
}
""",
          'b_api': """
import 'a_users.dart';
class Api extends Router {
  String get prefix => 'api';
  void register() {
    Route.group('users', userRoutes);
    Route.group('blog', PostRoutes().register);
    Route.group('list', () {
      for (int i = 0; i < 2; i++) helper();
      <int>[1].forEach((int i) { Route.get('/each', home.index); });
    });
    PostRoutes()..register();
    void local() => Route.get('/local', home.index);
    Route.group('in', local);
  }
}
void helper() => Route.post('/helped', home.index);
""",
        });
        expect(code, full('GET', 'api/users/'));
        expect(code, full('GET', 'api/blog/posts'));
        expect(code, full('POST', 'api/list/helped'));
        expect(code, full('GET', 'api/list/each'));
        expect(code, full('GET', 'api/posts'));
        expect(code, full('GET', 'api/in/local'));
        expect(code, isNot(contains("'HomeController.index')")));
      });

      test('prefix: a field, a parent class and an override', () async {
        String code = await routes(<String, String>{
          'c': """
class Field extends Router {
  final String prefix = 'field';
  void register() => Route.get('/a', home.index);
}
abstract class V2 extends Router {
  String get prefix => 'v2';
  void register() => routes();
  void routes() => Route.get('/base', home.index);
}
class Child extends V2 {
  void routes() => Route.get('/child', home.index);
}
class Changes extends Router {
  String get prefix {
    if (DateTime.now().year > 2000) return 'new';
    return 'old';
  }
  void register() => Route.get('/changes', home.index);
}
""",
        });
        expect(code, full('GET', 'field/a'));
        expect(code, full('GET', 'v2/child'));
        expect(code, isNot(full('GET', 'v2/base')));
        expect(code, unsure('GET', '/changes'));
      });

      test('a place that is not known gives no full path', () async {
        List<String> logs = <String>[];
        String code = await routes(<String, String>{
          'd': """
void inAdmin(void Function() run) => Route.group('admin', run);
class Web extends Router {
  void register() {
    inAdmin(() { Route.get('/x', home.index); });
  }
}
void main() {
  Route.group('boot', () { Route.get('/y', home.index); });
}
""",
        }, logs: logs);
        expect(code, unsure('GET', '/x'));
        expect(code, unsure('GET', '/boot//y'.replaceAll('//', '/')));
        expect(code, isNot(contains('fullPath')));
        expect(
          logs.singleWhere(
            (String line) => line.contains('cannot read the full path'),
          ),
          contains('GET /x (HomeController.index)'),
        );
      });

      test(
        'a prefix that is not constant keeps the rest of the path',
        () async {
          String code = await routes(<String, String>{
            'g': r"""
const String fromEnv = String.fromEnvironment('BASE', defaultValue: 'api');
const String base = '$fromEnv/v1';
class Version extends Router {
  Version(this.v);
  final String v;
  String get prefix => 'api/$v';
  void register() {
    Route.get('/users', home.index);
    Route.group('in', () { Route.get('/teams', home.index); });
    for (String name in <String>['a', 'b']) {
      Route.group(name, () { Route.get('/loop', home.index); });
    }
    Route.group(base, () { Route.get('/env', home.index); });
  }
}
""",
          });
          expect(code, unsure('GET', '/users'));
          expect(code, unsure('GET', '/in/teams'));
          expect(code, unsure('GET', '/loop'));
          expect(code, unsure('GET', '/env'));
          expect(code, isNot(contains('null')));
        },
      );

      test(
        'a wrapped callback and a function given away keep routes',
        () async {
          String code = await routes(<String, String>{
            'h': """
void Function() withLog(void Function() run) => run;
void inAdmin(void Function() run) => Route.group('admin', run);
void users() => Route.get('/users', home.index);
class Web extends Router {
  String get prefix => 'api';
  void register() {
    Route.group('logged', withLog(() { Route.get('/a', home.index); }));
    users();
    inAdmin(users);
    Future<void>.value().then((_) { Route.get('/later', home.index); });
  }
}
""",
          });
          expect(code, unsure('GET', 'api/logged/a'));
          expect(code, full('GET', 'api/users'));
          expect(code, unsure('GET', '/users'));
          expect(code, unsure('GET', 'api/later'));
        },
      );

      test('a closure on the same path: no full path', () async {
        String code = await routes(<String, String>{
          'i': """
const List<String> both = <String>['GET', 'POST'];
class Web extends Router {
  void register() {
    if (DateTime.now().year > 2000) {
      Route.get('/x', home.index);
    } else {
      Route.get('x/', (DoxRequest req) => '');
    }
    Route.match(both, '/both', home.index);
  }
}
""",
        });
        expect(code, unsure('GET', '/x'));
        expect(code, full('POST', '/both'));
      });

      test(
        'helpers that call each other twice do not slow the build',
        () async {
          StringBuffer chain = StringBuffer();
          for (int i = 0; i < 30; i++) {
            chain.writeln(
              'void h$i(bool a) { if (a) { h${i + 1}(a); } else '
              '{ h${i + 1}(!a); } }',
            );
          }
          String code = await routes(<String, String>{
            'j':
                """
$chain
void h30(bool a) => Route.get('/deep', home.index);
class Web extends Router {
  void register() => h0(true);
}
""",
          });
          expect(code, full('GET', '/deep'));
        },
        timeout: const Timeout(Duration(seconds: 20)),
      );

      test('Route.prefix() in the app: no full path', () async {
        String code = await routes(<String, String>{
          'e': """
class Web extends Router {
  void register() {
    Route.prefix('moved');
    Route.get('/x', home.index);
  }
}
""",
        });
        expect(code, unsure('GET', '/x'));
      });

      test('any, match, resource and joined strings', () async {
        String code = await routes(<String, String>{
          'f': r"""
const int version = 2;
const String api = '/api';
class Web extends Router {
  void register() {
    Route.any('/any', home.index);
    Route.match(<String>['get', 'POST'], '/match', home.index);
    Route.resource('photos', home, parameter: 'photo');
    Route.get(api + '/plus', home.index);
    Route.get('/v$version' '/next', home.index);
  }
}
""",
        });
        expect(code, full('DELETE', '/any'));
        expect(code, full('GET', '/match'));
        expect(code, full('POST', '/match'));
        expect(code, full('GET', 'photos/{photo}', 'show'));
        expect(code, isNot(contains('{id}')));
        expect(code, full('GET', '/api/plus'));
        expect(code, full('GET', '/v2/next'));
      });
    });

    test('doc comment gives summary and description, class gives tag', () {
      expect(
        out,
        contains(
          _flat('''
controller: 'UserController', method: 'index',
argumentTypes: <String>['DoxRequest'],
summary: 'List users', description: 'All users, newest first.',
tags: <String>['User'],'''),
        ),
      );
      expect(
        out,
        contains(
          _flat(
            "schema: <String, dynamic>{'type': 'array', 'items': "
            "<String, dynamic>{'\\\$ref': '#/components/schemas/User'}}",
          ),
        ),
      );
    });

    test('a @Dto argument is the request body', () {
      expect(
        out,
        contains(
          _flat(
            "method: 'store', argumentTypes: <String>['CreateUser'], "
            "summary: 'Create a user', tags: <String>['User'], "
            "schema: <String, dynamic>{'\\\$ref': '#/components/schemas/CreateUser'}",
          ),
        ),
      );
    });

    test('typed path params, nullable model answer', () {
      expect(
        out,
        contains(
          _flat(
            "method: 'show', argumentTypes: <String>['DoxRequest', 'int'], "
            "tags: <String>['User'], params: <Map<String, dynamic>>["
            "<String, dynamic>{'type': 'integer'}]",
          ),
        ),
      );
    });

    test('req.validate<T>() and returned map literals', () {
      expect(
        out,
        contains(
          _flat(
            "schema: <String, dynamic>{'\\\$ref': '#/components/schemas/CreateUser'}, "
            "responses: <int, ResponseDoc>{200: ResponseDoc(description: "
            "'Successful response', schema: <String, dynamic>{'type': 'object', "
            "'properties': <String, dynamic>{'status': <String, dynamic>{'type': "
            "'string'}, 'count': <String, dynamic>{'type': 'integer'}}, "
            "'required': <dynamic>['status', 'count']})",
          ),
        ),
      );
    });

    test('lower case annotations, @Response and deprecated', () {
      expect(
        out,
        contains(
          _flat(
            "summary: 'Remove a user', tags: <String>['Admin'], "
            "deprecated: true,",
          ),
        ),
      );
      expect(out, contains(_flat("204: ResponseDoc(description: 'Deleted')")));
    });

    test('@ApiIgnore keeps only the names, private methods are left out', () {
      expect(
        out,
        contains(
          _flat(
            "method: 'secret', argumentTypes: <String>['DoxRequest'], "
            'ignore: true)',
          ),
        ),
      );
      expect(out, isNot(contains('_helper')));
      expect(out, isNot(contains('Routes')));
    });

    test('@DoxController, @Request, @Query and serializers', () {
      expect(
        out,
        contains(
          _flat(
            "method: 'me', argumentTypes: <String>['DoxRequest'], "
            "tags: <String>['Me'], "
            "schema: <String, dynamic>{'\\\$ref': '#/components/schemas/Address'}",
          ),
        ),
      );
      expect(
        out,
        contains(
          _flat(
            "'properties': <String, dynamic>{'id': <String, dynamic>{'type': "
            "'integer'}, 'name': <String, dynamic>{'type': <dynamic>['string', "
            "'null']}}",
          ),
        ),
      );
      expect(out, contains(_flat("requestIn: 'query'")));
      expect(out, contains(_flat("'Pagination': <String, dynamic>{")));
    });

    test(
      'model schema: columns, relations, morph relations, computed, hidden',
      () {
        expect(
          out,
          contains(
            _flat('''
'User': <String, dynamic>{'type': 'object', 'description': 'A person.',
'properties': <String, dynamic>{
'id': <String, dynamic>{'type': 'integer'},
'name': <String, dynamic>{'type': <dynamic>['string', 'null']},
'mail': <String, dynamic>{'type': <dynamic>['string', 'null']},
'parent': <String, dynamic>{'anyOf': <dynamic>[
<String, dynamic>{'\\\$ref': '#/components/schemas/User'},
<String, dynamic>{'type': 'null'}]},
'comments': <String, dynamic>{'type': 'array', 'items': <String, dynamic>{'\\\$ref': '#/components/schemas/User'}},
'commentable': <String, dynamic>{},
'created_at': <String, dynamic>{'type': <dynamic>['string', 'null'], 'format': 'date-time'},
'updated_at': <String, dynamic>{'type': <dynamic>['string', 'null'], 'format': 'date-time'},
'full_name': <String, dynamic>{'type': 'string'}}}'''),
          ),
        );
      },
    );

    test('model schema: visibleFields keeps only its keys', () async {
      String short = await _generate(<String, String>{
        'a|lib/short.dart': '''
import 'package:dox_core/dox_core.dart';

@DoxModel(table: 'notes')
class Note {
  List<String> get visibleFields => const <String>['id', 'title', 'body'];
  List<String> get hidden => const <String>['body'];

  @Column()
  String? title;

  @Column()
  String? body;

  @Column()
  String? secret;
}

class NoteController {
  Future<Note> show(DoxRequest req) async => Note();
}

class Routes {
  void register() {
    Route.get('/notes', (NoteController c) => c.show);
  }
}
''',
      });
      expect(
        short,
        contains(
          _flat('''
'Note': <String, dynamic>{'type': 'object',
'properties': <String, dynamic>{
'id': <String, dynamic>{'type': 'integer'},
'title': <String, dynamic>{'type': <dynamic>['string', 'null']}}}'''),
        ),
      );
    });

    test('a plain @Serialize() class: its JSON fields', () async {
      String plain = await _generate(<String, String>{
        'a|lib/info.dart': '''
import 'package:dox_core/dox_core.dart';

@Serialize()
class Info {
  final int loginCount;
  @Name('seen')
  final DateTime? lastSeen;
  final List<String> roles;
  int counter = 0;

  Info(this.loginCount, this.lastSeen, this.roles);
}

class InfoController {
  Info show(DoxRequest req) => Info(1, null, <String>[]);
}

class Routes {
  void register() {
    Route.get('/info', (InfoController c) => c.show);
  }
}
''',
      });
      expect(
        plain,
        contains(
          _flat('''
'Info': <String, dynamic>{'type': 'object',
'properties': <String, dynamic>{
'login_count': <String, dynamic>{'type': 'integer'},
'seen': <String, dynamic>{'type': <dynamic>['string', 'null'], 'format': 'date-time'},
'roles': <String, dynamic>{'type': 'array', 'items': <String, dynamic>{'type': 'string'}}},
'required': <dynamic>['login_count', 'seen', 'roles']}'''),
        ),
      );
    });

    test('dto schema: constraints, defaults, enums, nested lists', () {
      expect(
        out,
        contains(
          _flat('''
'CreateUser': <String, dynamic>{'type': 'object', 'title': 'CreateUser',
'properties': <String, dynamic>{
'name': <String, dynamic>{'type': 'string', 'minLength': 2, 'maxLength': 50},
'email': <String, dynamic>{'type': 'string', 'format': 'email'},
'bio': <String, dynamic>{'type': <dynamic>['string', 'null'], 'description': 'Short text about the user.'},
'age': <String, dynamic>{'type': 'integer', 'minimum': 18, 'maximum': 130, 'default': 18},
'role': <String, dynamic>{'type': 'string', 'title': 'Role', 'enum': <dynamic>['admin', 'user'], 'default': 'user'},
'host': <String, dynamic>{'type': 'string', 'pattern': '^(?:[a-z]+)\\\$'},
'slug': <String, dynamic>{'type': 'string', 'pattern': '^[a-zA-Z0-9_-]+\\\$'},
'first_name': <String, dynamic>{'type': <dynamic>['string', 'null']},
'addresses': <String, dynamic>{'type': 'array',
'items': <String, dynamic>{'\\\$ref': '#/components/schemas/Address'},
'minItems': 1, 'maxItems': 3}},
'required': <dynamic>['name', 'email', 'host', 'slug', 'addresses']}'''),
        ),
      );
    });

    test(
      'the your-qr routes: same paths and method names stay apart',
      () async {
        String qr = await _generate(<String, String>{'a|lib/qr.dart': _qrApp});
        for (String binding in <String>[
          "OpenApiRouteBinding('GET', 'api/links', 'LinkApiController.index', fullPath: true)",
          "OpenApiRouteBinding('DELETE', 'api/links/{id}', "
              "'LinkApiController.destroy', fullPath: true)",
          "OpenApiRouteBinding('GET', '/links', 'LinkPageController.index', fullPath: true)",
          "OpenApiRouteBinding('DELETE', '/links/{id}', "
              "'LinkPageController.destroy', fullPath: true)",
        ]) {
          expect(qr, contains(_flat(binding)));
        }
      },
    );

    test('@Security on a middleware class gives a login scheme', () async {
      String qr = await _generate(<String, String>{'a|lib/qr.dart': _qrApp});
      expect(
        qr,
        contains(
          _flat('''
security: <String, OpenApiSecurity>{
'ApiKeyAuthMiddleware': OpenApiSecurity('apiKeyAuth', <String, dynamic>{
'type': 'http', 'scheme': 'bearer', 'bearerFormat': 'API key'}),
'HeaderKeyMiddleware': OpenApiSecurity('keyHeader', <String, dynamic>{
'type': 'apiKey', 'name': 'X-Key', 'in': 'header'})}'''),
        ),
      );
    });

    test('no controllers, no file', () async {
      await testBuilder(
        buildDoxOpenApi(BuilderOptions.empty),
        <String, String>{'a|lib/a.dart': 'class A {}'},
        rootPackage: 'a',
        outputs: <String, Object>{},
      );
    });

    test('req.authorize and req.validateSchema give error answers', () async {
      String out = await _generate(<String, String>{
        'dox_auth|lib/dox_auth.dart': '''
class Gate {
  static Future<void> authorize(Object? user, String ability) async {}
}
''',
        // an app class with the same name is not the dox_auth one
        'a|lib/own_gate.dart': '''
import 'package:dox_core/dox_core.dart';

class Gate {
  static Future<void> authorize(Object? user, String ability) async {}
}

@DoxController()
class OwnGateController {
  Future<String> ownGate(DoxRequest req) async {
    await Gate.authorize(null, 'update');
    return 'ok';
  }
}
''',
        'a|lib/a.dart': """
import 'package:dox_auth/dox_auth.dart';
import 'package:dox_core/dox_core.dart';

extension GateRequest on DoxRequest {
  Future<void> authorize(String ability, [Object? subject]) async {}
}

extension GateIRequest on IDoxRequest {
  Future<void> authorize(String ability, [Object? subject]) async {}
}

@Dto()
class SavePost {
  SavePost(this.title);
  final String title;
}

class Payment {
  void authorize(int amount) {}
  void validate() {}
}

@DoxController()
class PostController {
  Future<String> update(DoxRequest req, String id) async {
    await req.authorize('update');
    return id;
  }

  @Response(403, null, description: 'Not your post')
  Future<String> destroy(DoxRequest req, String id) async {
    await req.authorize('delete');
    return id;
  }

  String search(DoxRequest req) {
    req.validateSchema(<String, dynamic>{});
    return 'ok';
  }

  String filter(DoxRequest req) {
    req.validate<Object>();
    return 'ok';
  }

  @Response(422, null, description: 'Bad filter')
  String custom(DoxRequest req) {
    req.validateSchema(<String, dynamic>{});
    return 'ok';
  }

  Future<String> plain(IDoxRequest req) async {
    await req.authorize('update');
    req.validateSchema(<String, dynamic>{});
    return 'ok';
  }

  String save(DoxRequest req) {
    req.validate<SavePost>();
    return 'ok';
  }

  Future<String> gate(DoxRequest req) async {
    await Gate.authorize(null, 'update');
    return 'ok';
  }

  @Response(403, null, description: 'Not your post')
  Future<String> gateCustom(DoxRequest req) async {
    await Gate.authorize(null, 'update');
    return 'ok';
  }

  String pay(DoxRequest req) {
    Payment()
      ..authorize(5)
      ..validate();
    Payment().authorize(5);
    Payment().validate();
    return 'ok';
  }
}
""",
      });
      String error =
          "schema: <String, dynamic>{'type': 'object', 'properties': "
          "<String, dynamic>{'code': <String, dynamic>{'type': 'string'}, "
          "'message': <String, dynamic>{'type': 'string'}}})";
      String invalid =
          "422: ResponseDoc(description: 'Validation failed', schema: "
          "<String, dynamic>{'\\\$ref': '#/components/schemas/ValidationError'})";
      String operation(String method) {
        int start = out.indexOf("method:'$method'");
        int end = out.indexOf('OpenApiOperation(', start);
        return out.substring(start, end < 0 ? out.length : end);
      }

      String update = operation('update');
      expect(
        update,
        contains(
          _flat("401: ResponseDoc(description: 'Not logged in', $error"),
        ),
      );
      expect(
        update,
        contains(_flat("403: ResponseDoc(description: 'Not allowed', $error")),
      );

      /// `@Response(403, ...)` wins, the 401 is still added
      String destroy = operation('destroy');
      expect(
        destroy,
        contains(_flat("403: ResponseDoc(description: 'Not your post')")),
      );
      expect(destroy, isNot(contains('Notallowed')));
      expect(destroy, contains('401:ResponseDoc('));

      expect(operation('search'), contains(_flat(invalid)));
      expect(operation('filter'), contains(_flat(invalid)));

      String custom = operation('custom');
      expect(
        custom,
        contains(_flat("422: ResponseDoc(description: 'Bad filter')")),
      );
      expect(custom, isNot(contains('ValidationError')));

      /// an `IDoxRequest` argument works like a `DoxRequest`
      String plain = operation('plain');
      expect(plain, contains('401:ResponseDoc('));
      expect(plain, contains('403:ResponseDoc('));
      expect(plain, contains(_flat(invalid)));

      /// with a request class, dox_core adds the 422, not the builder
      String save = operation('save');
      expect(save, contains('#/components/schemas/SavePost'));
      expect(save, isNot(contains('422:')));

      /// the static `Gate.authorize` of dox_auth gives 403 only
      String gate = operation('gate');
      expect(
        gate,
        contains(_flat("403: ResponseDoc(description: 'Not allowed', $error")),
      );
      expect(gate, isNot(contains('401:')));
      String gateCustom = operation('gateCustom');
      expect(
        gateCustom,
        contains(_flat("403: ResponseDoc(description: 'Not your post')")),
      );
      expect(gateCustom, isNot(contains('Notallowed')));

      /// an app class named `Gate` adds nothing
      expect(operation('ownGate'), isNot(contains('403:')));

      /// `authorize` and `validate` of another class add nothing
      String pay = operation('pay');
      expect(pay, isNot(contains('401:')));
      expect(pay, isNot(contains('403:')));
      expect(pay, isNot(contains('422:')));
    });

    test('routes with a prefixed dox_core import are found', () async {
      String out = await _generate(<String, String>{
        'a|lib/a.dart': '''
import 'package:dox_core/dox_core.dart' as dox;

class PingController {
  /// Ping
  String ping(dox.DoxRequest req) => 'pong';
}

class ApiRouter extends dox.Router {
  void register() {
    dox.Route.get('/ping', (PingController c) => c.ping);
    dox.Route.group('v1', () {
      dox.Route.get('again', (PingController c) => c.ping);
    });
  }
}
''',
      });
      expect(
        out,
        contains(
          _flat(
            "OpenApiRouteBinding('GET', '/ping', 'PingController.ping', fullPath: true)",
          ),
        ),
      );
      expect(
        out,
        contains(
          _flat(
            "OpenApiRouteBinding('GET', '/v1/again', 'PingController.ping', fullPath: true)",
          ),
        ),
      );
    });

    test('an app class named Route or Summary is not a Dox one', () async {
      String out = await _generate(<String, String>{
        'a|lib/a.dart': '''
import 'package:dox_core/dox_core.dart' hide Route;

class Route {
  static void get(String path, dynamic c) {}
}

class Summary {
  const Summary(this.text);
  final String text;
}

@DoxController()
class PingController {
  @Summary('not this')
  String ping(DoxRequest req) => 'pong';
}

class OtherController {
  String other(DoxRequest req) => '';
}

void register() {
  Route.get('/other', (OtherController c) => c.other);
}
''',
      });
      expect(out, contains(_flat("controller: 'PingController'")));
      expect(out, isNot(contains('notthis')));
      expect(out, isNot(contains('OtherController')));
    });

    test('files are read in path order, generated files are skipped', () async {
      String out = await _generate(<String, String>{
        'a|lib/b.dart': '''
import 'package:dox_core/dox_core.dart';
@DoxController()
class BController {
  String b(DoxRequest req) => '';
}
''',
        'a|lib/a.dart': '''
import 'package:dox_core/dox_core.dart';
@DoxController()
class AController {
  String a(DoxRequest req) => '';
}
''',
        'a|lib/old.g.dart': '''
import 'package:dox_core/dox_core.dart';
@DoxController()
class OldController {
  String old(DoxRequest req) => '';
}
''',
      });
      int a = out.indexOf("controller:'AController'");
      int b = out.indexOf("controller:'BController'");
      expect(a, greaterThanOrEqualTo(0));
      expect(b, greaterThan(a));
      expect(out, isNot(contains('OldController')));
    });

    test('two controllers with one name stop the build', () async {
      String controller(String method) =>
          '''
import 'package:dox_core/dox_core.dart';
@DoxController()
class UserController {
  String $method(DoxRequest req) => '';
}
''';
      TestBuilderResult result = await testBuilder(
        buildDoxOpenApi(BuilderOptions.empty),
        <String, String>{
          'dox_annotation|lib/dox_annotation.dart': '''
export 'src/dox_model.dart';
export 'src/openapi_annotation.dart';
''',
          'dox_annotation|lib/src/dox_model.dart': _annotationFile(
            'dox_model.dart',
          ),
          'dox_annotation|lib/src/openapi_annotation.dart': _annotationFile(
            'openapi_annotation.dart',
          ),
          'dox_core|lib/dox_core.dart': '''
export 'package:dox_annotation/dox_annotation.dart';
class DoxRequest {}
''',
          'a|lib/a.dart': controller('a'),
          'a|lib/b.dart': controller('b'),
        },
        rootPackage: 'a',
      );
      expect(result.succeeded, isFalse);
      expect(
        result.errors.join(),
        contains('Two controllers are named UserController'),
      );
    });

    test('two schema classes with one name stop the build', () async {
      String model = '''
import 'package:dox_core/dox_core.dart';
@DoxModel()
class User {}
''';
      TestBuilderResult result = await testBuilder(
        buildDoxOpenApi(BuilderOptions.empty),
        <String, String>{
          'dox_annotation|lib/dox_annotation.dart': '''
export 'src/dox_model.dart';
export 'src/openapi_annotation.dart';
''',
          'dox_annotation|lib/src/dox_model.dart': _annotationFile(
            'dox_model.dart',
          ),
          'dox_annotation|lib/src/openapi_annotation.dart': _annotationFile(
            'openapi_annotation.dart',
          ),
          'dox_core|lib/dox_core.dart': '''
export 'package:dox_annotation/dox_annotation.dart';
class DoxRequest {}
''',
          'a|lib/a.dart': model,
          'a|lib/b.dart': model,
          'a|lib/c.dart': '''
import 'package:dox_core/dox_core.dart';
import 'a.dart' as a;
import 'b.dart' as b;
@DoxController()
class UserController {
  a.User one(DoxRequest req) => a.User();
  b.User two(DoxRequest req) => b.User();
}
''',
        },
        rootPackage: 'a',
      );
      expect(result.succeeded, isFalse);
      expect(result.errors.join(), contains('Two classes are named User'));
    });

    group('answers read from the code |', () {
      late String out;

      setUpAll(() async {
        out = await _generate(<String, String>{
          'a|lib/models.dart': _models,
          'a|lib/answers.dart': _answers,
          'dox_orm|lib/page.dart': _page,
        });
      });

      /// the `responses:` of one method
      String responses(String method) {
        int start = out.indexOf("method:'$method'");
        expect(start, greaterThan(0), reason: method);
        int from = out.indexOf('responses:', start);
        int end = out.indexOf('OpenApiOperation(', start);
        int routes = out.indexOf('routes:<OpenApiRouteBinding>', start);
        return out.substring(from, end < 0 ? routes : end);
      }

      String schema(String text, [int status = 200]) {
        return _flat(
          "$status: ResponseDoc(description: 'Successful response', "
          'schema: $text)',
        ).replaceAll('{', '<String,dynamic>{');
      }

      String object(String properties, String required, [String more = '']) {
        return "{'type': 'object', 'properties': {$properties}, "
            "'required': <dynamic>[$required]$more}";
      }

      const String user = r"{'\$ref': '#/components/schemas/User'}";
      const String text = "{'type': 'string'}";
      const String integer = "{'type': 'integer'}";
      const String boolean = "{'type': 'boolean'}";
      const String open = ", 'additionalProperties': true";
      const String bare = "{'type': 'object'}";

      void has(String method, String expected, [int status = 200]) {
        expect(
          responses(method),
          contains(schema(expected, status)),
          reason: method,
        );
      }

      test('a typed page, a page from toJson() and a bare page', () {
        has('page', r"{'\$ref': '#/components/schemas/Pagination_User'}");
        has('rows', r"{'\$ref': '#/components/schemas/Pagination'}");
        has('cursor', r"{'\$ref': '#/components/schemas/CursorPage_User'}");
        String page = object(
          "'next': {'type': <dynamic>['string', 'null']}, "
              "'data': {'type': 'array', 'items': $user}",
          "'next', 'data'",
        );
        expect(
          out,
          contains(
            _flat("'CursorPage_User': $page")
                .replaceAll('{', '<String,dynamic>{'),
          ),
        );
      });

      test('response(...) keeps the type and the status', () {
        has('created', user, 201);
        expect(responses('created'), isNot(contains('200:')));
        has('constStatus', user, 202);
        has(
          'serialized',
          "{'type': 'array', 'items': "
              "${object("'id': $integer, 'name': {'type': <dynamic>['string', 'null']}", "'id', 'name'")}}",
          201,
        );
      });

      test('a file is binary', () {
        has('file', "{'type': 'string', 'format': 'binary'}");
        has('stream', "{'type': 'string', 'format': 'binary'}");
      });

      test('a call is followed, @Response(200, Map) gets the keys', () {
        String login = object(
          "'token': $text, 'user': $user",
          "'token', 'user'",
        );
        has('login', login);
        has('annotated', login);
      });

      test('writes into a local map and list', () {
        has(
          'local',
          object(
            "'id': $integer, 'note': $text, 'late': $boolean",
            "'id', 'note'",
          ),
        );
        has(
          'items',
          "{'type': 'array', 'items': ${object("'name': $text", "'name'")}}",
        );
      });

      test('keys that are not sure are optional or open', () {
        has('maybe', object("'id': $integer, 'name': $text", "'id'"));
        has('spread', object("'id': {}, 'ok': $boolean", "'id', 'ok'", open));
        has(
          'branches',
          "{'anyOf': <dynamic>[${object("'a': $integer", "'a'")}, "
              "${object("'b': $text", "'b'")}]}",
        );
      });

      test('nothing is told when the code is not clear', () {
        // given to a function that can change it
        has('escapes', bare);
        // a nested write: `data['user']['name'] = 1`
        has('nested', bare);
        // no body to read
        has('abstractCall', bare);
        // the container can give the class that extends it
        has('replaced', bare);
        // a loop of calls
        has('endless', bare);
        // `Map<String, bool>` is an explicit type
        has('explicit', "{'type': 'object', 'additionalProperties': $boolean}");
        // the status is not a constant
        expect(responses('anyStatus'), isNot(contains('schema')));
      });
    });

    group('answers with an exact type |', () {
      late String out;

      setUpAll(() async {
        out = await _generate(<String, String>{
          'a|lib/models.dart': _models,
          'a|lib/exact.dart': _exact,
        });
      });

      const String item =
          "{'type': 'object', 'properties': {'id': {'type': 'integer'}}, "
          "'required': <dynamic>['id']}";
      const String list = "{'type': 'array', 'items': $item}";
      const String choice =
          "{'anyOf': <dynamic>[$item, $list, {'type': 'null'}]}";

      /// the `responses:` of [method] are exactly [schema], or a body with
      /// no schema
      void has(String method, String? schema, [int status = 200]) {
        int start = out.indexOf("method:'$method'");
        expect(start, greaterThan(0), reason: method);
        String more = schema == null
            ? ''
            : ', schema: ${schema.replaceAll('{', '<String,dynamic>{')}';
        String expected = _flat(
          'responses: <int, ResponseDoc>{$status: ResponseDoc('
          "description: 'Successful response'$more)}",
        );
        expect(
          out.substring(out.indexOf('responses:', start)),
          startsWith(expected),
          reason: method,
        );
      }

      test('a serializer gives an object or a list, as it was made', () {
        has('one', item);
        has(
          'maybeOne',
          item.replaceFirst("'object'", "<dynamic>['object', 'null']"),
        );
        has('variable', list);
        has('called', list);
        has(
          'inMap',
          "{'type': 'object', 'properties': {'users': $list}, "
              "'required': <dynamic>['users']}",
        );
        has('json', list);
        has('viewer', list);
      });

      test('a serializer with data that is not known can be all', () {
        has('unknown', choice);
      });

      test('a convert() that can not be read is not the model', () {
        has('raw', "{'type': 'object'}");
      });

      test('an answer that can be null says so', () {
        const String nullable =
            "{'type': <dynamic>['object', 'null'], "
            "'properties': {'a': {'type': 'integer'}}, "
            "'required': <dynamic>['a']}";
        has('bare', nullable);
        has('stopped', nullable);
        has(
          'closure',
          "{'type': 'object', 'properties': {'items': {'type': 'array', "
              "'items': {'type': <dynamic>['object', 'null'], "
              "'properties': {'i': {'type': 'integer'}}, "
              "'required': <dynamic>['i']}}}, 'required': <dynamic>['items']}",
        );
      });

      test('a function in a function is read when it is called', () {
        has('local', item);
        has('notCalled', null);
      });

      test('a 204 has no body', () {
        has('empty', null, 204);
        has('emptyDoc', null, 204);
      });

      test('an enum gives its toJson(), in a @Dto its name', () {
        has('level', "{'type': 'integer'}");
        has('dtoLevel', r"{'\$ref': '#/components/schemas/HasLevel'}");
        expect(
          out,
          contains(
            _flat(
              "'level': {'type': 'string', 'title': 'Level', 'enum': <dynamic>['low']}",
            ).replaceAll('{', '<String,dynamic>{'),
          ),
        );
      });

      test('an app class named Pagination is read like any class', () {
        const String rows =
            r"'rows': {'type': 'array', "
            r"'items': {'\$ref': '#/components/schemas/User'}}";
        has('ownPage', r"{'\$ref': '#/components/schemas/Pagination_User'}");
        expect(
          out,
          contains(
            _flat(
              "'Pagination_User': {'type': 'object', 'properties': {$rows}, "
              "'required': <dynamic>['rows']}",
            ).replaceAll('{', '<String,dynamic>{'),
          ),
        );
        has(
          'added',
          "{'type': 'object', 'properties': {$rows, "
              "'price': {'type': 'string'}}, "
              "'required': <dynamic>['rows', 'price']}",
        );
      });
    });

    group('answers that are not the Dart type |', () {
      late String out;

      setUpAll(() async {
        out = await _generate(<String, String>{
          'a|lib/sent.dart': _sent,
          'shared|lib/shared.dart': _shared,
        });
      });

      String code(String text) {
        return _flat(text).replaceAll('{', '<String,dynamic>{');
      }

      /// the answer of [method] has exactly [schema], or no schema
      void has(String method, String? schema) {
        int start = out.indexOf("method:'$method'");
        expect(start, greaterThan(0), reason: method);
        String more = schema == null ? '' : ', schema: $schema';
        expect(
          out.substring(out.indexOf('responses:', start)),
          startsWith(
            code(
              "responses: <int, ResponseDoc>{200: ResponseDoc("
              "description: 'Successful response'$more)",
            ).replaceFirst('<String,dynamic>', ''),
          ),
          reason: method,
        );
      }

      /// the schema with [name] has exactly [properties]
      void component(String name, String properties) {
        expect(out, contains(code("'$name': {'type': 'object', $properties")));
      }

      const String bare = "{'type': 'object'}";

      test('a column with a cast or a beforeSave', () {
        has('item', r"{'\$ref': '#/components/schemas/Item'}");
        const String names =
            "{'type': <dynamic>['string', 'null'], 'title': 'Level', "
            "'enum': <dynamic>['low', 'high']}";
        component(
          'Item',
          "'properties': {'id': {'type': 'integer'}, "
              "'meta': {'type': <dynamic>['object', 'null'], "
              "'additionalProperties': {'type': 'integer'}}, "
              "'tags': {'type': <dynamic>['array', 'null'], "
              "'items': {'type': 'string'}}, "
              "'place': {'type': <dynamic>['integer', 'null']}, "
              "'level': $names, 'plain': $names, "
              r"'own': {'anyOf': <dynamic>["
              r"{'\$ref': '#/components/schemas/Own_Json'}, "
              "{'type': 'null'}]}, "
              "'csv': {}, 'flag': {}, 'joins': {}}",
        );
      });

      test('a @Dto or a model with its own JSON', () {
        has('own', r"{'\$ref': '#/components/schemas/Own_Json'}");
        component(
          'Own_Json',
          "'properties': {'id': {'type': 'string'}, "
              "'more': {'type': 'boolean'}}, "
              "'required': <dynamic>['id', 'more']}",
        );
        // the request, and a field of another @Dto, use the fields
        expect(
          out,
          contains(code(r"schema: {'\$ref': '#/components/schemas/Own'}")),
        );
        component(
          'Own',
          "'title': 'Own', 'properties': {'id': {'type': 'integer'}}",
        );
        component(
          'Holder',
          "'title': 'Holder', "
              r"'properties': {'own': {'\$ref': '#/components/schemas/Own'}}",
        );
        has('over', r"{'\$ref': '#/components/schemas/Over_Json'}");
        component('Over_Json', "'properties': {'price': {'type': 'string'}}");
        has('mapped', null);
      });

      test('a class with a writeJson()', () {
        has('writer', null);
      });

      test('a serializer of a type that can be null converts null', () {
        has(
          'nullItem',
          "{'type': 'object', "
              "'properties': {'v': {'type': <dynamic>['integer', 'null']}}, "
              "'required': <dynamic>['v']}",
        );
      });

      test('a class of a package that another class extends', () {
        has('event', bare);
        has('click', bare);
        has('plan', r"{'\$ref': '#/components/schemas/Plan'}");
      });

      test('a map that is changed through another name', () {
        for (String method in <String>[
          'inLoop',
          'chosen',
          'orElse',
          'inside',
        ]) {
          has(method, bare);
        }
        has(
          'castList',
          "{'type': 'object', 'properties': {'l': {'type': 'array', "
              "'items': {}}}, 'required': <dynamic>['l']}",
        );
      });

      test('a map that is only read through another name keeps its type', () {
        const String known =
            "{'type': 'object', 'properties': {'in': {'type': 'object', "
            "'properties': {'a': {'type': 'integer'}}, "
            "'required': <dynamic>['a']}, 'b': {'type': 'string'}}, "
            "'required': <dynamic>['in', 'b']}";
        has('readOnly', known);
        has('answered', known);
        has('inClosure', "{'type': 'array', 'items': $known}");
      });
    });

    test('classes that all point to each other build fast', () async {
      Stopwatch watch = Stopwatch()..start();
      String out = await _generate(<String, String>{
        'a|lib/circle.dart': _circle(10),
      });
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      expect(out.length, lessThan(200000));
      for (int i = 0; i < 10; i++) {
        expect(out, contains("'C$i':<String,dynamic>{'type':'object'"));
      }
      expect(
        out,
        contains(
          r"'c9':<String,dynamic>{'anyOf':<dynamic>[<String,dynamic>{"
          r"'\$ref':'#/components/schemas/C9'},<String,dynamic>{"
          r"'type':'null'}]}",
        ),
      );
    }, timeout: const Timeout(Duration(seconds: 60)));

    test(
      'a class that is only found in code does not stop the build',
      () async {
        String model(String column) =>
            '''
import 'package:dox_core/dox_core.dart';
@DoxModel()
class User {
  @Column()
  String? $column;
}
class Money {
  Map<String, dynamic> toJson() => <String, dynamic>{'$column': 1};
}
''';
        String out = await _generate(<String, String>{
          'a|lib/a.dart': model('first'),
          'a|lib/b.dart': model('second'),
          'a|lib/c.dart': '''
import 'package:dox_core/dox_core.dart';
import 'a.dart' as a;
import 'b.dart' as b;
@DoxController()
class UserController {
  dynamic hidden() => <String, dynamic>{'user': b.User()};
  dynamic money() => <Object>[a.Money(), b.Money()];
  a.User show() => a.User();
}
''',
        });
        expect(out, contains(_flat("'user': <String,dynamic>{}")));
        expect(out, contains("'User':<String,dynamic>{"));
        expect(out, contains("'first':<String,dynamic>{'type'"));
        expect(out, isNot(contains("'second':<String,dynamic>{'type':<")));
        // no name, but still the right keys
        expect(out, isNot(contains("'Money':")));
        expect(out, contains("'second':<String,dynamic>{'type':'integer'}"));
      },
    );
  });

  group('DoxOpenApiBuilder | path params and enums |', () {
    late String out;

    setUpAll(() async {
      out = await _generate(<String, String>{
        'a|lib/shop.dart': r"""
import 'package:dox_core/dox_core.dart';

@DoxModel()
class Blog {}

@DoxModel(primaryKeyType: String)
class Token {}

class Coupon {}

@Inject()
class Mailer {}

class Boot extends Router {}

enum ItemKind { book, game }

@Dto()
class CreateItem {
  final ItemKind kind;
  const CreateItem({required this.kind});
}

@DoxController()
class ShopController {
  String show(DoxRequest req, Blog blog) => '';
  String token(Token token) => '';
  String coupon(Mailer mailer, Coupon coupon) => '';
  String setup(Boot boot, Coupon coupon) => '';
  String store(CreateItem item) => '';
}
""",
      });
    });

    String params(String method, String types, String schema) {
      return _flat(
        "method: '$method', argumentTypes: <String>[$types], "
        "tags: <String>['Shop'], params: <Map<String, dynamic>>["
        '<String, dynamic>{$schema}]',
      );
    }

    test('a model param has the type of the primary key of the model', () {
      expect(
        out,
        contains(
          params(
            'show',
            "'DoxRequest', 'Blog'",
            "'type': 'integer', 'x-dox-arg': 'Blog', 'x-dox-model': true",
          ),
        ),
      );
      expect(
        out,
        contains(
          params(
            'token',
            "'Token'",
            "'type': 'string', 'x-dox-arg': 'Token', 'x-dox-model': true",
          ),
        ),
      );
    });

    test('a bound class is a string, a container class is not a param', () {
      const String coupon = "'type': 'string', 'x-dox-arg': 'Coupon'";
      expect(out, contains(params('coupon', "'Mailer', 'Coupon'", coupon)));
      expect(out, contains(params('setup', "'Boot', 'Coupon'", coupon)));
    });

    test('an enum has the name of the enum', () {
      expect(
        out,
        contains(
          _flat(
            "'kind': <String, dynamic>{'type': 'string', 'title': 'ItemKind', "
            "'enum': <dynamic>['book', 'game']}",
          ),
        ),
      );
    });
  });
}
