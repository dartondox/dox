import 'dart:io';

import 'package:dox_cache/dox_cache.dart' show MemoryDriver, RedisDriver;
import 'package:dox_core/dox_core.dart';
import 'package:dox_core/testing.dart';
import 'package:test/test.dart';

import 'requirements/handler.dart';
import '../utils/test_app_key.dart';

/// a clock the tests can move
DateTime clock = DateTime.utc(2026, 1, 1, 12);
DateTime now() => clock;

bool databaseUp = true;

class SecurityRouter extends Router {
  @override
  void register() {
    Route.get('/limited', <dynamic>[
      RateLimit(max: 2, now: now),
      (DoxRequest req) => 'ok',
    ]);
    Route.get('/limited-by-header', <dynamic>[
      RateLimit(
        max: 1,
        name: 'by-header',
        key: (DoxRequest req) => req.header('x-user') ?? '',
        now: now,
      ),
      (DoxRequest req) => 'ok',
    ]);
    Route.get('/fixed-edge', <dynamic>[
      RateLimit(max: 4, name: 'fixed-edge', now: now),
      (DoxRequest req) => 'ok',
    ]);
    Route.get('/sliding', <dynamic>[
      RateLimit(max: 4, name: 'sliding', sliding: true, now: now),
      (DoxRequest req) => 'ok',
    ]);
    Route.get('/sliding-store', <dynamic>[
      RateLimit(
        max: 2,
        name: 'sliding-store',
        sliding: true,
        cacheStore: CacheStore(MemoryDriver()),
        now: now,
      ),
      (DoxRequest req) => 'ok',
    ]);
    Route.get('/headers', <dynamic>[
      const SecurityHeaders(),
      (DoxRequest req) => 'ok',
    ]);
    Route.get('/headers-custom', <dynamic>[
      const SecurityHeaders(
        frameOptions: 'SAMEORIGIN',
        permissionsPolicy: null,
        contentSecurityPolicy: "frame-ancestors 'none'",
        contentTypeOptions: null,
        xssProtection: null,
        extra: <String, String?>{'X-Extra': 'yes', 'X-Frame-Options': null},
      ),
      (DoxRequest req) => 'ok',
    ]);
    Route.health('/health');
    Route.health(
      '/health/full',
      checks: <String, HealthCheckFunction>{
        'cache': HealthCheck.cache(),
        'database': () => databaseUp,
      },
    );
    Route.health(
      '/health/slow',
      timeout: const Duration(milliseconds: 50),
      checks: <String, HealthCheckFunction>{
        'slow': () => Future<void>.delayed(const Duration(seconds: 2)),
      },
    );
    Route.health(
      '/health/throws',
      checks: <String, HealthCheckFunction>{
        'database': () => throw StateError('db is down'),
      },
    );
  }
}

/// keeps the expected health check errors out of the test output
class QuietHandler extends ExceptionHandler {
  @override
  void report(Object error, StackTrace stackTrace) {}
}

/// A Redis store where `add` runs after the increment, or fails. It
/// forces the bad cases of the rate limit count.
class BadOrderStore extends CacheStore {
  BadOrderStore(super.driver, {this.fail = false, this.failTouchOnce = false});

  final bool fail;

  /// the first `touch` throws, like a short network error
  bool failTouchOnce;

  @override
  Future<bool> touch(String key, Duration? ttl) async {
    if (failTouchOnce) {
      failTouchOnce = false;
      throw StateError('touch failed');
    }
    return super.touch(key, ttl);
  }

  @override
  Future<bool> add(String key, Object? value, [Duration? ttl]) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (fail) throw StateError('add failed');
    return super.add(key, value, ttl);
  }
}

