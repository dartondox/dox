import 'dart:io';

import 'package:build/build.dart';
import 'package:build_test/build_test.dart';
import 'package:dox_builder/dox_builder.dart';
import 'package:test/test.dart';

/// a small copy of dox_core: the Serializer and the `@Name` that the
/// generator finds by name, in a dox library.
const String _core = '''
export 'package:dox_annotation/dox_annotation.dart';

class Name {
  const Name(this.key);
  final String key;
}

class Serializer<T> {
  Serializer(dynamic data);
  Map<String, dynamic> convert(T m) => <String, dynamic>{};
  dynamic toJson() => null;
  static List<T>? listOf<T>(Serializer<T> serializer) => null;
  static bool hasItem(Serializer<Object?> serializer) => false;
  static T itemOf<T>(Serializer<T> serializer) => throw 0;
}
class IocContainer {}
class Dto {
  const Dto();
}
''';

Map<String, String> _sources(
  String source, {
  Map<String, String> files = const <String, String>{},
  bool block = false,
}) {
  String annotation(String name) {
    return File('../dox-annotation/lib/src/$name').readAsStringSync();
  }

  return <String, String>{
    'dox_annotation|lib/dox_annotation.dart': '''
export 'src/json_writer.dart';
export 'src/serialize.dart';
''',
    'dox_annotation|lib/src/json_writer.dart': annotation('json_writer.dart'),
    'dox_annotation|lib/src/serialize.dart': annotation('serialize.dart'),
    'dox_core|lib/dox_core.dart': block
        ? '$_core\nabstract interface class JsonBlockWriter '
              'implements JsonWriter {}\n'
        : _core,
    ...files,
    'a|lib/a.dart':
        '''
import 'package:dox_core/dox_core.dart';
${_imports(source)}
part 'a.g.dart';

${_body(source)}
''',
  };
}

/// the import lines of [source], to put above the part line
String _imports(String source) {
  return source
      .split('\n')
      .where((String line) => line.startsWith('import '))
      .join('\n');
}

String _body(String source) {
  return source
      .split('\n')
      .where((String line) => !line.startsWith('import '))
      .join('\n');
}

/// The generated part of [source], and the build logs. [files] are more
/// files of the app; each one with `@Serialize` gets its own part. With
/// [block], the dox_core of the app has `JsonBlockWriter`.
Future<(String, String)> _generate(
  String source, {
  Map<String, String> files = const <String, String>{},
  bool block = false,
}) async {
  String output = '';
  List<String> logs = <String>[];
  await testBuilder(
    buildDoxModel(BuilderOptions.empty),
    _sources(source, files: files, block: block),
    rootPackage: 'a',
    onLog: (log) => logs.add(log.message),
    outputs: <String, Object>{
      for (String file in files.keys)
        if (files[file]!.contains('@Serialize'))
          file.replaceFirst('.dart', '.dox_model_generator.g.part'): anything,
      'a|lib/a.dox_model_generator.g.part': decodedMatches(
        predicate<String>((String text) {
          output = text;
          return true;
        }),
      ),
    },
  );
  return (output, logs.join('\n'));
}

/// The generated `container.g.dart` of [source], and the build logs.
Future<(String, String)> _container(
  String source, {
  Map<String, String> files = const <String, String>{},
}) async {
  String output = '';
  List<String> logs = <String>[];
  await testBuilder(
    buildDoxContainer(BuilderOptions.empty),
    _sources(source, files: files),
    rootPackage: 'a',
    onLog: (log) => logs.add(log.message),
    outputs: <String, Object>{
      'a|lib/generated/container.g.dart': decodedMatches(
        predicate<String>((String text) {
          output = text;
          return true;
        }),
      ),
    },
  );
  return (output, logs.join('\n'));
}

/// [text] with no white space, to compare code
String _flat(String text) => text.replaceAll(RegExp(r'\s+'), '');

const String _models = '''
class Tag {
  Tag(this.name);
  final String? name;
}

class Post {
  Post(this.title, this.tags);
  final String title;
  final List<Tag> tags;
}

class User implements JsonWritable {
  User(this.name, this.createdAt, this.score, this.posts);
  final String name;
  final DateTime createdAt;
  final int score;
  final List<Post> posts;
  @override
  void writeJson(JsonWriter writer) {}
}
''';

