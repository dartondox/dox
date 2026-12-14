---
icon: lucide/triangle-alert
---

# Sentry

`dox_sentry` sends the errors, logs and traces of your app to Sentry.

Use it when you want a Sentry Issue for each error, with the logs and the trace of its request. To send traces to a different OpenTelemetry backend, use [OpenTelemetry](opentelemetry.md). OTLP traces do not make a Sentry Issue from an exception.

## Setup

Add the package:

```bash
dart pub add dox_sentry
```

### Add the config

Put the settings in a config file. `SentryConfig.fromEnv()` reads the [`.env` keys](#env-keys):

```dart title="lib/config/sentry.dart"
import 'package:dox_sentry/dox_sentry.dart';

SentryConfig sentryConfig = SentryConfig.fromEnv(
  ignorePaths: <String>['/health'],
);
```

### Add the provider

Add a [provider](../digging-deeper/providers.md) that extends `SentryProvider`, and give it the config:

```dart title="lib/providers/sentry_provider.dart"
import 'package:dox_sentry/dox_sentry.dart';
import 'package:my_app/config/sentry.dart';

class AppSentryProvider extends SentryProvider {
  AppSentryProvider() : super(sentryConfig);
}
```

Run `dart run build_runner build` to add the provider to `lib/generated/container.g.dart`.

### Set the DSN

`dox_sentry` is off until you set a **DSN**, the address of your Sentry project. When it is off, it adds nothing to the app. Copy the DSN from the settings of the project in Sentry and set it in `.env`:

```bash
SENTRY_DSN=https://key@o0.ingest.sentry.io/0
SENTRY_RELEASE=my-app@1.0.0
```

## Configuration

### Env keys

`SentryConfig.fromEnv()` reads these keys. A key that is not set, or is empty, gives the default.

| Key | Default | Meaning |
| --- | --- | --- |
| `SENTRY_DSN` | not set | The DSN of the Sentry project. Without a DSN, `dox_sentry` is off. |
| `SENTRY_ENABLED` | `true` | `false` turns `dox_sentry` off, also with a DSN. |
| `SENTRY_ENVIRONMENT` | `APP_ENV` | The environment that Sentry shows. |
| `SENTRY_RELEASE` | not set | The release that Sentry shows. |
| `SENTRY_TRACES_SAMPLE_RATE` | `0` | The part of the requests, jobs and tasks that send a trace, from 0 to 1. |
| `SENTRY_ENABLE_LOGS` | `true` | `false` sends no log lines to Sentry. |

### All options

`SentryConfig()` and `SentryConfig.fromEnv()` take these options. `fromEnv()` reads the first six options from `.env`.

| Option | Default | Meaning |
| --- | --- | --- |
| `dsn` | `null` | The DSN of the Sentry project. |
| `enabled` | `true` | `false` turns `dox_sentry` off. |
| `environment` | `APP_ENV` | The environment that Sentry shows. |
| `release` | `null` | The release that Sentry shows. |
| `tracesSampleRate` | `0` | The part of the requests, jobs and tasks that send a trace, from 0 to 1. |
| `enableLogs` | `true` | Sends the log lines of the app to Sentry. |
| `sendDefaultPii` | `false` | Lets Sentry add the IP address and user data. |
| `debug` | `false` | Writes the debug log of the Sentry SDK. |
| `propagateTraceparent` | `true` | Sends a `traceparent` header on calls of `DoxHttpClient`. |
| `ignorePaths` | none | Requests to these paths, and to the paths below them, send no data. |
| `instruments` | all on | The sources that send data, as a `SentryInstruments`. |
| `captureQueryText` | `true` | Sends the SQL text of each query. |
| `hiddenQueryKeys` | `UrlMask.defaultHiddenKeys` | The query fields of a URL whose values are hidden. |
| `hiddenKeyPrefixes` | `KeyMask.defaultPrefixes` | The cache key prefixes whose remaining text is hidden. |
| `scrubber` | sends all | Your own `SentryScrubber`, to change or drop data. |
| `maxBreadcrumbs` | `100` | The maximum number of breadcrumbs of one request. |
| `maxQueueSize` | `1000` | The maximum number of your own `Sentry.captureException` calls that wait for an upload. |
| `maxPendingErrors` | `1000` | The maximum number of errors that wait for an upload in each isolate. |
| `maxPendingTransactions` | `200` | The maximum number of traces that wait for an upload in each isolate. |
| `maxPendingErrorBytes` | `67108864` | The maximum number of bytes of the errors that wait in each isolate. |
| `maxPendingTransactionBytes` | `67108864` | The maximum number of bytes of the traces that wait in each isolate. |
| `sendTimeout` | 10 seconds | The time limit of one upload to Sentry. |
| `shutdownTimeout` | 5 seconds | The maximum time that the app waits for uploads when it stops. |
| `transport` | `null` | Replaces the upload of the Sentry SDK, for example in tests. |

### Turn Sentry off in development

A DSN in `.env` turns `dox_sentry` on. To keep the DSN and send nothing, for example on your computer, set `SENTRY_ENABLED`:

```bash
SENTRY_ENABLED=false
```

### Ignore paths

Some requests are not useful in Sentry, such as a health check. Give their paths to `ignorePaths`:

```dart
SentryConfig.fromEnv(
  ignorePaths: <String>['/health', '/telescope'],
)
```

### Choose the sources

All sources are on. To stop the data of one source, set its field in `SentryInstruments` to `false`:

```dart
SentryConfig.fromEnv(
  instruments: const SentryInstruments(redis: false, cache: false),
)
```

| Field | The data that it turns on |
| --- | --- |
| `requests` | The trace and the data of each request. The other sources need it in a request. |
| `errors` | An Issue for each error that the app reports. |
| `queries` | A span and a breadcrumb for each SQL query of the ORM. |
| `cache` | A span and a breadcrumb for each cache call. |
| `redis` | A span and a breadcrumb for each Redis command. |
| `httpClient` | A span and a breadcrumb for each request of `DoxHttpClient`. |
| `jobs` | A trace for each run of a queue job, and its errors. |
| `schedule` | A trace for each run of a scheduled task, and its errors. |
| `views` | A span and a breadcrumb for each render of a view or an Inertia page. |
| `mail` | A span and a breadcrumb for each email and each notification. |

## Sentry in your app

After the setup, your code needs no changes. The sections below show what Sentry gets, and how to add your own data.

Some examples use classes of the `sentry` package, such as `Sentry` and `SentryUser`. Add the package to import them:

```bash
dart pub add sentry
```

### Errors

Each error that your app throws in a request, a job or a task becomes a Sentry Issue. The Issue has the type, the message and the stack trace of the error, and the method and the URL of its request.

To report an error that you catch, call `Sentry.captureException`:

```dart
import 'package:sentry/sentry.dart';

try {
  await gateway.charge(order);
} catch (error, stack) {
  await Sentry.captureException(error, stackTrace: stack);
}
```

### Logs

Each line that you write with `Logger` goes to Sentry Logs, with the trace of its request. The line is also a **breadcrumb**: Sentry shows it on an Issue of the same request.

```dart
Logger.info('Order paid');
Logger.warn('Stock is low');
```

Sentry bills for logs. To send no log lines, set `SENTRY_ENABLE_LOGS`:

```bash
SENTRY_ENABLE_LOGS=false
```

### Traces

A trace shows where the time of a request goes. The default rate is `0`: the app sends errors and logs, and no traces. To send traces, set the rate:

```bash
SENTRY_TRACES_SAMPLE_RATE=0.1
```

With `0.1`, approximately 1 of 10 requests, jobs and tasks sends a trace. Each trace has a cost in the app and in your Sentry plan. On a busy app, use a rate from `0.01` to `0.1`.

### Spans

A **span** is one step in a trace. Each query, cache call, Redis command, outgoing HTTP call, view render and email adds a span to the trace of its request.

To measure a step of your own, start a span on `RequestScope.current?.span`. It is `null` when the request sends no trace:

```dart
ISentrySpan? span = RequestScope.current?.span
    ?.startChild('pdf.render', description: 'invoice');
await renderInvoice(order);
await span?.finish();
```

### Queries

Each query of the [ORM](../database/index.md) is a span with the SQL text and the table. The values of a query are never sent.

To send no SQL text, set `captureQueryText` to `false`:

```dart
SentryConfig.fromEnv(captureQueryText: false)
```

### Outgoing HTTP calls

Each call with `DoxHttpClient` is a span with the method, the URL and the status code. The call also gets the `sentry-trace`, `baggage` and `traceparent` headers. Thus the service that you call can continue the same trace:

```dart
DoxHttpClient client = DoxHttpClient();
await client.get(Uri.parse('https://api.example.com/orders'));
```

In the same way, a request that comes with a `sentry-trace` or a `traceparent` header continues the trace of its caller.

To send only the Sentry headers, set `propagateTraceparent` to `false`:

```dart
SentryConfig.fromEnv(propagateTraceparent: false)
```

### Jobs and scheduled tasks

Each run of a [queue](../digging-deeper/queue.md) job and of a [scheduled task](../digging-deeper/scheduler.md) is a trace of its own, with its queries below it. A run that throws is also an Issue.

To stop this data, turn the two sources off:

```dart
SentryConfig.fromEnv(
  instruments: const SentryInstruments(jobs: false, schedule: false),
)
```

## Add data to a request

Use `RequestScope.current` to add data to the Issues and the trace of one request only. It is `null` outside a request.

!!! warning
    Do not use `Sentry.configureScope` for the data of one request. All requests of an isolate share that scope.

### Add a tag

A tag lets you search and filter in Sentry, for example by plan:

```dart
RequestScope.current?.setTag('plan', 'pro');
```

### Set the user

Set the user, so that Sentry shows who had the error:

```dart
RequestScope.current?.setUser(SentryUser(id: '42'));
```

### Add a breadcrumb

Add a breadcrumb for a step that helps you to read an Issue later:

```dart
RequestScope.current?.addBreadcrumb(
    Breadcrumb(message: 'coupon applied'));
```

### Add a context

A context is a block of fields on an Issue. Give it a name and a list of `ContextField`:

```dart
RequestScope.current?.setContext('order', <ContextField>[
  ContextField('id', '42'),
  ContextField('total', '19.90'),
]);
```

## Hide secrets

`dox_sentry` never sends a request body, a cookie, session data or a header value. The message of an error is sent, thus do not put secret values in the messages of your errors.

### Hide query fields of a URL

The value of a query field such as `password`, `token` or `api_key` is sent as `REDACTED`. To hide more fields, give your own list. Start it with the default list to keep the default names:

```dart
SentryConfig.fromEnv(
  hiddenQueryKeys: <String>[...UrlMask.defaultHiddenKeys, 'invite'],
)
```

### Hide cache keys

A cache key that starts with `session:`, `rate_limit:` or `auth:throttle:` is sent up to the end of that prefix, then `REDACTED`. To hide more keys, add your own prefixes:

```dart
SentryConfig.fromEnv(
  hiddenKeyPrefixes: <String>[...KeyMask.defaultPrefixes, 'otp:'],
)
```

### Change or drop data

To change or drop data before it goes to Sentry, extend `SentryScrubber`. Each method gets one item and returns the item to send, or `null` to drop it. The methods are `event` for an error, `transaction` for a trace, `log` and `breadcrumb`:

```dart
class AppScrubber extends SentryScrubber {
  const AppScrubber();

  @override
  SentryEvent? event(SentryEvent event) {
    event.user = null;
    return event;
  }

  @override
  Breadcrumb? breadcrumb(Breadcrumb breadcrumb) {
    return breadcrumb.category == 'cache.get' ? null : breadcrumb;
  }
}
```

Give it to the config:

```dart
SentryConfig.fromEnv(scrubber: const AppScrubber())
```

### Send the IP address

Sentry gets no IP address and no user data of its own. To let the Sentry SDK add them, set `sendDefaultPii`:

```dart
SentryConfig.fromEnv(sendDefaultPii: true)
```

## Next steps

- [OpenTelemetry](opentelemetry.md): send traces to any OpenTelemetry backend.
- [Error handling](../the-basic/errors.md): choose the answer that the client gets for an error.
- [Providers](../digging-deeper/providers.md): how the app starts a package.
- [Telescope](telescope.md): see the requests and queries of your app in development.
