---
date:
  created: 2026-12-10
authors:
  - dox
categories:
  - Releases
tags:
  - release
  - auth
  - permissions
slug: roles-and-permissions
---

# Roles and permissions in Dox

Dox has a new package, `dox_permission`. It keeps roles and permissions in the database. A user gets roles and permissions, and the checks of `dox_auth` that you already use read them.

<!-- more -->

> **Key takeaways**
>
> - **Roles and permissions are rows, not code.** An admin page can change them without a deploy.
> - **Your routes stay the same.** `Can`, `req.can()`, `req.authorize()` and `Gate.allows()` check the permissions.
> - **A gate or a policy always decides first.** A permission can never allow what a gate or a policy denies.
> - **One query for each user model.** The first check reads all the names. The next checks use memory.
> - **Postgres, MySQL and SQLite.** Int, uuid or text user ids.

## Why a package

A gate or a policy of `dox_auth` is code. It is the correct tool for a rule such as "the author can edit the post". But many apps also need rules that change while the app runs: a new role for the support team, or one more permission for an editor. Those rules belong in the database.

`dox_permission` adds them on top of `dox_auth`. It does not replace gates and policies.

## Install

```bash
dart pub add dox_permission
dox permission:table
dox migrate
```

`dox permission:table` writes a migration for five tables: `roles`, `permissions`, `role_permissions`, `user_roles` and `user_permissions`. Use `--uuid` or `--string-ids` when your user ids are not int.

Add the provider in `lib/`, then run `dart run build_runner build`:

```dart
import 'package:dox_permission/dox_permission.dart';

class AppPermissionProvider extends PermissionProvider {}
```

Add `HasRoles` to the user model:

```dart
@DoxModel()
class User extends UserGenerator with HasRoles<User> {}
```

## Give a role to a user

Create the roles and permissions one time, for example in a seeder:

```dart
await Permission.findOrCreate('edit posts');
await Permission.findOrCreate('delete posts');

Role editor = await Role.findOrCreate('editor');
await editor.syncPermissions(<String>['edit posts', 'delete posts']);
```

Then give the role to a user:

```dart
await user.assignRole('editor');

await user.hasRole('editor'); // true
await user.hasPermissionTo('edit posts'); // true, through the role
```

A user can also have a direct permission, which belongs to that one user and not to a role:

```dart
await user.givePermissionTo('publish posts');
```

## Protect a route

A permission name works where an ability name works:

```dart
Route.put('/posts/{id}', <dynamic>[
  AuthMiddleware(),
  Can('edit posts'),
  postController.update,
]);
```

For a role, use the `HasRole` middleware:

```dart
Route.get('/admin', <dynamic>[
  AuthMiddleware(),
  HasRole('admin'),
  adminController.index,
]);
```

A guest gets a `401`. A user without the role or the permission gets a `403`.

In a controller, the usual calls work:

```dart
await req.authorize('edit posts');
if (await req.can('delete posts')) { ... }
if (await req.hasRole('admin')) { ... }
```

## A gate or a policy decides first

The package adds a fallback to the `Gate`. The `Gate` asks it only when no `Gate.before` hook, no gate and no policy has the ability. Thus a permission can never allow an ability that your code denies.

Give permissions names that no gate or policy uses, such as `edit posts` and not `update`.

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

## Roles are models

`Role` and `Permission` are `dox_orm` models. The model queries and the relations work on them:

```dart
List<Role> roles = await Role().preload('permissions').orderBy('name').get();
Pagination<Role> page = await Role().paginate(currentPage: 1, perPage: 20);
```

A controller can return a role, and the client gets JSON. Thus an API for an admin page is a small controller. The package also gives the correct HTTP status for its errors:

| Error | Status |
| --- | --- |
| No role or permission has the name | `404` |
| The name is not valid | `422` |
| A rename to a name that is taken | `409` |

## When a change is seen

The first check of a user model reads its role and permission names in one query. The model keeps them, so the next checks in the same request run no query. A write through the user model clears them.

`JwtAuthDriver(userCacheTtl: ...)` keeps user models between requests. Each change through the package drops the changed users from that cache after the commit. With `revocation: true`, all isolates and servers load these users again on the next request. Without it, only the isolate that made the change does, and the others see the change after `userCacheTtl`. We recommend `revocation: true` together with this package.

## What is not in this version

- Teams (roles for each team or tenant).
- Wildcard permissions, such as `posts.*`.

Tell us in a [GitHub issue](https://github.com/dartondox/dox-auth/issues) if your app needs one of these.

## Versions

| Package | New version |
| --- | --- |
| `dox_permission` | 3.2.3 (first version) |
| `dox_auth` | 3.2.3 |
| `dox_builder` | 3.2.5 |

`dox_auth` 3.2.3 adds `Gate.fallback` and `Auth.forgetCachedUser`, which the package uses. `dox_builder` 3.2.5 keeps the fast JSON writer for a model with a mixin such as `HasRoles`. Run `dart run build_runner build` again after the update.

The full guide is on the [Roles and permissions](/latest/packages/permission/) page.