/// one serializer with a body of [body]
String _post(String name, String body) {
  return '''
$_models
@Serialize()
class $name extends Serializer<Post> {
  $name(super.data);

  @override
  Map<String, dynamic> convert(Post m) {
    $body
  }
}
''';
}

void main() {
  group('@Serialize() serializer', () {
    test('the template of make:serializer writes {}', () async {
      final (String out, String logs) = await _generate('''
$_models
@Serialize()
class PostSerializer extends Serializer<Post> {
  PostSerializer(super.data);

  @override
  Map<String, dynamic> convert(Post m) {
    return <String, dynamic>{};
  }
}
''');
      expect(logs, isNot(contains('@Serialize()')));
      String flat = _flat(out);
      expect(
        flat,
        contains(_flat("static final JsonRun _end = JsonRun('{}');")),
      );
      expect(
        flat,
        contains(
          _flat('''
void \$writePostSerializer\$item(Post m, JsonWriter writer) {
  writer.run(_\$PostSerializerWriter._end);
}'''),
        ),
      );
      expect(
        flat,
        contains(
          _flat(
            'const SerializeWriter \$PostSerializerWriter = '
            '_\$PostSerializerWriter();',
          ),
        ),
      );
    });

    test('with the JsonBlockWriter of dox_core: keys are numbers', () async {
      const String source =
          '''
$_models
@Serialize()
class PostSerializer extends Serializer<Post> {
  PostSerializer(super.data);

  @override
  Map<String, dynamic> convert(Post m) {
    int at = m.tags.length;
    return <String, dynamic>{
      'title': m.title,
      'count': at,
      'many': at > 1,
      'half': at / 2,
    };
  }
}
''';
      final (String out, String logs) = await _generate(source, block: true);
      expect(logs, isNot(contains('@Serialize()')));
      // the local `at` of convert() keeps its name
      expect(
        _flat(out),
        contains(
          _flat(r'''
int at = m.tags.length;
if (writer is JsonBlockWriter) {
  int atValue = writer.begin();
  writer.word(atValue, 0x22656c746974227b);
'''),
        ),
      );
      expect(_flat(out), contains('atValue=writer.putInt(atValue,at);'));
      expect(
        _flat(out),
        contains(
          'writer.end(atValue);writer.value(at/2);atValue=writer.begin();',
        ),
      );

      // an older dox_core: the same code with no block
      final (String old, _) = await _generate(source);
      expect(old, isNot(contains('JsonBlockWriter')));
      String flat = _flat(out);
      int from = flat.indexOf('if(writerisJsonBlockWriter){');
      const String end = 'writer.end(atValue);return;}';
      int to = flat.indexOf(end, from) + end.length;
      expect(flat.replaceRange(from, to, ''), _flat(old));
    });

    test('locals, members, a nested map and a nested serializer', () async {
      final (String out, String logs) = await _generate('''
$_models
@Serialize()
class UserInfo extends Serializer<User> {
  UserInfo(super.data);

  static const String top = 'top';
  String get prefix => '#';

  @override
  Map<String, dynamic> convert(User m) {
    bool recent = m.createdAt.isAfter(DateTime.utc(2024));
    return <String, dynamic>{
      'data': m,
      'active': recent,
      'label': m.score > 10 ? top : 'normal',
      'name': '\$prefix\${m.name}',
      'tags': m.posts.map(_title).toList(),
      'rating': <String, dynamic>{'score': m.score, 'half': m.score / 2},
      'posts': PostSerializer(m.posts),
      'me': this,
    };
  }

  String _title(Post p) => p.title;
}

@Serialize()
class PostSerializer extends Serializer<Post> {
  PostSerializer(super.data);

  @override
  Map<String, dynamic> convert(Post m) => <String, dynamic>{'title': m.title};
}
''');
      expect(logs, isNot(contains('@Serialize()')));
      String flat = _flat(out);
      for (String line in <String>[
        'void _\$writeUserInfo\$item(UserInfo serializer, User m, '
            'JsonWriter writer) {',
        'bool recent = m.createdAt.isAfter(DateTime.utc(2024));',
        "static final JsonRun _dataKey = JsonRun('{\"data\":');",
        'm.writeJson(writer);',
        'writer.boolean(recent);',
        "writer.string(m.score > 10 ? UserInfo.top : 'normal');",
        "writer.string('\${serializer.prefix}\${m.name}');",
        'List<String> tags = m.posts.map(serializer._title).toList();',
        'writer.string(tags[i]);',
        "JsonRun('],\"rating\":{\"score\":');",
        'writer.value(m.score / 2);',
        "JsonRun('},\"posts\":[');",
        '\$writePostSerializer\$item(postsValue[i], writer);',
        'writer.value(serializer);',
      ]) {
        expect(flat, contains(_flat(line)), reason: line);
      }
    });

    Map<String, (String, String)> fallbacks = <String, (String, String)>{
      'collection if': (
        "return <String, dynamic>{if (m.tags.isEmpty) 'a': 1};",
        'a map in convert() has a collection if, for or spread',
      ),
      'collection for': (
        "return <String, dynamic>{for (Tag t in m.tags) 'a': t.name};",
        'a map in convert() has a collection if, for or spread',
      ),
      'spread': (
        "return <String, dynamic>{'a': 1, ...<String, dynamic>{}};",
        'a map in convert() has a collection if, for or spread',
      ),
      'spread in a nested map': (
        "return <String, dynamic>{'a': <String, dynamic>{...{}}};",
        'a map in convert() has a collection if, for or spread',
      ),
      'a key that is not constant': (
        'return <String, dynamic>{m.title: 1};',
        'a map in convert() has a key that is not a constant string: m.title',
      ),
      'an if statement': (
        "if (m.tags.isEmpty) return <String, dynamic>{}; "
            "return <String, dynamic>{'a': 1};",
        'convert() has an if statement',
      ),
      'a statement': (
        "print(m); return <String, dynamic>{'a': 1};",
        'convert() has a statement that is not a local variable',
      ),
      'no map literal': (
        "Map<String, dynamic> map = <String, dynamic>{'a': 1}; return map;",
        'convert() does not return a map literal',
      ),
      'super': (
        "return <String, dynamic>{'a': super.convert(m)};",
        'convert() uses super',
      ),
    };
    for (MapEntry<String, (String, String)> shape in fallbacks.entries) {
      test('${shape.key}: no writer and a warning', () async {
        final (String out, String logs) = await _generate(
          _post('Shape', shape.value.$1),
        );
        expect(
          logs,
          contains(
            '@Serialize() Shape gets no fast JSON writer: ${shape.value.$2}',
          ),
        );
        expect(out, contains('// Shape: no JSON writer, ${shape.value.$2}'));
        expect(out, isNot(contains(r'$writeShape')));
      });
    }

    test('a serializer with its own toJson(): no writer', () async {
      final (String out, String logs) = await _generate('''
$_models
@Serialize()
class Own extends Serializer<Post> {
  Own(super.data);
  @override
  Map<String, dynamic> convert(Post m) => <String, dynamic>{};
  @override
  dynamic toJson() => 1;
}
''');
      expect(logs, contains('Own gets no fast JSON writer: it has its own'));
      expect(out, contains('// Own: no JSON writer'));
    });
  });

  group('@Serialize() plain class', () {
    test('fields, @Name, nested classes and the map', () async {
      final (String out, String logs) = await _generate('''
enum Level { basic, pro }

@Serialize()
class Address {
  final String city;
  const Address(this.city);
}

@Serialize()
class Extra {
  final int loginCount;
  @Name('seen')
  final DateTime? lastSeen;
  final List<String> roles;
  final Level level;
  final Address home;
  final List<Address> others;
  int counter = 0;
  final int _hidden = 1;
  static const int version = 1;

  Extra(this.loginCount, this.lastSeen, this.roles, this.level, this.home,
      this.others);
}
''');
      expect(
        logs,
        contains('@Serialize() Extra: the field counter is not final'),
      );
      String flat = _flat(out);
      for (String line in <String>[
        "JsonRun('{\"login_count\":');",
        "JsonRun(',\"seen\":');",
        'writer.dateTime(dto.lastSeen);',
        'writer.string(dto.level.name);',
        // a subclass at run time goes to the encoder
        '{ Address? \$v = dto.home; '
            'if (\$v != null && \$v.runtimeType == Address) '
            '{ \$writeAddress(\$v, writer); } else { writer.value(\$v); } }',
        '{ Address? \$v = others[i]; ',
        'Map<String, dynamic> \$ExtraToMap(Extra dto) {',
        'Address home = dto.home;',
        "'home': (home.runtimeType == Address ? \$AddressToMap(home) : home),",
        "'seen': lastSeen == null ? null : lastSeen.toIso8601String(),",
        'Object? toJsonValue(Object object) => \$ExtraToMap(object as Extra);',
      ]) {
        expect(flat, contains(_flat(line)), reason: line);
      }
      expect(out, isNot(contains('counter')));
      expect(out, isNot(contains('_hidden')));
      expect(out, isNot(contains('version')));
    });

    test('its own toJson(), abstract or generic: no writer', () async {
      final (String out, String logs) = await _generate('''
@Serialize()
class Own {
  final int id;
  const Own(this.id);
  Map<String, dynamic> toJson() => <String, dynamic>{'my_id': id};
}

@Serialize()
abstract class Shape {}

@Serialize()
class Box<T> {
  final T value;
  const Box(this.value);
}
''');
      expect(logs, contains('Own gets no fast JSON writer: it has its own'));
      expect(logs, contains('Shape gets no fast JSON writer: it is abstract'));
      expect(logs, contains('Box gets no fast JSON writer: it is generic'));
      expect(out, contains('// Own: no JSON writer'));
      expect(out, isNot(contains(r'$writeOwn')));
    });
  });

  group('container.g.dart', () {
    test('the writers go into the container', () async {
      final (String out, String logs) = await _container('''
${_post('Fast', "return <String, dynamic>{'title': m.title};")}

@Serialize()
class Slow extends Serializer<Post> {
  Slow(super.data);
  @override
  Map<String, dynamic> convert(Post m) => <String, dynamic>{m.title: 1};
}

class Sub extends Fast {
  Sub(super.data);
}

@Serialize()
class Plain {
  final int id;
  const Plain(this.id);
}
''');
      expect(out, contains(r'c.jsonWriter(i1.$FastWriter);'));
      expect(out, contains(r'c.jsonWriter(i1.$PlainWriter);'));
      expect(out, isNot(contains('Slow')));
      expect(
        logs,
        contains(
          'Sub (package:a/a.dart) extends the @Serialize() serializer Fast, '
          'but it has no @Serialize()',
        ),
      );
    });
  });

  group('review fixes', () {
    test('a serializer gets no writeJson() that a subclass gets', () async {
      final (String out, String _) = await _generate(
        _post('Base', "return <String, dynamic>{'a': m.title};"),
      );
      // Dox finds the writer by the exact class: a subclass never gets it
      expect(out, contains('Type get type => Base;'));
      expect(out, isNot(contains('mixin')));
      expect(out, isNot(contains('writeJson')));
    });

    test('a class between changes the data: the object is made', () async {
      final (String out, String _) = await _generate('''
$_models
class BaseS<T> extends Serializer<T> {
  BaseS(dynamic data) : super(data ?? <T>[]);
}

@Serialize()
class TagS extends BaseS<Tag> {
  TagS(super.data);
  @override
  Map<String, dynamic> convert(Tag m) => <String, dynamic>{'n': m.name};
}

@Serialize()
class PostS extends Serializer<Post> {
  PostS(super.data);
  @override
  Map<String, dynamic> convert(Post m) =>
      <String, dynamic>{'first': TagS(m.tags.firstOrNull)};
}
''');
      expect(out, contains(r'$writeTagS(TagS(m.tags.firstOrNull), writer);'));
      expect(out, isNot(contains(r'void $writeTagS$item(')));
    });

    test('a plain class named NameItem does not clash', () async {
      final (String out, String _) = await _generate('''
$_models
@Serialize()
class Order extends Serializer<Post> {
  Order(super.data);
  @override
  Map<String, dynamic> convert(Post m) => <String, dynamic>{'t': m.title};
}

@Serialize()
class OrderItem {
  final int id;
  const OrderItem(this.id);
}
''');
      expect(RegExp(r'void \$writeOrderItem\(').allMatches(out).length, 1);
      expect(out, contains(r'void $writeOrder$item('));
    });

    test('@Dto and @Serialize on one class: no writer', () async {
      final (String out, String logs) = await _generate('''
@Dto()
@Serialize()
class Both {
  final int id;
  const Both({required this.id});
}
''');
      expect(logs, contains('Both gets no fast JSON writer: it is a @Dto'));
      expect(out, contains('// Both: no JSON writer'));
    });

    test('a nested @Dto in a plain class: direct calls', () async {
      final (String out, String logs) = await _generate('''
@Dto()
class Inner {
  final int id;
  const Inner({required this.id});
}

@Serialize()
class Outer {
  final Inner one;
  final Inner? maybe;
  final List<Inner> all;
  const Outer({required this.one, this.maybe, required this.all});
}
''');
      String code = out.replaceAll(RegExp(r'\s'), '');
      expect(logs, isNot(contains('Outer gets no fast JSON writer')));
      expect(code, contains(r'$writeInner(dto.one,writer);'));
      expect(
        code,
        contains(r'if(dto.maybecasefinal$v?){$writeInner($v,writer);}'),
      );
      expect(code, contains(r'$writeInner(all[i],writer);'));
      // the map of toJsonValue() still uses toMap() of the declared class
      expect(code, contains(r"'one':$InnerDto.toMap(dto.one)"));
      expect(code, contains(r'constSerializeWriter$OuterWriter'));
    });

    test('a plain class that extends another class: no writer', () async {
      final (String out, String logs) = await _generate('''
@Serialize()
class Author {
  final String name;
  const Author(this.name);
}

@Serialize()
class Special extends Author {
  final String badge;
  const Special(super.name, this.badge);
}
''');
      expect(
        logs,
        contains('Special gets no fast JSON writer: it extends another class'),
      );
      expect(out, contains(r'void $writeAuthor('));
      expect(out, isNot(contains(r'void $writeSpecial(')));
    });

    test('a plain class value: its class is checked at run time', () async {
      final (String out, String _) = await _generate('''
$_models
@Serialize()
class Extra {
  final int score;
  const Extra(this.score);
  factory Extra.of(Post p) => Extra(p.tags.length);
}

@Serialize()
class PostS extends Serializer<Post> {
  PostS(super.data);
  @override
  Map<String, dynamic> convert(Post m) =>
      <String, dynamic>{'extra': Extra.of(m)};
}
''');
      expect(
        _flat(out),
        contains(
          _flat(
            r'{ Extra? $v = Extra.of(m); '
            r'if ($v != null && $v.runtimeType == Extra) '
            r'{ $writeExtra($v, writer); } else { writer.value($v); } }',
          ),
        ),
      );
    });

    test('an export with show hides the generated functions', () async {
      final (String out, String _) = await _generate(
        '''
import 'barrel.dart';

@Serialize()
class Holder {
  final Inner inner;
  const Holder(this.inner);
}

@Serialize()
class PostS extends Serializer<Inner> {
  PostS(super.data);
  @override
  Map<String, dynamic> convert(Inner m) =>
      <String, dynamic>{'a': Inner(m.id), 'b': InnerS(m)};
}
''',
        files: <String, String>{
          'a|lib/barrel.dart': "export 'inner.dart' show Inner, InnerS;",
          'a|lib/inner.dart': '''
import 'package:dox_core/dox_core.dart';

part 'inner.g.dart';

@Serialize()
class Inner {
  final int id;
  const Inner(this.id);
}

@Serialize()
class InnerS extends Serializer<Inner> {
  InnerS(super.data);
  @override
  Map<String, dynamic> convert(Inner m) => <String, dynamic>{'id': m.id};
}
''',
        },
      );
      expect(out, isNot(contains(r'$writeInner(')));
      expect(out, isNot(contains(r'$InnerToMap(')));
      expect(out, isNot(contains(r'$writeInnerS')));
      expect(out, contains('writer.value(dto.inner);'));
      expect(out, contains('writer.value(Inner(m.id));'));
    });

    test('a class in a file with no part: no direct call', () async {
      final (String out, String _) = await _generate(
        '''
import 'nopart.dart';

class Box {
  Box(this.item, this.items, this.p);
  final Item item;
  final List<Item> items;
  final PlainNoPart p;
}

@Serialize()
class BoxSer extends Serializer<Box> {
  BoxSer(super.data);
  @override
  Map<String, dynamic> convert(Box m) => <String, dynamic>{
    'item': ItemSer(m.item),
    'items': ItemSer(m.items),
    'p': m.p,
  };
}

@Serialize()
class PlainHolder {
  final PlainNoPart p;
  const PlainHolder(this.p);
}
''',
        files: <String, String>{
          'a|lib/nopart.dart': '''
import 'package:dox_core/dox_core.dart';

class Item {
  Item(this.name);
  final String name;
}

@Serialize()
class ItemSer extends Serializer<Item> {
  ItemSer(super.data);
  @override
  Map<String, dynamic> convert(Item m) => <String, dynamic>{'n': m.name};
}

@Serialize()
class PlainNoPart {
  final int id;
  const PlainNoPart(this.id);
}
''',
        },
      );
      expect(out, isNot(contains(r'$writeItemSer')));
      expect(out, isNot(contains(r'$writePlainNoPart')));
      expect(out, isNot(contains(r'$PlainNoPartToMap')));
      expect(out, contains('writer.value(ItemSer(m.item));'));
      expect(out, contains('writer.value(ItemSer(m.items));'));
      expect(out, contains('writer.value(m.p);'));
      expect(out, contains('writer.value(dto.p);'));
    });

    test('a file that does not see SerializeWriter: no call into it', () async {
      final (String out, String _) = await _generate(
        '''
import 'thing.dart';

class Box {
  Box(this.t, this.p);
  final Thing t;
  final PlainB p;
}

@Serialize()
class BoxSer extends Serializer<Box> {
  BoxSer(super.data);
  @override
  Map<String, dynamic> convert(Box m) =>
      <String, dynamic>{'t': ThingSer(m.t), 'p': m.p};
}

@Serialize()
class Holder {
  final PlainB p;
  const Holder(this.p);
}
''',
        files: <String, String>{
          'a|lib/thing.dart': '''
import 'package:dox_core/dox_core.dart' show Serializer, Serialize;

part 'thing.g.dart';

class Thing {
  Thing(this.name);
  final String name;
}

@Serialize()
class ThingSer extends Serializer<Thing> {
  ThingSer(super.data);
  @override
  Map<String, dynamic> convert(Thing m) => <String, dynamic>{'n': m.name};
}

@Serialize()
class PlainB {
  final int id;
  const PlainB(this.id);
}
''',
        },
      );
      expect(out, isNot(contains(r'$writeThingSer')));
      expect(out, isNot(contains(r'$writePlainB')));
      expect(out, isNot(contains(r'$PlainBToMap')));
      expect(out, contains('writer.value(ThingSer(m.t));'));
      expect(out, contains('writer.value(dto.p);'));
    });

    test('the part is found by the directive, not the text', () async {
      final (String out, String logs) = await _container(
        '''
@Serialize()
class Plain {
  final int id;
  const Plain(this.id);
}
''',
        files: <String, String>{
          'a|lib/user.dart': '''
import 'package:dox_core/dox_core.dart';

part 'generated/user.g.dart';

@Serialize()
class User {
  final int id;
  const User(this.id);
}
''',
          'a|lib/generated/user.g.dart': "part of '../user.dart';",
          'a|lib/note.dart': '''
import 'package:dox_core/dox_core.dart';

// part 'note.g.dart';

@Serialize()
class Note {
  final int id;
  const Note(this.id);
}
''',
        },
      );
      expect(out, contains(r'$UserWriter'));
      expect(out, isNot(contains('Note')));
      expect(logs, contains("Add `part 'note.g.dart';`"));
      expect(logs, isNot(contains("Add `part 'user.g.dart';`")));
    });

    test('no part in the file: no writer in the container', () async {
      final (String out, String logs) = await _container(
        '''
@Serialize()
class Plain {
  final int id;
  const Plain(this.id);
}
''',
        files: <String, String>{
          'a|lib/nopart.dart': '''
import 'package:dox_core/dox_core.dart';

@Serialize()
class Lost {
  final int id;
  const Lost(this.id);
}
''',
        },
      );
      expect(out, contains(r'$PlainWriter'));
      expect(out, isNot(contains('Lost')));
      expect(
        logs,
        contains("its file has no part. Add `part 'nopart.g.dart';`"),
      );
    });
  });
}
