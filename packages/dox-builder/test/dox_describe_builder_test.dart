import 'dart:convert';
import 'dart:io';

import 'package:build/build.dart';
import 'package:build_test/build_test.dart';
import 'package:dox_builder/dox_builder.dart';
import 'package:test/test.dart';

/// a small copy of the annotations of dox_orm
const String _orm = '''
export 'package:dox_annotation/dox_annotation.dart';
class Column {
  final String? name;
  const Column({this.name});
}
mixin SoftDeletes<T> {}
class Computed {
  final String? name;
  const Computed({this.name});
}
class Scope {
  final bool global;
  const Scope({this.global = false});
}
class BelongsTo {
  final Type model;
  final String? foreignKey;
  final String? localKey;
  const BelongsTo(this.model, {this.foreignKey, this.localKey});
}
class HasMany {
  final Type model;
  final String? foreignKey;
  final bool? eager;
  const HasMany(this.model, {this.foreignKey, this.eager});
}
class ManyToMany {
  final Type model;
  final String? pivotTable;
  final List<String>? withPivot;
  const ManyToMany(this.model, {this.pivotTable, this.withPivot});
}
class HasManyThrough {
  final Type model;
  final Type through;
  const HasManyThrough(this.model, {required this.through});
}
class MorphMany {
  final Type model;
  final String name;
  const MorphMany(this.model, this.name);
}
class MorphTo {
  final String? name;
  const MorphTo({this.name});
}
''';

const String _models = '''
import 'package:dox_orm/dox_orm.dart';
part 'tag.dart';

@DoxModel(table: 'people', primaryKey: 'person_id', softDelete: true)
class User {
  List<String> get hidden => <String>['password'];

  @Column()
  String? name;

  @Column(name: 'mail')
  late String email;

  @HasMany(BlogPost, foreignKey: 'author_id', eager: true)
  List<BlogPost> posts = <BlogPost>[];

  @HasManyThrough(Tag, through: BlogPost)
  List<Tag> tags = <Tag>[];

  @Computed()
  String get fullName => '';

  @Scope()
  static Object active(Object q) => q;
}

@DoxModel(timestamps: false)
class BlogPost {
  @Column()
  String? title;

  @BelongsTo(User)
  User? author;

  @ManyToMany(Tag, withPivot: <String>['sort'])
  List<Tag> tags = <Tag>[];

  @MorphMany(Tag, 'taggable')
  List<Tag> morphs = <Tag>[];
}

class NotAModel {}
''';

const String _tag = '''
part of 'models.dart';

@DoxModel(primaryKeyType: String)
class Tag {
  @MorphTo()
  Object? taggable;
}
''';

/// the JSON file of the builder, or null when it made none
Future<Map<String, dynamic>?> _describe(Map<String, String> files) async {
  TestReaderWriter io = TestReaderWriter(rootPackage: 'a', flattenOutput: true);
  await testBuilder(
    buildDoxDescribe(BuilderOptions.empty),
    <String, String>{
      'dox_annotation|lib/dox_annotation.dart': File(
        '../dox-annotation/lib/src/dox_model.dart',
      ).readAsStringSync(),
      'dox_orm|lib/dox_orm.dart': _orm,
      ...files,
    },
    rootPackage: 'a',
    readerWriter: io,
    flattenOutput: true,
  );
  AssetId id = AssetId('a', DoxDescribeBuilder.output);
  if (!io.testing.exists(id)) return null;
  return jsonDecode(io.testing.readString(id)) as Map<String, dynamic>;
}

Map<String, dynamic> _named(Object? list, String name) {
  for (Object? item in list! as List<dynamic>) {
    Map<String, dynamic> map = item! as Map<String, dynamic>;
    if (map['name'] == name) return map;
  }
  throw StateError('$name is not in $list');
}

