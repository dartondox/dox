---
icon: lucide/key-round
---

# Permission

`dox_permission` keeps roles and permissions in the database, and the gates of `dox_auth` check them.

A **permission**, like edit posts, is one thing that a user may do. A **role**, like editor, is a list of permissions. A user gets roles, and can also get permissions directly. Use it when an admin must change at run time who may do what. For rules in code, use [gates and policies](../security/authorization.md).

## Setup

Add the package. It needs [`dox_auth`](../security/authentication.md) and the [ORM](../database/index.md):

```bash
dart pub add dox_permission
```

### Creating the tables

`dox permission:table` writes a migration for the `roles`, `permissions`, `role_permissions`, `user_roles` and `user_permissions` tables:

```bash
dox permission:table
dox migrate
```

| Flag | Meaning |
| --- | --- |
| `--uuid` | The users have uuid ids. |
| `--string-ids` | The users have text ids. |

### Linking the tables to the users table

With `--users-table`, the database removes the roles and permissions of a user when the user row is deleted, also by a query delete. Use it only when all users are in that one table:

```bash
dox permission:table --users-table=users
```

`--users-key=uid` gives the key column of the users table, when it is not `id`.

!!! warning
    Do not use `--users-table` with [more than one user model](#more-than-one-user-model). A role for an admin fails when no user has the same id, and a delete of a user also removes the roles of the admin with the same id.

### Adding the provider

Add a provider that extends `PermissionProvider`, so that every isolate checks the permissions:

```dart title="lib/providers/permission_provider.dart"
import 'package:dox_permission/dox_permission.dart';

class AppPermissionProvider extends PermissionProvider {}
```

Run `dart run build_runner build` to add the provider to `lib/generated/container.g.dart`.

When the tables are not on the default database connection, give the connection name:

```dart
class AppPermissionProvider extends PermissionProvider {
  AppPermissionProvider() : super(connection: 'mysql');
}
```

### Adding the mixin to the user model

Add `HasRoles` to the user model, to give it the role and permission methods:

```dart title="lib/app/models/user/user.model.dart"
import 'package:dox_permission/dox_permission.dart';

@DoxModel()
class User extends UserGenerator with HasRoles<User> {}
```

## Creating roles and permissions

Create each permission and each role one time, for example in a [seeder](../database/seeders.md). `findOrCreate` gives the row, and makes it when it is not there:

```dart
await Permission.findOrCreate('edit posts');
Role editor = await Role.findOrCreate('editor');
```

A name has 1 to 255 characters, with no space at the start or end. Another name throws `InvalidNameException`. `Admin` and `admin` are two names.

!!! warning
    All user models share the roles and the permissions. If `User` and `Admin` both use the role `editor`, a change to its permissions changes both.

### Finding a role or a permission

`findByName` gives the row. It throws `RoleNotFoundException` or `PermissionNotFoundException` when there is none:

```dart
Role editor = await Role.findByName('editor');
Permission edit = await Permission.findByName('edit posts');
```

### Renaming a role or a permission

`rename` gives the role or the permission a new name. The users and roles that have it keep it. A name that another row has throws `NameTakenException`:

```dart
await editor.rename('writer');
```

### Deleting a role or a permission

`delete` removes the row, and takes it from every user and role that has it:

```dart
await editor.delete();
```

## Listing roles and permissions

`Role` and `Permission` are models, so the [model queries](../database/model/index.md) work on them.

### Listing roles with their permissions

`preload('permissions')` fills `role.permissions`, for example for an admin page:

```dart
List<Role> roles = await Role().preload('permissions').get();
```

### Listing permissions with their roles

`preload('roles')` fills `permission.roles`:

```dart
List<Permission> all = await Permission().preload('roles').get();
```

### Querying roles

Filter, count or paginate the roles like any other model:

```dart
List<Role> found = await Role().where('name', 'editor').get();
int total = await Role().count();
Pagination<Role> page = await Role()
    .orderBy('name')
    .paginate(currentPage: 1, perPage: 20);
```

### Returning a role as JSON

Return a role from a controller. The JSON has `id`, `name`, `created_at` and `updated_at`, and `permissions` when you preload them:

```dart
Future<Role?> show(DoxRequest req, String name) {
  return Role()
      .preload('permissions')
      .where('name', name)
      .getFirst();
}
```

## Permissions of a role

A user with the role has every permission of the role.

### Giving a permission to a role

Give one permission to the role. A name that is not in the database throws `PermissionNotFoundException`:

```dart
await editor.givePermissionTo('edit posts');
```

### Taking a permission from a role

Take one permission from the role:

```dart
await editor.revokePermissionTo('edit posts');
```

### Setting all permissions of a role

`syncPermissions` gives the role exactly this list, and takes the others. When a name is not found, nothing changes:

```dart
await editor.syncPermissions(<String>['edit posts', 'delete posts']);
```

### Reading the permissions of a role

Check one permission, or get all the names:

```dart
bool canEdit = await editor.hasPermissionTo('edit posts');
List<String> names = await editor.permissionNames();
```

## Roles of a user

### Giving a role to a user

Give one role to the user. A name that is not in the database throws `RoleNotFoundException`:

```dart
await user.assignRole('editor');
```

### Taking a role from a user

Take one role from the user:

```dart
await user.removeRole('editor');
```

### Setting all roles of a user

`syncRoles` gives the user exactly this list, and takes the others. When a name is not found, nothing changes:

```dart
await user.syncRoles(<String>['editor', 'writer']);
```

### Checking a role

Check one role, one of a list, or all of a list. A name that is not in the database gives false:

```dart
await user.hasRole('admin');
await user.hasAnyRole(<String>['admin', 'editor']);
await user.hasAllRoles(<String>['admin', 'editor']);
```

### Reading the roles of a user

Get the names of all roles of the user:

```dart
List<String> roles = await user.roleNames();
```

## Direct permissions of a user

A **direct permission** belongs to one user, not to a role. Use it for an exception, like one writer who may also publish.

### Giving a permission to a user

Give one permission to the user. A name that is not in the database throws `PermissionNotFoundException`:

```dart
await user.givePermissionTo('publish posts');
```

### Taking a permission from a user

Take one direct permission from the user. A permission from a role stays:

```dart
await user.revokePermissionTo('publish posts');
```

### Setting all direct permissions of a user

`syncPermissions` gives the user exactly this list of direct permissions, and takes the other direct ones:

```dart
await user.syncPermissions(<String>['publish posts']);
```

### Checking a permission

`hasPermissionTo` is true for a direct permission and for a permission from a role. `hasDirectPermission` is true only for a direct one:

```dart
await user.hasPermissionTo('edit posts');
await user.hasDirectPermission('publish posts');
```

### Reading the permissions of a user

Get the names of all permissions of the user, direct and from roles:

```dart
List<String> names = await user.permissionNames();
```

## Checking a permission on a route

Use the [`Can`](../security/authorization.md#authorizing-on-a-route) middleware with the permission name. Put it after `AuthMiddleware`:

```dart
Route.put('/posts/{id}', <dynamic>[
  AuthMiddleware(),
  Can('edit posts'),
  postController.update,
]);
```

A guest gets 401, and a user without the permission gets 403.

!!! warning
    A gate or a policy decides first. When a gate or a policy of any model has an ability with the same name, the permission is not asked. Give permissions names that no gate or policy uses, like `edit posts` and not `update`.

## Checking a permission in a controller

`req.can`, `req.cannot` and `req.authorize` check the permission of the user of `req.auth`:

```dart
Future<Post> update(DoxRequest req, Post post) async {
  await req.authorize('edit posts');
  // ...
  return post;
}
```

With a user model in your hand, `Gate.allows(user, 'edit posts')` does the same check.

### Using a permission in a policy

A policy that also wants a permission asks the user for it:

```dart
class PostPolicy extends Policy<User, Post> {
  Future<bool> update(User user, Post post) async {
    return post.userId == user.id ||
        await user.hasPermissionTo('edit posts');
  }

  @override
  Map<String, Function> get abilities => <String, Function>{
    Ability.update: update,
  };
}
```

## Checking a role on a route

`HasRole` lets only users with the role through. Put it after `AuthMiddleware`:

```dart
Route.get('/admin', <dynamic>[
  AuthMiddleware(),
  HasRole('admin'),
  adminController.index,
]);
```

`HasRole.any` lets a user through who has at least one of the roles:

```dart
Route.get('/staff', <dynamic>[
  AuthMiddleware(),
  HasRole.any(<String>['admin', 'editor']),
  staffController.index,
]);
```

A guest gets 401, or 403 with the [`forbidGuest`](../security/authorization.md#auth-flags) flag. A user without the role gets 403.

## Checking a role in a controller

`req.hasRole`, `req.hasAnyRole` and `req.hasAllRoles` check the roles of the user of `req.auth`. A guest has no role:

```dart
if (await req.hasRole('admin')) {
  // ...
}
await req.hasAnyRole(<String>['admin', 'editor']);
await req.hasAllRoles(<String>['admin', 'editor']);
```

## Building a roles API

A controller for an admin page lists, creates, changes and deletes roles. It does not catch the errors of the package, because Dox answers for them (see [Errors](#errors)):

```dart title="lib/app/http/controllers/role.controller.dart"
import 'package:dox_core/dox_core.dart';
import 'package:dox_permission/dox_permission.dart';

@Inject()
class RoleController {
  Future<List<Role>> index(DoxRequest req) {
    return Role().preload('permissions').orderBy('name').get();
  }

  Future<Role> store(DoxRequest req) async {
    Role role = await Role.findOrCreate('${req.input('name')}');
    await role.syncPermissions(_permissions(req));
    return role;
  }

  Future<Role> update(DoxRequest req, String name) async {
    Role role = await Role.findByName(name);
    Object? newName = req.input('name');
    if (newName is String) await role.rename(newName);
    await role.syncPermissions(_permissions(req));
    return role;
  }

  Future<Map<String, bool>> destroy(DoxRequest req, String name) async {
    await (await Role.findByName(name)).delete();
    return <String, bool>{'deleted': true};
  }

  List<String> _permissions(DoxRequest req) {
    Object? names = req.input('permissions');
    return names is List ? names.cast<String>() : <String>[];
  }
}
```

Put the routes after `AuthMiddleware` and `HasRole`, so that only an admin can change roles:

```dart title="lib/routes/api.dart"
List<dynamic> admin = <dynamic>[AuthMiddleware(), HasRole('admin')];

Route.get('/roles', <dynamic>[...admin, (RoleController c) => c.index]);
Route.post('/roles', <dynamic>[...admin, (RoleController c) => c.store]);
Route.put('/roles/{name}', <dynamic>[
  ...admin,
  (RoleController c) => c.update,
]);
Route.delete('/roles/{name}', <dynamic>[
  ...admin,
  (RoleController c) => c.destroy,
]);
```

## Errors

When your code does not catch an error of the package, the client gets this answer:

| Error | Status | When |
| --- | --- | --- |
| `RoleNotFoundException` | 404 | No role has the name. |
| `PermissionNotFoundException` | 404 | No permission has the name. |
| `InvalidNameException` | 422 | The name is empty, has a space at the start or end, or has more than 255 characters. |
| `NameTakenException` | 409 | A rename to a name that another role or permission has. |

The JSON has a `code` and a `message`, like `{"code": "role_not_found", "message": "No role named nope."}`.

## Seeing a change

A user model reads its roles and permissions on the first check, and keeps them. A change that you make on that model is seen at once. After a change to a role, call `forgetPermissions` on a user model that was already checked:

```dart
await editor.givePermissionTo('delete posts');
user.forgetPermissions();
await user.hasPermissionTo('delete posts'); // true
```

### With the JWT user cache

With [`userCacheTtl`](../security/authentication.md#caching-the-user) on the JWT driver, requests share one user model for that time. Each change that you make with this package drops the users that it changes from that cache.

!!! warning
    Turn on `revocation` on the JWT driver. With it off, only the isolate that makes the change drops the users. The other isolates and servers keep the old roles and permissions until `userCacheTtl` ends.

```dart
JwtAuthDriver(
  secret: SecretKey(env.appKey),
  revocation: true,
  userCacheTtl: const Duration(minutes: 1),
);
```

### After a change to the tables by hand

`forgetCachedUsers` drops the users that have the role at that time. Call it after you change the permissions of a role with your own queries:

```dart
await editor.forgetCachedUsers();
```

For a user whose role you removed with your own query, call `Auth.forgetCachedUser` with that user:

```dart
await Auth.forgetCachedUser(user);
```

## Deleting users

`user.delete()` and `user.forceDelete()` also remove the roles and direct permissions of the user. A soft delete keeps them.

!!! warning
    A query delete, like `User().where('id', 1).delete()`, does not remove them. A new user with the same id then gets the old roles. Delete the user through its model, or make the tables with [`--users-table`](#linking-the-tables-to-the-users-table).

## More than one user model

Each user model has its own rows, so the user with id 1 and the admin with id 1 do not share roles. Add `HasRoles` to each model:

```dart
@DoxModel()
class Admin extends AdminGenerator with HasRoles<Admin> {}
```

## Writing the migration yourself

`PermissionTables.up` makes the tables, and `PermissionTables.down` drops them. The options are `uuidIds`, `stringIds`, `usersTable` and `usersKey`, the same as the flags:

```dart
class CreatePermissionTables extends Migration {
  @override
  Future<void> up(Schema schema) async {
    await PermissionTables.up(schema);
  }

  @override
  Future<void> down(Schema schema) async {
    await PermissionTables.down(schema);
  }
}
```

## Testing

In a test with no providers, `Permissions.register` turns on the permission check. Call it again after `Gate.flush()`:

```dart
setUp(() {
  Gate.flush();
  Permissions.register();
});
```

## Next steps

- [Authorization](../security/authorization.md): gates and policies, for rules in code.
- [Authentication](../security/authentication.md): log the user in.
- [Seeders](../database/seeders.md): create the roles and permissions.