void main() {
  late DoxTestClient client;

  setUpAll(() async {
    client = await DoxTestClient.start(
      AppConfig(
        appKey: testAppKey,
        routers: <Router>[SecurityRouter()],
        responseHandler: ResponseHandler(),
        trustedProxies: <String>['127.0.0.1'],
        exceptionHandler: QuietHandler(),
        cache: const CacheConfig(
          defaultStore: 'memory',
          stores: <String, Map<String, dynamic>>{
            'memory': <String, dynamic>{'driver': 'memory'},
          },
        ),
      ),
    );
  });

  tearDownAll(() async {
    await client.close();
  });

  group('RateLimit |', () {
    test('429 after max requests, with the headers', () async {
      (await client.get('/limited'))
          .expectStatus(200)
          .expectHeader('x-ratelimit-limit', '2')
          .expectHeader('x-ratelimit-remaining', '1')
          .expectHeader('retry-after', isNull);
      (await client.get('/limited'))
          .expectStatus(200)
          .expectHeader('x-ratelimit-remaining', '0');

      clock = clock.add(const Duration(seconds: 20));
      TestResponse res = await client.get('/limited');
      res
          .expectStatus(HttpStatus.tooManyRequests)
          .expectHeader('x-ratelimit-remaining', '0')
          .expectHeader('retry-after', '40')
          .expectHeader('x-error-handled', 'yes')
          .expectJson(<String, dynamic>{
            'code': 'too_many_requests',
            'message': 'Too Many Requests',
          });
    });

    test('the next window starts again', () async {
      clock = clock.add(const Duration(minutes: 1));
      (await client.get('/limited'))
          .expectStatus(200)
          .expectHeader('x-ratelimit-remaining', '1');
    });

    test('each key has its own count', () async {
      Map<String, String> ann = <String, String>{'x-user': 'ann'};
      Map<String, String> bob = <String, String>{'x-user': 'bob'};
      (await client.get('/limited-by-header', headers: ann)).expectStatus(200);
      (await client.get('/limited-by-header', headers: ann)).expectStatus(429);
      (await client.get('/limited-by-header', headers: bob)).expectStatus(200);
    });

    test('max must be 1 or more', () {
      expect(() => RateLimit(max: 0), throwsArgumentError);
    });

    String? redisPort = Platform.environment['REDIS_PORT'];
    test('Redis: two servers share one count', () async {
      CacheConfig redis = CacheConfig(
        defaultStore: 'redis',
        stores: <String, Map<String, dynamic>>{
          'redis': <String, dynamic>{
            'driver': 'redis',
            'host': Platform.environment['REDIS_HOST'] ?? '127.0.0.1',
            'port': int.parse(redisPort!),
          },
        },
      );
      // two managers: two connections, like two servers
      CacheManager one = CacheManager(redis);
      CacheManager two = CacheManager(redis);
      String name = 'shared-${DateTime.now().microsecondsSinceEpoch}';
      RateLimit first = RateLimit(
        max: 1,
        name: name,
        cacheStore: one.store(),
        now: now,
      );
      RateLimit second = RateLimit(
        max: 1,
        name: name,
        cacheStore: two.store(),
        now: now,
      );
      Route.get('/redis-1', <dynamic>[first, (DoxRequest req) => 'ok']);
      Route.get('/redis-2', <dynamic>[second, (DoxRequest req) => 'ok']);
      (await client.get('/redis-1')).expectStatus(200);
      (await client.get('/redis-2')).expectStatus(429);
      await one.close();
      await two.close();
    }, skip: redisPort == null ? 'set REDIS_PORT to run it' : false);

    test('Redis: fixed and sliding counts, and each key has its ttl', () async {
      CacheManager manager = CacheManager(
        CacheConfig(
          defaultStore: 'redis',
          stores: <String, Map<String, dynamic>>{
            'redis': <String, dynamic>{
              'driver': 'redis',
              'host': Platform.environment['REDIS_HOST'] ?? '127.0.0.1',
              'port': int.parse(redisPort!),
            },
          },
        ),
      );
      CacheStore store = manager.store();
      String name = 'pipe-${DateTime.now().microsecondsSinceEpoch}';
      Route.get('/redis-fixed', <dynamic>[
        RateLimit(max: 2, name: name, cacheStore: store, now: now),
        (DoxRequest req) => 'ok',
      ]);
      Route.get('/redis-sliding', <dynamic>[
        RateLimit(
          max: 2,
          name: '$name-s',
          sliding: true,
          cacheStore: store,
          now: now,
        ),
        (DoxRequest req) => 'ok',
      ]);
      for (String path in <String>['/redis-fixed', '/redis-sliding']) {
        (await client.get(path))
            .expectStatus(200)
            .expectHeader('x-ratelimit-remaining', '1');
        (await client.get(path))
            .expectStatus(200)
            .expectHeader('x-ratelimit-remaining', '0');
        (await client.get(path)).expectStatus(429);
      }
      // the SET NX with the ttl runs before the INCRBY, so the key ends
      RedisDriver driver = store.driver as RedisDriver;
      List<dynamic> keys = await driver.redis.sendCommand(<String>[
        'KEYS',
        '${driver.prefix}rate_limit:$name*',
      ]) as List<dynamic>;
      expect(keys, hasLength(2));
      for (Object? key in keys) {
        int ttl =
            await driver.redis.sendCommand(<String>['PTTL', '$key']) as int;
        expect(ttl, greaterThan(0));
      }
      await manager.close();
    }, skip: redisPort == null ? 'set REDIS_PORT to run it' : false);

    test('Redis: the key gets its ttl when add runs late or fails', () async {
      CacheManager manager = CacheManager(
        CacheConfig(
          defaultStore: 'redis',
          stores: <String, Map<String, dynamic>>{
            'redis': <String, dynamic>{
              'driver': 'redis',
              'host': Platform.environment['REDIS_HOST'] ?? '127.0.0.1',
              'port': int.parse(redisPort!),
            },
          },
        ),
      );
      RedisDriver driver = manager.store().driver as RedisDriver;
      String name = 'order-${DateTime.now().microsecondsSinceEpoch}';
      Route.get('/redis-late', <dynamic>[
        RateLimit(
          max: 2,
          name: '$name-late',
          cacheStore: BadOrderStore(driver),
          now: now,
        ),
        (DoxRequest req) => 'ok',
      ]);
      Route.get('/redis-fail', <dynamic>[
        RateLimit(
          max: 2,
          name: '$name-fail',
          cacheStore: BadOrderStore(driver, fail: true),
          now: now,
        ),
        (DoxRequest req) => 'ok',
      ]);
      Route.get('/redis-touch', <dynamic>[
        RateLimit(
          max: 2,
          name: '$name-touch',
          cacheStore: BadOrderStore(driver, failTouchOnce: true),
          now: now,
        ),
        (DoxRequest req) => 'ok',
      ]);
      // the ttl repair tries again when the first touch fails
      (await client.get('/redis-touch')).expectStatus(200);
      (await client.get('/redis-late'))
          .expectStatus(200)
          .expectHeader('x-ratelimit-remaining', '1');
      (await client.get('/redis-late')).expectStatus(200);
      (await client.get('/redis-late')).expectStatus(429);
      // the error of the add still reaches the client
      (await client.get('/redis-fail')).expectStatus(500);

      for (String part in <String>['late', 'fail', 'touch']) {
        List<dynamic> keys = await driver.redis.sendCommand(<String>[
          'KEYS',
          '${driver.prefix}rate_limit:$name-$part*',
        ]) as List<dynamic>;
        expect(keys, hasLength(1));
        int ttl = await driver.redis.sendCommand(<String>[
          'PTTL',
          '${keys.first}',
        ]) as int;
        expect(ttl, greaterThan(0), reason: part);
      }
      await manager.close();
    }, skip: redisPort == null ? 'set REDIS_PORT to run it' : false);
  });

  group('RateLimit sliding |', () {
    test('fixed lets the edge burst through, sliding blocks it', () async {
      clock = DateTime.utc(2026, 1, 1, 13, 0, 59);
      for (int i = 0; i < 4; i++) {
        (await client.get('/fixed-edge')).expectStatus(200);
        (await client.get('/sliding')).expectStatus(200);
      }
      clock = DateTime.utc(2026, 1, 1, 13, 1, 1);
      for (int i = 0; i < 4; i++) {
        (await client.get('/fixed-edge')).expectStatus(200);
      }
      // 4 x 59/60 + 1 = 4.93, over 4. It fits again at 13:01:30, when
      // 4 x 30/60 + 2 (this one and the next) = 4.
      (await client.get('/sliding'))
          .expectStatus(429)
          .expectHeader('x-ratelimit-remaining', '0')
          .expectHeader('retry-after', '29');
    });

    test('the window before fades out', () async {
      // 4 x 30/60 + 2 = 4: just fits
      clock = DateTime.utc(2026, 1, 1, 13, 1, 30);
      (await client.get('/sliding'))
          .expectStatus(200)
          .expectHeader('x-ratelimit-remaining', '0');
      // 4 x 29/60 + 3 = 4.93: over. No room in this window for one more
      // (4 x 0 + 4 needs the window before to be gone), so wait for the
      // next window.
      clock = DateTime.utc(2026, 1, 1, 13, 1, 31);
      (await client.get('/sliding'))
          .expectStatus(429)
          .expectHeader('retry-after', '29');
      // 3 hits (the blocked one counts) x 60/60 + 1 = 4
      clock = DateTime.utc(2026, 1, 1, 13, 2);
      (await client.get('/sliding'))
          .expectStatus(200)
          .expectHeader('x-ratelimit-remaining', '0');
      // 3 x 15/60 + 2 = 2.75: 1 left
      clock = DateTime.utc(2026, 1, 1, 13, 2, 45);
      (await client.get('/sliding'))
          .expectStatus(200)
          .expectHeader('x-ratelimit-remaining', '1');
    });

    test('a cache store keeps the counts too', () async {
      clock = DateTime.utc(2026, 1, 1, 13, 0, 10);
      (await client.get('/sliding-store')).expectStatus(200);
      (await client.get('/sliding-store'))
          .expectStatus(200)
          .expectHeader('x-ratelimit-remaining', '0');
      // 3 hits is over 2 for the rest of this window. In the next one,
      // 3 x (60 - e)/60 + 1 <= 2 at e = 40 s: 50 s + 40 s from now.
      (await client.get('/sliding-store'))
          .expectStatus(429)
          .expectHeader('retry-after', '90');
      // at 13:01:40, as Retry-After said: 3 x 20/60 + 1 = 2
      clock = DateTime.utc(2026, 1, 1, 13, 1, 40);
      (await client.get('/sliding-store'))
          .expectStatus(200)
          .expectHeader('x-ratelimit-remaining', '0');
    });
  });

  group('SecurityHeaders |', () {
    test('safe defaults, no HSTS on http', () async {
      (await client.get('/headers'))
          .expectStatus(200)
          .expectHeader('x-content-type-options', 'nosniff')
          .expectHeader('x-frame-options', 'DENY')
          .expectHeader('referrer-policy', 'strict-origin-when-cross-origin')
          .expectHeader(
            'permissions-policy',
            'camera=(), microphone=(), geolocation=()',
          )
          .expectHeader('cross-origin-opener-policy', 'same-origin')
          .expectHeader('strict-transport-security', isNull)
          .expectHeader('content-security-policy', isNull);
    });

    test('HSTS on https from a trusted proxy', () async {
      (await client.get(
        '/headers',
        headers: <String, String>{'X-Forwarded-Proto': 'https'},
      )).expectHeader(
        'strict-transport-security',
        'max-age=31536000; includeSubDomains',
      );
    });

    test('change, turn off and add headers', () async {
      // null removes a header, also one the server sends by default
      (await client.get('/headers-custom'))
          .expectHeader('x-frame-options', isNull)
          .expectHeader('permissions-policy', isNull)
          .expectHeader('content-security-policy', "frame-ancestors 'none'")
          .expectHeader('x-extra', 'yes')
          .expectHeader('x-content-type-options', isNull)
          .expectHeader('x-xss-protection', isNull);
    });

    test('X-XSS-Protection is 0, also with no SecurityHeaders', () async {
      (await client.get('/headers')).expectHeader('x-xss-protection', '0');
      (await client.get('/health')).expectHeader('x-xss-protection', '0');
    });
  });

  group('Route.health |', () {
    test('no checks', () async {
      (await client.get('/health'))
          .expectStatus(200)
          .expectJson(<String, dynamic>{'status': 'ok'});
    });

    test('all checks pass', () async {
      databaseUp = true;
      (await client.get('/health/full'))
          .expectStatus(200)
          .expectJson(<String, dynamic>{
            'status': 'ok',
            'checks': <String, dynamic>{'cache': 'ok', 'database': 'ok'},
          });
    });

    test('a check that returns false gives 503', () async {
      databaseUp = false;
      (await client.get('/health/full'))
          .expectStatus(503)
          .expectJson(<String, dynamic>{
            'status': 'fail',
            'checks': <String, dynamic>{'cache': 'ok', 'database': 'fail'},
          });
    });

    test('a slow check fails', () async {
      (await client.get('/health/slow')).expectStatus(503);
    });

    test('a check that throws fails, details only in development', () async {
      (await client.get('/health/throws'))
          .expectStatus(503)
          .expectJson(isNot(contains('errors')));

      Env().env['APP_ENV'] = 'development';
      addTearDown(() => Env().env.remove('APP_ENV'));
      (await client.get('/health/throws'))
          .expectStatus(503)
          .expectJson(
            containsPair('errors', <String, dynamic>{
              'database': 'Bad state: db is down',
            }),
          );
    });
  });
}