void main() {
  late Map<String, dynamic> json;

  setUpAll(() async {
    json = (await _describe(<String, String>{
      'a|lib/models.dart': _models,
      'a|lib/tag.dart': _tag,
    }))!;
  });

  test('lists each model once, with the file that has it', () {
    expect(json['describe'], 1);
    List<dynamic> models = json['models'] as List<dynamic>;
    expect(models, hasLength(3));
    expect(_named(models, 'User')['file'], 'lib/models.dart');
    // a part file
    expect(_named(models, 'Tag')['file'], 'lib/tag.dart');
  });

  test('a model has its table, columns and members', () {
    Map<String, dynamic> user = _named(json['models'], 'User');
    expect(user['table'], 'people');
    expect(user, isNot(contains('defaults')));
    expect(user['primary_key'], 'person_id');
    expect(user['timestamps'], isTrue);
    expect(user['soft_deletes'], isTrue);
    expect(user['hidden'], <String>['password']);
    expect(user['computed'], <String>['fullName']);
    expect(user['scopes'], <String>['active']);
    List<dynamic> fields = user['fields'] as List<dynamic>;
    expect(
      <Object?>[for (dynamic f in fields) f['column']],
      <String>['person_id', 'name', 'mail', 'created_at', 'updated_at'],
    );
    expect(_named(fields, 'email'), <String, dynamic>{
      'name': 'email',
      'column': 'mail',
      'type': 'String',
      'nullable': false,
    });
    expect(_named(fields, 'name')['nullable'], isTrue);
  });

  test('a table with no name in the code is marked as a default', () {
    Map<String, dynamic> post = _named(json['models'], 'BlogPost');
    expect(post['table'], 'blog_post');
    expect(post['defaults'], <String>['table']);
    expect(post['timestamps'], isFalse);
    expect(post['fields'], hasLength(2));
    Map<String, dynamic> tag = _named(json['models'], 'Tag');
    expect(_named(tag['fields'], 'id')['type'], 'String');
  });

  test('a relation has its keys, and the ones that are defaults', () {
    Map<String, dynamic> user = _named(json['models'], 'User');
    expect(_named(user['relations'], 'posts'), <String, dynamic>{
      'name': 'posts',
      'type': 'HasMany',
      'model': 'BlogPost',
      'foreign_key': 'author_id',
      'local_key': 'person_id',
      'eager': true,
      'defaults': <String>['local_key'],
    });
    expect(_named(user['relations'], 'tags'), <String, dynamic>{
      'name': 'tags',
      'type': 'HasManyThrough',
      'model': 'Tag',
      'through': 'BlogPost',
      'foreign_key': 'user_id',
      'local_key': 'person_id',
      'through_foreign_key': 'blog_post_id',
      'through_local_key': 'id',
      'defaults': <String>[
        'foreign_key',
        'local_key',
        'through_foreign_key',
        'through_local_key',
      ],
    });
    Map<String, dynamic> post = _named(json['models'], 'BlogPost');
    Map<String, dynamic> author = _named(post['relations'], 'author');
    expect(author['foreign_key'], 'user_id');
    // the key of the owner, not of the post
    expect(author['local_key'], 'person_id');
    Map<String, dynamic> tags = _named(post['relations'], 'tags');
    expect(tags['pivot_table'], 'blog_post_tag');
    expect(tags['pivot_foreign_key'], 'blog_post_id');
    expect(tags['pivot_related_foreign_key'], 'tag_id');
    expect(tags['with_pivot'], <String>['sort']);
    Map<String, dynamic> morphs = _named(post['relations'], 'morphs');
    expect(morphs['type_column'], 'taggable_type');
    expect(morphs['id_column'], 'taggable_id');
  });

  test('a MorphTo has no model', () {
    Map<String, dynamic> tag = _named(json['models'], 'Tag');
    expect(_named(tag['relations'], 'taggable'), <String, dynamic>{
      'name': 'taggable',
      'type': 'MorphTo',
      'morph_name': 'taggable',
      'type_column': 'taggable_type',
      'id_column': 'taggable_id',
      'defaults': <String>['type_column', 'id_column'],
    });
  });

  test('an import with a prefix is not in the names', () async {
    Map<String, dynamic> json = (await _describe(<String, String>{
      'a|lib/role.dart': '''
import 'package:dox_orm/dox_orm.dart';
enum Status { on }
@DoxModel()
class Role {}
''',
      'a|lib/user.dart': '''
import 'package:dox_orm/dox_orm.dart';
import 'role.dart' as o;
@DoxModel()
class User {
  @Column()
  List<o.Status>? status;
  @BelongsTo(o.Role)
  o.Role? role;
  @HasManyThrough(o.Role, through: o.Role)
  List<o.Role> roles = <o.Role>[];
}
''',
    }))!;
    Map<String, dynamic> user = _named(json['models'], 'User');
    expect(_named(user['fields'], 'status')['type'], 'List<Status>');
    expect(_named(user['relations'], 'role')['model'], 'Role');
    expect(_named(user['relations'], 'roles')['through'], 'Role');
  });

  test('members that the code of the model sets', () async {
    Map<String, dynamic> json = (await _describe(<String, String>{
      'a|lib/models.dart': '''
import 'package:dox_orm/dox_orm.dart';
const List<String> secrets = <String>['a'];
mixin Hides {
  List<String> get hidden => <String>['b'];
}
@DoxModel(timestamps: false)
class Own {
  String get tableName => 'people';
  List<String> hidden = <String>['x'];
  List<String> get visibleFields => secrets;
  @Column()
  DateTime? createdAt;
}
@DoxModel()
class Mixed with Hides {
  String get tableName => 'a' + 'b';
  List<String> get visibleFields => <String>[...secrets, 'c'];
}
''',
    }))!;
    Map<String, dynamic> own = _named(json['models'], 'Own');
    expect(own['table'], 'people');
    expect(own, isNot(contains('defaults')));
    expect(own['timestamps'], isFalse);
    expect(own['hidden'], <String>['x']);
    // not a plain list: not known, and not empty
    expect(own['visible'], isNull);
    Map<String, dynamic> mixed = _named(json['models'], 'Mixed');
    expect(mixed['table'], isNull);
    expect(mixed['hidden'], <String>['b']);
    expect(mixed['visible'], isNull);
  });

  test('soft deletes, hidden and foreign keys that the class sets', () async {
    Map<String, dynamic> json = (await _describe(<String, String>{
      'a|lib/models.dart': '''
import 'package:dox_orm/dox_orm.dart';
@DoxModel()
class Admin extends AdminGenerator with SoftDeletes<Admin> {
  Admin() {
    hidden = <String>['secret'];
  }
  String get foreignKeyName => 'admin_uid';
  @HasMany(Note)
  List<Note> notes = <Note>[];
}
@DoxModel()
class Note {
  Note();
  @BelongsTo(Admin)
  Admin? admin;
}
''',
    }))!;
    Map<String, dynamic> admin = _named(json['models'], 'Admin');
    expect(admin['soft_deletes'], isTrue);
    expect(admin['hidden'], isNull);
    expect(_named(admin['relations'], 'notes')['foreign_key'], 'admin_uid');
    Map<String, dynamic> note = _named(json['models'], 'Note');
    expect(note['soft_deletes'], isFalse);
    expect(note['hidden'], isEmpty);
    expect(_named(note['relations'], 'admin')['foreign_key'], 'admin_uid');
  });

  test('a package with no models gets no file', () async {
    expect(
      await _describe(<String, String>{'a|lib/a.dart': 'class A {}'}),
      isNull,
    );
  });
}
