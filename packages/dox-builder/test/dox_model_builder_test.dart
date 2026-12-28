import 'dart:io';

import 'package:build/build.dart';
import 'package:build_test/build_test.dart';
import 'package:dox_builder/dox_builder.dart';
import 'package:test/test.dart';

/// the generator finds annotations by class name,
/// so the test defines small copies of the dox_orm annotations.
const String _annotations = '''
class Column {
  final String? name;
  final Function? beforeSave;
  final Function? beforeGet;
  final Object? cast;
  const Column({this.name, this.beforeSave, this.beforeGet, this.cast});
}
class Scope {
  final bool global;
  const Scope({this.global = false});
}
class JsonCast {
  const JsonCast();
}
class Embed {
  final String? column;
  const Embed({this.column});
}
enum Status { draft, live }
class Computed {
  final String? name;
  const Computed({this.name});
}
class HasMany {
  final Type model;
  final bool? eager;
  final String? foreignKey;
  const HasMany(this.model, {this.eager, this.foreignKey});
}
class HasOne {
  final Type model;
  const HasOne(this.model);
}
class BelongsTo {
  final Type model;
  const BelongsTo(this.model);
}
class ManyToMany {
  final Type model;
  final List<String>? withPivot;
  final bool withTimestamps;
  const ManyToMany(this.model, {this.withPivot, this.withTimestamps = false});
}
class HasManyThrough {
  final Type model;
  final Type through;
  final String? throughForeignKey;
  const HasManyThrough(this.model, {required this.through, this.throughForeignKey});
}
class HasOneThrough {
  final Type model;
  final Type through;
  const HasOneThrough(this.model, {required this.through});
}
class MorphMany {
  final Type model;
  final String name;
  final String? typeColumn;
  const MorphMany(this.model, this.name, {this.typeColumn});
}
class MorphTo {
  final String? name;
  final String? idColumn;
  final String? ownerKey;
  const MorphTo({this.name, this.idColumn, this.ownerKey});
}
class Model<T> {}
''';

Future<String> _generate(
  String model, {
  String imports = '',
  Map<String, String> files = const <String, String>{},
  String modelClass = 'class Model<T> {}',
  bool jsonWriter = false,
  bool jsonReadable = true,
}) async {
  String writer = File('../dox-annotation/lib/src/json_writer.dart')
      .readAsStringSync();
  if (!jsonReadable) {
    // a dox_annotation from before `JsonReadable`
    writer = writer.replaceFirst(
      RegExp(r'abstract interface class JsonReadable \{[^}]*\}'),
      '',
    );
  }
  String output = '';
  await testBuilder(
    buildDoxModel(BuilderOptions.empty),
    <String, String>{
      'dox_annotation|lib/dox_annotation.dart':
          "export 'src/dox_model.dart';"
          "${jsonWriter ? "export 'src/json_writer.dart';" : ''}",
      'dox_annotation|lib/src/json_writer.dart': writer,
      'dox_annotation|lib/src/dox_model.dart': File(
        '../dox-annotation/lib/src/dox_model.dart',
      ).readAsStringSync(),
      'a|lib/annotations.dart': _annotations.replaceFirst(
        'class Model<T> {}',
        modelClass,
      ),
      ...files,
      'a|lib/user.dart':
          '''
import 'package:dox_annotation/dox_annotation.dart';
import 'annotations.dart';
$imports
part 'user.g.dart';
$model
''',
    },
    rootPackage: 'a',
    outputs: <String, Object>{
      'a|lib/user.dox_model_generator.g.part': decodedMatches(
        predicate<String>((String s) {
          output = s;
          return true;
        }),
      ),
    },
  );
  return output;
}

