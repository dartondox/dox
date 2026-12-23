---
icon: lucide/timer
---

# Rate limiting

`RateLimit` is a middleware that stops a client that sends too many requests.

Use it on login, sign up and other routes that bots attack.

## Limiting a route

Add `RateLimit` to the route. The defaults are `max: 60` and `per: Duration(minutes: 1)`:

```dart title="lib/routes/api.dart"
Route.post('/auth/login', <dynamic>[
  RateLimit(max: 5, per: Duration(minutes: 1)),
  (AuthController c) => c.login,
]);
```

Each client ip can now send 5 login requests per minute. The 6th request gets 429. `Retry-After` is the number of seconds until the client can try again:

```text
HTTP/1.1 429 Too Many Requests
Retry-After: 42
X-RateLimit-Limit: 5
X-RateLimit-Remaining: 0

{"code":"too_many_requests","message":"Too Many Requests"}
```

A blocked request also counts, so a client that keeps sending stays blocked.

## Limiting every route

Put `RateLimit` in `globalMiddleware`:

```dart title="lib/config/app.dart"
AppConfig appConfig = AppConfig(
  globalMiddleware: <dynamic>[
    RateLimit(max: 120),
  ],
  // ...
);
```

## Counting by user

Each ip has its own count. To count by another value, like the user id after `AuthMiddleware`, give a `key` function:

```dart
Route.get('/reports', <dynamic>[
  AuthMiddleware(),
  RateLimit(
    max: 100,
    key: (DoxRequest req) => '${req.auth?.user<User>()?.id ?? req.ip()}',
  ),
  (ReportController c) => c.index,
]);
```

!!! warning
    Do not count by a raw header, like `req.header('X-Api-Key')`. A client can send a new value each time and get a new count. Count by a value that you checked.

## Two limits with the same settings

Two limits with the same `max` and `per` share one count for a client. To keep the counts separate, give each one a `name`:

```dart
Route.post('/auth/login', <dynamic>[
  RateLimit(max: 5, name: 'login'),
  (AuthController c) => c.login,
]);
Route.post('/auth/register', <dynamic>[
  RateLimit(max: 5, name: 'register'),
  (AuthController c) => c.register,
]);
```

## Behind a proxy

Behind Caddy, nginx or a load balancer, all clients come from the proxy ip and share one count. Add the proxy to `AppConfig.trustedProxies`, so `req.ip()` is the real client ip. See [App config](../reference/app-config.md).

## IPv6 clients

An IPv6 client often has a full /64 block, so it can send from a new address each time. Turn on `rateLimitIpv6Prefix` to count each IPv6 client by its /64 prefix:

```dart title="lib/config/app.dart"
AppConfig appConfig = AppConfig(
  flags: CoreFlags(rateLimitIpv6Prefix: true),
  // ...
);
```

In your own `key` function, use `RateLimit.ipBucket(req.ip())` for the same rule.

## More than one server

Without Redis, each server keeps its own counts. So with 3 servers, a client can send up to 3 times `max`. To share the counts, use a Redis [cache store](../digging-deeper/cache.md#redis-options). Make it the default store, or give its name with `store`:

```dart
RateLimit(max: 10, store: 'redis')
```

## Testing

In a test, give a ready store with `cacheStore`:

```dart
RateLimit(max: 2, cacheStore: store)
```

## Sliding window

A client can send a burst of two times `max` at the border of two windows. To stop this burst, set `sliding: true`:

```dart
RateLimit(max: 5, per: Duration(minutes: 1), sliding: true)
```

## Next steps

- [Middleware](../the-basic/middleware.md): add middleware to routes.
- [Security headers](security-headers.md): safe headers on every answer.
- [Production checklist](../reference/production-checklist.md): what to set before you go live.
