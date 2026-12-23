import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/http_controller_handler.dart';
import 'package:dox_core/openapi/openapi_route_reader.dart';
import 'package:dox_core/router/route_data.dart';
import 'package:test/test.dart';

import '../../utils/test_app_key.dart';

class Post {}

class Comment {}

class User {}

/// registered in a provider's `setup()`: `dox_builder` does not know it, and
/// the container does not have it when `dox describe` makes the docs
class Clock {}

class PostController {
  String comment(Comment comment) => '';
  String post(Post post, String lang) => '';
  String both(Comment comment, Post post) => '';
  String other(Post post, Comment comment) => '';
  String user(User user) => '';
  String clock(Clock clock, int id) => '';
}

/// what `dox_builder` writes for each class argument
const Map<String, dynamic> _post = <String, dynamic>{
  'type': 'integer',
  'x-dox-arg': 'Post',
  'x-dox-model': true,
};
const Map<String, dynamic> _comment = <String, dynamic>{
  'type': 'string',
  'format': 'uuid',
  'x-dox-arg': 'Comment',
  'x-dox-model': true,
};
const Map<String, dynamic> _user = <String, dynamic>{
  'type': 'integer',
  'x-dox-arg': 'User',
  'x-dox-model': true,
};
const Map<String, dynamic> _clock = <String, dynamic>{
  'type': 'string',
  'x-dox-arg': 'Clock',
};
const Map<String, dynamic> _text = <String, dynamic>{'type': 'string'};
const Map<String, dynamic> _int = <String, dynamic>{'type': 'integer'};

const Map<String, Object> _postKey = <String, Object>{'type': 'integer'};
const Map<String, Object> _commentKey = <String, Object>{
  'type': 'string',
  'format': 'uuid',
};

void main() {
  PostController controller = PostController();

  setUp(() {
    Dox().initialize(AppConfig(appKey: testAppKey));
    Dox().ioc.bindModel<Post>((String id) => Post());
    Dox().ioc.bindModel<Comment>((String id) => Comment());
    Dox().ioc.bindModel<User>((String id) => User());
    Route().setRoutes(<RouteData>[]);
    Route().bindings.clear();
  });

  tearDown(() {
    Route().setRoutes(<RouteData>[]);
    Route().bindings.clear();
  });

  /// the param schemas of the docs, and the arg params of the server.
  /// [served] adds what only a started app has in the container.
  (Map<String, Object>, List<String?>) read(
    String path,
    String method,
    Function action,
    List<String> argumentTypes,
    List<Map<String, dynamic>> params, {
    void Function()? served,
  }) {
    Route.get(path, action);
    RouteData route = Route().routes.last;
    OpenApiRouteReader reader = OpenApiRouteReader(
      OpenApiConfig(
        registry: OpenApiRegistry(
          operations: <OpenApiOperation>[
            OpenApiOperation(
              controller: 'PostController',
              method: method,
              argumentTypes: argumentTypes,
              params: params,
            ),
          ],
          routes: <OpenApiRouteBinding>[
            OpenApiRouteBinding('GET', path, 'PostController.$method'),
          ],
        ),
      ),
    );
    Map<String, Object> docs = reader.read(route)!.params;
    served?.call();
    return (
      docs,
      <String?>[
        for (ControllerArg arg in ControllerPlan.of(action, route).args)
          arg.param,
      ],
    );
  }

  test('a model takes the param with its name', () {
    var (Map<String, Object> docs, List<String?> args) = read(
      'posts/{post}/comments/{comment}',
      'comment',
      controller.comment,
      <String>['Comment'],
      <Map<String, dynamic>>[_comment],
    );
    expect(args, <String>['comment']);
    expect(docs, <String, Object>{'comment': _commentKey});
  });

  test('the other arguments take the other params', () {
    var (Map<String, Object> docs, List<String?> args) = read(
      'lang/{lang}/posts/{post}',
      'post',
      controller.post,
      <String>['Post', 'String'],
      <Map<String, dynamic>>[_post, _text],
    );
    expect(args, <String>['post', 'lang']);
    expect(docs, <String, Object>{'post': _postKey, 'lang': _text});
  });

  test('two models in another order than the path', () {
    var (Map<String, Object> docs, List<String?> args) = read(
      'posts/{post}/comments/{comment}',
      'both',
      controller.both,
      <String>['Comment', 'Post'],
      <Map<String, dynamic>>[_comment, _post],
    );
    expect(args, <String>['comment', 'post']);
    expect(docs, <String, Object>{'comment': _commentKey, 'post': _postKey});
  });

  test('models with params of other names go in order', () {
    var (Map<String, Object> docs, List<String?> args) = read(
      'a/{first}/b/{second}',
      'other',
      controller.other,
      <String>['Post', 'Comment'],
      <Map<String, dynamic>>[_post, _comment],
    );
    expect(args, <String>['first', 'second']);
    expect(docs, <String, Object>{'first': _postKey, 'second': _commentKey});
  });

  test('a param with Route.bind is text, also for a model', () {
    Route.bind<User>('user', (String slug) => User());
    var (Map<String, Object> docs, List<String?> args) = read(
      'users/{user}',
      'user',
      controller.user,
      <String>['User'],
      <Map<String, dynamic>>[_user],
    );
    expect(args, <String>['user']);
    expect(docs, <String, Object>{'user': _text});
  });

  test('a class that only a provider registers is no param', () {
    var (Map<String, Object> docs, List<String?> args) = read(
      'clocks/{id}',
      'clock',
      controller.clock,
      <String>['Clock', 'int'],
      <Map<String, dynamic>>[_clock, _int],
      served: () => Dox().ioc.instance<Clock>(Clock()),
    );
    expect(args, <String>['', 'id']);
    expect(docs, <String, Object>{'id': _int});
  });

  test('a file of an older builder matches by position', () {
    var (Map<String, Object> docs, _) = read(
      'posts/{post}/comments/{comment}',
      'comment',
      controller.comment,
      <String>['Comment'],
      <Map<String, dynamic>>[_text],
    );
    expect(docs, <String, Object>{'post': _text});
  });
}