void main() {
  group('DoxModelBuilder |', () {
    test('columns, relations and computed getters', () async {
      String out = await _generate('''
@DoxModel(table: 'users')
class User {
  @Column()
  String? firstName;

  @Column(name: 'mail')
  String? email;

  @HasMany(User, eager: true, foreignKey: 'parent_id')
  List<User> children = <User>[];

  @Computed()
  String get fullName => firstName ?? '';

  @Computed(name: 'label')
  String get display => 'x';

  String get notComputed => 'y';

  static int counter = 0;

  Future<void> onCreating() async {}
}
''');
      expect(out, contains("String get tableName => 'users';"));
      expect(
        out.replaceAll(RegExp(r'\s'), ''),
        contains(
          "<String>['id','first_name','mail','created_at','updated_at',]",
        ),
      );
      expect(out, contains("'mail': instance.email"));
      expect(out, contains("getHasMany<User, User>"));
      expect(out, contains("foreignKey: 'parent_id'"));
      expect(out, contains("map['full_name'] = instance.fullName;"));
      expect(out, contains("map['label'] = instance.display;"));
      expect(out, isNot(contains('notComputed')));
      expect(out, isNot(contains('counter')));
      expect(out, contains('bool get hasModelHooks => true;'));

      /// computed values are not read from the database
      expect(out, isNot(contains("m['full_name']")));
    });

    group('@Embed() |', () {
      test('the columns, embedMissing() and search()', () async {
        String out = await _generate('''
@DoxModel(table: 'posts')
class Post {
  @Column()
  @Embed()
  String? bodyText;

  @Scope()
  static QueryBuilder<Post> live(QueryBuilder<Post> q) => q;
}
class QueryBuilder<T> {}
''');
        String code = out.replaceAll(RegExp(r'\s+'), ' ');
        expect(
          code,
          contains(
            "({String text, String vector})? get \$embed => "
            "const (text: 'body_text', vector: 'body_text_vector');",
          ),
        );
        expect(
          code,
          contains(r'Future<int> embedMissing() => $embedMissing()'),
        );
        expect(code, contains('extension PostScopes on QueryBuilder<Post> {'));
        expect(
          code,
          contains(
            'QueryBuilder<Post> search(String text) => '
            "\$search('body_text_vector', text);",
          ),
        );
        expect(code, contains('live() => Post.live(this);'));

        /// the vector is not a field of the model
        expect(out, isNot(contains("m['body_text_vector']")));
      });

      test('the given column names', () async {
        String out = await _generate('''
@DoxModel()
class Post {
  @Column(name: 'content')
  @Embed(column: 'meaning')
  String body = '';
}
''');
        expect(out, contains("const (text: 'content', vector: 'meaning')"));
        expect(out, contains(r"$search('meaning', text)"));
      });

      test('a model without it gets no new code', () async {
        String out = await _generate('''
@DoxModel()
class Post {
  @Column()
  String? body;
}
''');
        expect(out, isNot(contains('embed')));
        expect(out, isNot(contains('search')));
        expect(out, isNot(contains('extension')));
      });

      for (var (String name, String fields, String message)
          in const <(String, String, String)>[
            (
              'two fields',
              '@Column() @Embed() String? a; @Column() @Embed() String? b;',
              'only one @Embed() field',
            ),
            ('no column', '@Embed() String? a;', 'needs @Column()'),
            ('a number', '@Column() @Embed() int? a;', 'on a String field'),
            (
              'a cast',
              '@Column(cast: JsonCast()) @Embed() String? a;',
              'cast, beforeSave or beforeGet',
            ),
            (
              'a scope with the name search',
              '@Column() @Embed() String? a; '
                  '@Scope() static String search(String q) => q;',
              'a @Scope() can not have this name',
            ),
          ]) {
        test('$name: a clear build error', () async {
          TestBuilderResult result = await testBuilder(
            buildDoxModel(BuilderOptions.empty),
            <String, String>{
              'dox_annotation|lib/dox_annotation.dart':
                  "export 'src/dox_model.dart';",
              'dox_annotation|lib/src/dox_model.dart': File(
                '../dox-annotation/lib/src/dox_model.dart',
              ).readAsStringSync(),
              'a|lib/annotations.dart': _annotations,
              'a|lib/user.dart':
                  '''
import 'package:dox_annotation/dox_annotation.dart';
import 'annotations.dart';
part 'user.g.dart';
@DoxModel()
class Post { $fields }
''',
            },
            rootPackage: 'a',
          );
          expect(result.succeeded, false);
          expect(result.errors.join(), contains(message));
        });
      }
    });

    test('onTrashed alone is a hook', () async {
      String out = await _generate('''
@DoxModel(softDelete: true)
class Note {
  @Column()
  String? name;

  void onTrashed() {}
}
''');
      expect(out, contains('bool get hasModelHooks => true;'));
    });

    test('a number or text field takes a decimal of every driver', () async {
      const String model = '''
@DoxModel(timestamps: false)
class Item {
  @Column()
  double? price;

  @Column()
  double cost = 0;

  @Column()
  num? amount;

  @Column(name: 'the_label')
  String? label;

  @Column()
  int? qty;

  @Column()
  dynamic code;

  @Column(cast: MoneyCast())
  double? money;

  @Column(beforeGet: read)
  double? custom;

  static double? read(Map<String, dynamic> m) => null;
}
''';
      String flat(String out) => out.replaceAll(RegExp(r'\s+'), ' ');
      String code = flat(
        await _generate(
          model,
          modelClass: r'class Model<T> { Map<String, Type> get $decimalColumns => const {}; }',
        ),
      );
      for (String part in <String>[
        "..price = switch (m['price']) { double v => v, null => null, "
            'num v => v.toDouble(), String v => double.parse(v), '
            'Object? v => v as double?, }',

        // null in a field that can not be null fails in the last case
        "..cost = switch (m['cost']) { double v => v, "
            'num v => v.toDouble(), String v => double.parse(v), '
            'Object? v => v as double, }',
        "..amount = switch (m['amount']) { num v => v, null => null, "
            'String v => num.parse(v), Object? v => v as num?, }',
        "..label = switch (m['the_label']) { String v => v, null => null, "
            r"num v => '$v', Object? v => v as String?, }",

        // no column of another type, with a cast or with a beforeGet
        r'Map<String, Type> get $decimalColumns => const <String, Type>{ '
            "'price': double, 'cost': double, 'amount': num, "
            "'the_label': String, };",
        "case 'price': if (value is String) { "
            'value = double.tryParse(value) ?? value; } '
            'else if (value is num) { value = value.toDouble(); } '
            'if (value is! double?) return false; instance.price = value;',
        "case 'amount': if (value is String) "
            'value = num.tryParse(value) ?? value; '
            'if (value is! num?) return false;',
        "case 'the_label': if (value is num) value = '\$value'; "
            'if (value is! String?) return false;',
        "case 'money': if (value is! double?) return false;",
        "case 'custom': if (value is! double?) return false;",
        "..qty = m['qty'] as int?",
        "..code = m['code'] as dynamic",
        "..money = _moneyCast.get(m['money'])",
        '..custom = Item.read(m)',
      ]) {
        expect(code, contains(part));
      }

      // two fields with one column: the last one counts
      code = flat(
        await _generate(
          '''
@DoxModel(timestamps: false)
class Item {
  @Column(name: 'a')
  double? a1;

  @Column(name: 'a')
  String? a2;

  @Column(name: 'b')
  double? b1;

  @Column(name: 'b')
  int? b2;
}
''',
          modelClass: r'class Model<T> { Map<String, Type> get $decimalColumns => const {}; }',
        ),
      );
      expect(code, contains("const <String, Type>{'a': String}"));

      // an older dox_orm: save() would write a rounded number, so the code
      // is as before
      String old = flat(await _generate(model));
      for (String part in <String>[
        "..price = m['price'] as double?",
        "..cost = m['cost'] as double",
        "..amount = m['amount'] as num?",
        "..label = m['the_label'] as String?",
        "case 'price': if (value is! double?) return false;",
      ]) {
        expect(old, contains(part));
      }
      expect(old, isNot(contains(r'$decimalColumns')));
      expect(old, isNot(contains('Parse')));
    });

    test('no computed getters, no setComputedValues override', () async {
      String out = await _generate('''
@DoxModel()
class Tag {
  @Column()
  String? name;
}
''');
      expect(out, contains("..name = m['name'] as String?"));
      expect(out, isNot(contains('setComputedValues')));
      expect(out, isNot(contains('hasModelHooks')));
    });

    test('fast getters, dates and a columns only map', () async {
      String out = await _generate('''
@DoxModel()
class Tag {
  @Column()
  String? name;

  @HasMany(Tag, eager: true)
  List<Tag> children = <Tag>[];
}
''');

      /// the getters give the same object each time
      expect(out, contains('get tableColumns => const <String>['));
      expect(out, contains('get relationsResultMatcher => const <String'));

      /// a date from the driver is used as it is
      expect(out, contains("switch (m['created_at'])"));
      expect(out, contains('DateTime? v => v,'));
      expect(out, contains('bool get readsRowDates => true;'));

      /// columnsToMap() has no relations, convertToMap() adds them
      String columns = out.substring(
        out.indexOf('columnsToMap() {'),
        out.indexOf('convertToMap('),
      );
      expect(columns, contains("'name': instance.name"));
      expect(columns, isNot(contains('children')));
      expect(out, contains("map['children'] = toMap(instance.children);"));
    });

    test('a beforeGet hook keeps dates as strings', () async {
      String out = await _generate('''
@DoxModel()
class Tag {
  @Column(beforeGet: read)
  String? name;

  static String? read(Map<String, dynamic> m) => null;
}
''');
      expect(out, isNot(contains('readsRowDates')));
    });

    test('ManyToMany passes withPivot and withTimestamps', () async {
      String out = await _generate('''
@DoxModel()
class User {
  @ManyToMany(User, withPivot: <String>['role', 'note'], withTimestamps: true)
  List<User> friends = <User>[];

  @ManyToMany(User)
  List<User> others = <User>[];
}
''');
      String flat = out.replaceAll(RegExp(r'\s'), '');
      expect(
        flat,
        contains("withPivot:const<String>['role','note'],withTimestamps:true"),
      );
      expect(flat, contains('manyToMany<User,User>(list,()=>User());'));
    });

    test('through relations', () async {
      String out = await _generate('''
@DoxModel()
class Country {
  @HasManyThrough(Post, through: User, throughForeignKey: 'author_id')
  List<Post> posts = <Post>[];

  @HasOneThrough(Post, through: User)
  Post? post;
}
@DoxModel()
class User {}
@DoxModel()
class Post {}
''');
      String flat = out.replaceAll(RegExp(r'\s'), '');
      expect(
        flat,
        contains(
          "hasManyThrough<Country,Post>(list,()=>Post(),"
          "through:()=>User(),throughForeignKey:'author_id',);",
        ),
      );
      expect(flat, contains('getHasManyThrough<Country,Post>('));
      expect(
        flat,
        contains(
          'hasOneThrough<Country,Post>(list,()=>Post(),through:()=>User(),);',
        ),
      );

      /// a one-row relation: no row gives null
      expect(flat, contains('i.post=result[i.tempIdValue.toString()];'));
    });

    test('morph relations', () async {
      String out = await _generate('''
@DoxModel()
class Comment {
  @MorphMany(Comment, 'commentable', typeColumn: 'kind')
  List<Comment> replies = <Comment>[];

  @MorphTo()
  Model<dynamic>? commentableItem;

  @MorphTo(name: 'owner', idColumn: 'owner_key', ownerKey: 'uid')
  Model<dynamic>? parent;
}
''');
      String flat = out.replaceAll(RegExp(r'\s'), '');
      expect(
        flat,
        contains(
          "morphMany<Comment,Comment>(list,()=>Comment(),"
          "name:'commentable',typeColumn:'kind',",
        ),
      );
      expect(flat, contains('getMorphMany<Comment,Comment>('));

      /// a morphTo has no model, and the name is the field name
      expect(
        flat,
        contains(
          "morphTo<Comment,Model<dynamic>>(list,name:'commentable_item');",
        ),
      );
      expect(
        flat,
        contains(
          "morphTo<Comment,Model<dynamic>>(list,name:'owner',"
          "idColumn:'owner_key',ownerKey:'uid',);",
        ),
      );
      expect(flat, contains('getMorphTo<Comment,Model<dynamic>>('));
    });

    test('reload with no rows gives null or an empty list', () async {
      String out = await _generate('''
@DoxModel()
class Comment {
  @MorphTo()
  Model<dynamic>? commentableItem;

  @MorphMany(Comment, 'commentable')
  List<Comment> replies = <Comment>[];

  @HasMany(Comment)
  List<Comment> children = <Comment>[];

  @ManyToMany(Comment)
  List<Comment>? related;
}
''');
      String flat = out.replaceAll(RegExp(r'\s'), '');

      /// no related row gives null, the old value is not kept
      expect(
        flat,
        contains(
          'for(dynamiciinlist){'
          'i.commentableItem=result[i.tempIdValue.toString()];}',
        ),
      );

      /// a list relation with no rows gets an empty list
      expect(
        flat,
        contains('i.replies=result[i.tempIdValue.toString()]??<Comment>[];'),
      );
      expect(
        flat,
        contains('i.children=result[i.tempIdValue.toString()]??<Comment>[];'),
      );
      expect(
        flat,
        contains('i.related=result[i.tempIdValue.toString()]??<Comment>[];'),
      );
    });

    test('a non nullable one row relation keeps the null check', () async {
      String out = await _generate('''
@DoxModel()
class Comment {
  @BelongsTo(User)
  late User author;

  @HasOne(User)
  User reviewer = User();
}
''');
      String flat = out.replaceAll(RegExp(r'\s'), '');
      expect(
        flat,
        contains('if(result[i.tempIdValue.toString()]!=null){i.author='),
      );
      expect(
        flat,
        contains('if(result[i.tempIdValue.toString()]!=null){i.reviewer='),
      );
    });

    test('a two word relation is found in the preload list', () async {
      String out = await _generate('''
@DoxModel()
class User {
  @HasMany(User)
  List<User> userInfos = <User>[];
}
''');

      /// preload() keeps the field name, the json key is snake case
      expect(out, contains("preload.contains('userInfos')"));
      expect(out, contains("map['user_infos'] = toMap(instance.userInfos);"));
    });

    test('the primary key type follows primaryKeyType', () async {
      String out = await _generate('''
@DoxModel(primaryKey: 'uuid', primaryKeyType: String)
class Device {}
''');
      expect(out, contains('String? get uuid => tempIdValue as String?;'));
      expect(out, contains('set uuid(String? val) => tempIdValue = val;'));
      expect(out, contains("..uuid = m['uuid'] as String?"));
    });

    test('the primary key is int by default', () async {
      String out = await _generate('''
@DoxModel()
class Device {}
''');
      expect(out, contains('int? get id => tempIdValue as int?;'));
    });

    test('timestamps: false leaves out created_at and updated_at', () async {
      String out = await _generate('''
@DoxModel(timestamps: false)
class Setting {}
''');
      expect(out, contains("'created_at': null"));
      expect(out, contains("'updated_at': null"));
      expect(out, isNot(contains('..createdAt')));
      expect(out, isNot(contains("'created_at' :")));
    });

    test('updatedAt: null turns off only updated_at', () async {
      String out = await _generate('''
@DoxModel(updatedAt: null)
class Log {}
''');
      expect(out, contains("'created_at': 'created_at'"));
      expect(out, contains("'updated_at': null"));
      expect(out, isNot(contains('..updatedAt')));
    });

    test('casts: the cast argument, bool and enum fields', () async {
      String out = await _generate('''
@DoxModel()
class Item {
  @Column(cast: JsonCast())
  Map<String, dynamic>? meta;

  @Column()
  bool done = false;

  @Column()
  Status? status;
}
''');
      expect(out, contains('static const _metaCast = JsonCast();'));
      expect(out, contains('static const _doneCast = BoolCast();'));
      expect(
        out,
        contains('static const _statusCast = EnumCast(Status.values);'),
      );
      expect(out, contains("..meta = _metaCast.get(m['meta'])"));
      expect(out, contains("..done = _doneCast.get(m['done']) as bool"));
      expect(out, contains("'status': _statusCast.set(instance.status)"));
    });

    test('setColumnValue sets a field by its column name', () async {
      String out = await _generate('''
@DoxModel(timestamps: false)
class Post {
  @Column()
  int? viewCount;

  @Column(name: 'title_text')
  String? title;

  @Column()
  bool done = false;

  @Column()
  List<String>? tags;

  @HasMany(Post)
  List<Post> replies = <Post>[];

  /// fields named like the parameters do not clash
  @Column()
  String? column;

  @Column()
  int? value;
}
''');
      String flat = out.replaceAll(RegExp(r'\s+'), ' ');
      expect(
        flat,
        contains(
          '@override bool setColumnValue(String column, dynamic value) { '
          'Post instance = this as Post; switch (column) {',
        ),
      );
      expect(
        flat,
        contains(
          "case 'id': if (value is! int?) return false; "
          'instance.id = value; return true;',
        ),
      );
      expect(
        flat,
        contains(
          "case 'view_count': if (value is! int?) return false; "
          'instance.viewCount = value; return true;',
        ),
      );
      expect(
        flat,
        contains(
          "case 'title_text': if (value is! String?) return false; "
          'instance.title = value; return true;',
        ),
      );
      expect(
        flat,
        contains(
          "case 'done': if (value is! bool) return false; "
          'instance.done = value; return true;',
        ),
      );
      expect(
        flat,
        contains(
          "case 'tags': if (value is! List<String>?) return false; "
          'instance.tags = value; return true;',
        ),
      );
      expect(flat, contains('instance.column = value; return true;'));
      expect(flat, contains('instance.value = value; return true;'));
      expect(flat, contains('} return false; }'));

      /// a relation is not a column
      expect(flat, isNot(contains("case 'replies'")));

      /// no timestamps, no timestamp columns
      expect(flat, isNot(contains("case 'created_at'")));
    });

    test('\$copyColumnsFrom copies every column field', () async {
      String out = await _generate('''
@DoxModel(createdAt: 'made_at', updatedAt: null)
class Post {
  @Column(cast: JsonCast())
  Map<String, dynamic>? meta;

  @Column()
  String? o;

  @HasMany(Post)
  List<Post> replies = <Post>[];
}
''');
      String flat = out.replaceAll(RegExp(r'\s+'), ' ');
      expect(
        flat,
        contains(
          r'@override bool $copyColumnsFrom(Model<Post> other) { '
          'Post o = other as Post; (this as Post) ..id = o.id ..meta = o.meta '
          '..o = o.o ..createdAt = o.createdAt; return true; }',
        ),
      );

      /// a relation is not a column
      expect(flat, isNot(contains('..replies = o.replies')));
    });

    test('setColumnValue has the timestamp columns', () async {
      String out = await _generate('''
@DoxModel(createdAt: 'made_at')
class Post {}
''');
      String flat = out.replaceAll(RegExp(r'\s+'), ' ');
      expect(
        flat,
        contains(
          "case 'made_at': if (value is! DateTime?) return false; "
          'instance.createdAt = value; return true;',
        ),
      );
      expect(flat, contains("case 'updated_at':"));
    });

    test('local and global scopes', () async {
      String out = await _generate('''
@DoxModel()
class Post {
  @Scope()
  static dynamic popular(dynamic q, int views, {bool exact = false}) => q;

  @Scope(global: true)
  static dynamic visible(dynamic q) => q;
}
''');
      String flat = out.replaceAll(RegExp(r'\s+'), ' ');
      expect(flat, contains('extension PostScopes on QueryBuilder<Post>'));
      expect(
        flat,
        contains(
          'dynamic popular(int views, {bool exact = false}) => '
          'Post.popular(this, views, exact: exact);',
        ),
      );
      expect(flat, contains("const {'visible': Post.visible}"));
      expect(flat, isNot(contains('dynamic visible(')));
    });
    test('types from a prefixed import keep the prefix', () async {
      String out = await _generate(
        '''
@DoxModel()
class Post {
  @Column()
  o.Role? role;

  @Column()
  List<o.Role>? roles;

  @HasMany(o.Tag)
  List<o.Tag> tags = <o.Tag>[];

  @Scope()
  static o.Tag? byRole(dynamic q, o.Role role) => null;
}
''',
        imports: "import 'other.dart' as o;",
        files: <String, String>{
          'a|lib/other.dart': 'enum Role { admin, user }\nclass Tag {}',
        },
      );
      String flat = out.replaceAll(RegExp(r'\s+'), ' ');
      expect(
        flat,
        contains('static const _roleCast = EnumCast(o.Role.values);'),
      );
      expect(flat, contains('if (value is! o.Role?) return false;'));
      expect(flat, contains("..roles = m['roles'] as List<o.Role>?"));
      expect(flat, contains('getHasMany<Post, o.Tag>'));
      expect(flat, contains('o.Tag? byRole(o.Role role) =>'));
    });

    test('digits stay, and a given name is used as written', () async {
      String out = await _generate('''
@DoxModel(primaryKey: 'postID', createdAt: 'madeAt', updatedAt: null)
class Post {
  @Column()
  String? address2;

  @Column(name: 'userID')
  String? userId;

  @Computed(name: 'fullName')
  String get full => '';

  @Computed()
  String get line2 => '';
}
''');
      String flat = out.replaceAll(RegExp(r'\s+'), ' ');
      expect(flat, contains("'address2': instance.address2"));
      expect(flat, contains("'userID': instance.userId"));
      expect(flat, contains("String get primaryKey => 'postID';"));
      expect(flat, contains("'created_at': 'madeAt'"));
      expect(flat, contains("map['fullName'] = instance.full;"));
      expect(flat, contains("map['line2'] = instance.line2;"));
      expect(flat, isNot(contains('address_2')));
      expect(flat, isNot(contains('user_i_d')));
    });

    test('table names and keys are escaped', () async {
      String out = await _generate(r'''
@DoxModel(table: "it's")
class Post {
  @Column(name: 'a\$b')
  String? title;
}
''');
      expect(out, contains(r"String get tableName => 'it\'s';"));
      expect(out, contains(r"m['a\$b']"));
    });

    test('a cast in a part file is used', () async {
      String out = await _generate(
        "part 'post.dart';",
        files: <String, String>{
          'a|lib/post.dart': '''
part of 'user.dart';

@DoxModel()
class Post {
  @Column(cast: JsonCast())
  Map<String, dynamic>? meta;
}
''',
        },
      );
      expect(out, contains('static const _metaCast = JsonCast();'));
    });

    test('build.yaml runs the part builder only on lib/ by default', () {
      String yaml = File('build.yaml').readAsStringSync();
      expect(yaml, contains('defaults:\n      generate_for: ["lib/**"]'));
    });

    group('belongsTo relation name |', () {
      const String model = '''
@DoxModel()
class Post {
  @BelongsTo(User)
  User? author;

  @HasMany(Comment)
  List<Comment> comments = <Comment>[];
}
''';

      test('a dox_orm without relation: gets no relation name', () async {
        String out = await _generate(
          model,
          imports: "import 'orm.dart';",
          files: <String, String>{
            'a|lib/orm.dart': 'dynamic belongsTo(Object a, Object b) {}',
          },
        );
        expect(out, isNot(contains('relation:')));
      });

      test('a dox_orm with relation: gets the field name', () async {
        String out = await _generate(
          model,
          imports: "import 'orm.dart';",
          files: <String, String>{
            'a|lib/orm.dart':
                'dynamic belongsTo(Object a, Object b, {String? relation}) {}',
          },
        );
        String flat = out.replaceAll(RegExp(r'\s'), '');
        expect(flat, contains("relation:'author'"));
        // only belongsTo gets it
        expect(RegExp('relation:').allMatches(flat), hasLength(1));
      });

      test('a hidden belongsTo gets no relation name', () async {
        String out = await _generate(
          model,
          imports: "import 'orm.dart' hide belongsTo;",
          files: <String, String>{
            'a|lib/orm.dart':
                'dynamic belongsTo(Object a, Object b, {String? relation}) {}',
          },
        );
        expect(out, isNot(contains('relation:')));
      });
    });

    group(r'$columnValue |', () {
      const String model = '''
@DoxModel()
class Item {
  @Column()
  String? name;

  @Column(cast: JsonCast())
  Map<String, dynamic>? meta;

  @Column(beforeSave: Item.lower)
  String? code;

  static String? lower(Map<String, dynamic> map) =>
      (map['code'] as String?)?.toLowerCase();
}
''';

      test('a dox_orm without it: gets no switch', () async {
        String out = await _generate(model);
        expect(out, isNot(contains(r'$columnValue')));
      });

      test('a dox_orm with it: gets the switch', () async {
        String out = await _generate(
          model,
          modelClass:
              r'class Model<T> { dynamic $columnValue(String c) => null; }',
        );
        String flat = out.replaceAll(RegExp(r'\s'), '');
        expect(flat, contains(r'dynamic$columnValue(Stringcolumn)'));
        expect(flat, contains("case'name':returninstance.name;"));
        expect(
          flat,
          contains("case'meta':return_metaCast.set(instance.meta);"),
        );
        expect(
          flat,
          contains(
            "case'created_at':returninstance.createdAt?.toIso8601String();",
          ),
        );

        /// beforeSave needs the whole map, so it uses columnsToMap()
        String switchCode = flat.substring(
          flat.indexOf(r'$columnValue(Stringcolumn)'),
          flat.indexOf('convertToMap('),
        );
        expect(switchCode, isNot(contains("case'code'")));
        expect(flat, contains(r'returnsuper.$columnValue(column);'));
      });

      test('a model with its own columnsToMap(): gets no switch', () async {
        String out = await _generate('''
@DoxModel()
class Item {
  @Column()
  String? name;

  Map<String, dynamic> columnsToMap() => <String, dynamic>{};
}
''', modelClass: r'class Model<T> { dynamic $columnValue(String c) => null; }');
        expect(out, isNot(contains(r'$columnValue')));
      });
    });

    group('writeJson |', () {
      /// a dox_orm and a dox_annotation that have what writeJson() uses
      const String modelClass =
          r'class Model<T> { List<String>? get $jsonHidden => null; }';

      const String model = r"""
@DoxModel()
class Post {
  @Column()
  String? title;

  @Column()
  String name = '';

  @Column()
  int? views;

  @Column()
  double? score;

  @Column(name: 'is_live')
  bool? live;

  @Column()
  DateTime? publishedAt;

  @Column()
  DateTime endsAt = DateTime(2024);

  @Column(cast: JsonCast())
  Map<String, dynamic>? meta;

  @HasMany(Post, eager: true)
  List<Post> children = <Post>[];

  @BelongsTo(Post)
  Post? parentPost;

  @Computed()
  String get label => 'x';
}
""";

      test('columns, relations and computed values, in the order of '
          'toJson()', () async {
        String out = await _generate(
          model,
          modelClass: modelClass,
          jsonWriter: true,
        );
        String flat = out.replaceAll(RegExp(r'\s'), '');
        expect(
          flat,
          contains(
            'classPostGeneratorextendsModel<Post>'
            'implementsJsonWritable,JsonReadable{',
          ),
        );
        expect(flat, contains(r'List<String>?hide=$jsonHidden;'));
        expect(
          flat,
          contains(
            'if(hide==null||runtimeType!=Post){w.value(toJson());return;}',
          ),
        );
        List<String> writes = <String>[
          "if(all||!hide.contains('id')){w.key('id');w.integer(instance.id);}",
          "{w.key('title');w.string(instance.title);}",
          "{w.key('name');w.string(instance.name);}",
          "{w.key('views');w.integer(instance.views);}",
          "{w.key('score');w.value(instance.score);}",
          "{w.key('is_live');w.value(_liveCast.set(instance.live));}",
          "{w.key('published_at');w.dateTime(instance.publishedAt);}",
          "{w.key('ends_at');w.dateTime(instance.endsAt);}",
          "{w.key('meta');w.value(_metaCast.set(instance.meta));}",
          "{w.key('created_at');w.dateTime(instance.createdAt);}",
          "{w.key('updated_at');",
          "if(all||!hide.contains('children'))"
              "{w.key('children');w.value(instance.children);}",
          "List<String>preload=getPreload();",
          "if(preload.contains('parentPost')&&"
              "(all||!hide.contains('parent_post')))"
              "{w.key('parent_post');w.value(instance.parentPost);}",
          "if(all||!hide.contains('label'))"
              "{w.key('label');w.value(instance.label);}",
          'w.endObject();',
        ];
        int at = flat.indexOf('voidwriteJson(JsonWriterw)');
        expect(at, isNot(-1));
        for (String write in writes) {
          int next = flat.indexOf(write, at);
          expect(next, isNot(-1), reason: write);
          at = next;
        }
      });

      test(
        'readJson(): each column key of toJson(), with the same value',
        () async {
          String out = await _generate(
            model,
            modelClass: modelClass,
            jsonWriter: true,
          );
          String flat = out.replaceAll(RegExp(r'\s'), '');
          expect(
            flat,
            contains(
              'classPostGeneratorextendsModel<Post>'
              'implementsJsonWritable,JsonReadable{',
            ),
          );
          List<String> reads = <String>[
            'Object?readJson(Stringkey,Object?missing){',
            r'List<String>?hide=$jsonHidden;',
            'if(hide==null||runtimeType!=Post||hide.contains(key)){'
                'returnmissing;}',
            "case'id':returninstance.id;",
            "case'title':returninstance.title;",
            "case'is_live':return_liveCast.set(instance.live);",
            "case'published_at':returninstance.publishedAt?.toIso8601String();",
            "case'ends_at':returninstance.endsAt;",
            "case'meta':return_metaCast.set(instance.meta);",
            "case'created_at':returninstance.createdAt?.toIso8601String();",
            '}returnmissing;}',
          ];
          int at = flat.indexOf('Object?readJson(');
          expect(at, isNot(-1));
          for (String read in reads) {
            int next = flat.indexOf(read, at);
            expect(next, isNot(-1), reason: read);
            at = next;
          }

          /// relations and computed values come from the toJson() map that
          /// the template engine keeps for the render
          String body = flat.substring(flat.indexOf('Object?readJson('));
          for (String key in <String>['children', 'parent_post', 'label']) {
            expect(body, isNot(contains("case'$key'")), reason: key);
          }
        },
      );

      test('readJson(): not made with an older dox_annotation', () async {
        String out = await _generate(
          model,
          modelClass: modelClass,
          jsonWriter: true,
          jsonReadable: false,
        );
        expect(out, contains('void writeJson'));
        expect(out, isNot(contains('readJson')));
        expect(out, isNot(contains('JsonReadable')));
      });

      test('readJson(): not made when writeJson() is not made', () async {
        String out = await _generate(
          '''
@DoxModel()
class Tag {
  @Column()
  String? name;

  Map<String, dynamic> toJson() => <String, dynamic>{};
}
''',
          modelClass: modelClass,
          jsonWriter: true,
        );
        expect(out, isNot(contains('readJson')));
      });

      test('with soft deletes', () async {
        String out = await _generate(
          '''
@DoxModel(softDelete: true)
class Note {
  @Column()
  String? name;
}
''',
          modelClass: modelClass,
          jsonWriter: true,
        );
        expect(
          out.replaceAll(RegExp(r'\s'), ''),
          contains(
            'extendsModel<Note>withSoftDeletes<Note>'
            'implementsJsonWritable,JsonReadable{',
          ),
        );
      });

      test('an older dox_orm or dox_annotation: not made', () async {
        /// (the Model class, a dox_annotation with JsonWriter)
        for ((String, bool) older in <(String, bool)>[
          ('class Model<T> {}', false),
          ('class Model<T> {}', true),
          (modelClass, false),
          // classes of the app with the same names do not count
          ('class JsonWriter {} class JsonWritable {} $modelClass', false),
        ]) {
          String out = await _generate(
            model,
            modelClass: older.$1,
            jsonWriter: older.$2,
          );
          expect(out, isNot(contains('writeJson')), reason: '$older');
          expect(out, isNot(contains('JsonWritable')), reason: '$older');
        }
      });

      test('a model with its own JSON method: not made', () async {
        for (String method in <String>[
          'Map<String, dynamic> toJson() => <String, dynamic>{};',
          'Map<String, dynamic> toMap() => <String, dynamic>{};',
          'Map<String, dynamic> columnsToMap() => <String, dynamic>{};',
          'Map<String, dynamic> convertToMap(dynamic i) => <String, dynamic>{};',
          'void setComputedValues(Map<String, dynamic> map) {}',
          'void writeJson(Object w) {}',
        ]) {
          String out = await _generate(
            '''
@DoxModel()
class Tag {
  @Column()
  String? name;

  $method
}
''',
            modelClass: modelClass,
            jsonWriter: true,
          );
          expect(out, isNot(contains('void writeJson')), reason: method);
          expect(out, isNot(contains('JsonWritable')), reason: method);
        }
      });

      test('a JSON method from a mixin of a mixin: not made', () async {
        String out = await _generate(
          '''
mixin Loud {
  Map<String, dynamic> toJson() => <String, dynamic>{};
}

mixin Louder on Object implements Loud {}

mixin Top on Loud {}

@DoxModel()
class Tag with Loud, Top {
  @Column()
  String? name;
}
''',
          modelClass: modelClass,
          jsonWriter: true,
        );
        expect(out, isNot(contains('writeJson')));
      });

      test('a JSON method from a mixin: not made', () async {
        String out = await _generate(
          '''
mixin Loud {
  Map<String, dynamic> toJson() => <String, dynamic>{};
}

@DoxModel()
class Tag with Loud {
  @Column()
  String? name;
}
''',
          modelClass: modelClass,
          jsonWriter: true,
        );
        expect(out, isNot(contains('writeJson')));
      });

      /// a Model with the JSON members, like the one of dox_orm. A mixin
      /// `on Model` brings these into the supertypes of the model.
      const String fullModel = r'''
class Model<T> {
  List<String>? get $jsonHidden => null;
  Map<String, dynamic> toJson() => <String, dynamic>{};
  Map<String, dynamic> toMap() => <String, dynamic>{};
  Map<String, dynamic> columnsToMap() => <String, dynamic>{};
  Map<String, dynamic> convertToMap(dynamic i) => <String, dynamic>{};
  void setComputedValues(Map<String, dynamic> map) {}
  Future<int> delete() async => 0;
}
''';

      /// a mixin `on Model` in another library, like HasRoles of
      /// dox_permission: methods and private state only
      const Map<String, String> rolesFile = <String, String>{
        'a|lib/roles.dart': '''
import 'annotations.dart';

mixin Base<T> on Model<T> {
  bool _seen = false;
  bool get seen => _seen;
}

mixin HasRoles<T> on Base<T> {
  Future<bool> hasRole(String name) async => seen;

  @override
  Future<int> delete() async => 0;
}
''',
      };

      test('a method-only mixin on Model (and on a mixin): made', () async {
        String out = await _generate(
          '''
@DoxModel()
class Tag extends TagGenerator with Base<Tag>, HasRoles<Tag> {
  @Column()
  String? name;
}
''',
          imports: "import 'roles.dart';",
          files: rolesFile,
          modelClass: fullModel,
          jsonWriter: true,
        );
        expect(out, contains('void writeJson'));
        expect(out, contains('implements JsonWritable, JsonReadable'));
      });

      test('a mixin on Model with a JSON member: not made', () async {
        for (String member in <String>[
          'Map<String, dynamic> toJson() => <String, dynamic>{};',
          'Map<String, dynamic> toMap() => <String, dynamic>{};',
          'Map<String, dynamic> columnsToMap() => <String, dynamic>{};',
          'Map<String, dynamic> convertToMap(dynamic i) => <String, dynamic>{};',
          'void setComputedValues(Map<String, dynamic> map) {}',
          'void writeJson(Object w) {}',
          r'List<String>? get $jsonHidden => const <String>[];',
        ]) {
          for (String using in <String>['Loud<Tag>', 'Quiet<Tag>']) {
            String out = await _generate(
              '''
@DoxModel()
class Tag extends TagGenerator with $using {
  @Column()
  String? name;
}
''',
              imports: "import 'loud.dart';",
              files: <String, String>{
                'a|lib/loud.dart':
                    '''
import 'annotations.dart';

mixin Loud<T> on Model<T> {
  @override
  $member
}

// the member comes from a mixin of a mixin
mixin Quiet<T> on Loud<T> {}
''',
              },
              modelClass: fullModel,
              jsonWriter: true,
            );
            expect(
              out,
              isNot(contains('void writeJson')),
              reason: '$member $using',
            );
            expect(
              out,
              isNot(contains('JsonWritable')),
              reason: '$member $using',
            );
          }
        }
      });

      test('a column with beforeSave: not made', () async {
        String out = await _generate(
          '''
@DoxModel()
class Tag {
  @Column(beforeSave: slug)
  String? name;

  static String? slug(Map<String, dynamic> map) => null;
}
''',
          modelClass: modelClass,
          jsonWriter: true,
        );
        expect(out, isNot(contains('writeJson')));
      });

      test('the same key two times: not made', () async {
        String out = await _generate(
          '''
@DoxModel()
class Tag {
  @Column()
  String? name;

  @Computed(name: 'name')
  String get shown => 'x';
}
''',
          modelClass: modelClass,
          jsonWriter: true,
        );
        expect(out, isNot(contains('writeJson')));
      });
    });
  });
}
