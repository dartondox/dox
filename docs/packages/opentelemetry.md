---
icon: simple/opentelemetry
---

# OpenTelemetry

`dox_otel` sends the traces of your app to an OpenTelemetry backend, with one span for each request, query, outgoing HTTP call, job and more.

Use it when you want to see where the time of a request goes. It works with each backend that accepts OTLP over HTTP, such as an OpenTelemetry Collector. `dox_otel` sends traces only. For Sentry Issues with errors, logs and traces, use [Sentry](sentry.md). OTLP traces do not make a Sentry Issue from an exception.

## Setup

Add the package:

```bash
dart pub add dox_otel
```

### Add the config

Put the settings in a config file. `OtelConfig.fromEnv()` reads the [`.env` keys](#env-keys):

```dart title="lib/config/otel.dart"
import 'package:dox_otel/dox_otel.dart';

OtelConfig otelConfig = OtelConfig.fromEnv(
  ignorePaths: <String>['/health'],
);
```

### Add the provider

Add a [provider](../digging-deeper/providers.md) that extends `OtelProvider`, and give it the config:

```dart title="lib/providers/otel_provider.dart"
import 'package:dox_otel/dox_otel.dart';
import 'package:my_app/config/otel.dart';

class AppOtelProvider extends OtelProvider {
  AppOtelProvider() : super(otelConfig);
}
```

Run `dart run build_runner build` to add the provider to `lib/generated/container.g.dart`.

### Turn the traces on

`dox_otel` is off until you set `OTEL_ENABLED`. When it is off, it adds nothing to the app. Set the keys in `.env`:

```bash
OTEL_ENABLED=true
OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318
OTEL_SERVICE_NAME=my-app
```

## Configuration

### Env keys

`OtelConfig.fromEnv()` reads these keys. A key that is not set, or is empty, gives the default.

| Key | Default | Meaning |
| --- | --- | --- |
| `OTEL_ENABLED` | `false` | `true` turns `dox_otel` on. |
| `OTEL_SDK_DISABLED` | `false` | `true` turns `dox_otel` off, also when `OTEL_ENABLED` is `true`. |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | `http://localhost:4318` | The base URL of the backend. The traces go to `/v1/traces` below it. |
| `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` | not set | The full URL for the traces. It has priority over the base URL. |
| `OTEL_EXPORTER_OTLP_HEADERS` | none | The headers of each export request: `key1=value1,key2=value2`. |
| `OTEL_EXPORTER_OTLP_TRACES_HEADERS` | none | More headers. They have priority over a header with the same name. |
| `OTEL_EXPORTER_OTLP_PROTOCOL` | `http/protobuf` | The format of the export: `http/protobuf` or `http/json`. |
| `OTEL_EXPORTER_OTLP_TRACES_PROTOCOL` | not set | The format for the traces. It has priority over the key above. |
| `OTEL_SERVICE_NAME` | `APP_NAME` | The `service.name` of the spans. |
| `OTEL_SAMPLE_RATIO` | `1` | The part of the new traces that the app sends, from 0 to 1. |
| `OTEL_TRACES_SAMPLER` | not set | A standard sampler name. It has priority over `OTEL_SAMPLE_RATIO`. |
| `OTEL_TRACES_SAMPLER_ARG` | `1.0` | The ratio of the `traceidratio` samplers, from 0 to 1. |

### All options

`OtelConfig()` and `OtelConfig.fromEnv()` take these options. `fromEnv()` reads the options that have an `.env` key from `.env`.

| Option | Default | Meaning |
| --- | --- | --- |
| `enabled` | `false` | Turns `dox_otel` on. |
| `endpoint` | `http://localhost:4318` | The base URL of the backend. |
| `tracesEndpoint` | `null` | The full URL for the traces. It has priority over `endpoint`. |
| `headers` | none | The headers of each export request, as a list of `OtelHeader`. |
| `protocol` | `OtlpProtocol.httpProtobuf` | The format of the export. `OtlpProtocol.httpJson` sends JSON. |
| `serviceName` | `APP_NAME` | The `service.name` of the spans. |
| `sampleRatio` | `1` | The part of the new traces that the app sends, from 0 to 1. |
| `parentBased` | `true` | A request with a `traceparent` header uses the sample decision of its caller. |
| `ignorePaths` | none | Requests to these paths, and to the paths below them, make no trace. |
| `instruments` | all on | The sources that make spans, as an `OtelInstruments`. |
| `captureQueryText` | `true` | Sends the SQL text of each query. |
| `captureExceptionMessage` | `false` | Sends the text of an error. |
| `captureClientAddress` | `false` | Sends the IP address of the client. |
| `hiddenQueryKeys` | `UrlMask.defaultHiddenKeys` | The query fields of a URL whose values are hidden. |
| `hiddenKeyPrefixes` | `KeyMask.defaultPrefixes` | The cache key prefixes whose remaining text is hidden. |
| `maxExceptionMessageLength` | `4096` | The maximum number of characters of an error text. |
| `maxStackTraceLength` | `16384` | The maximum number of characters of a stack trace. |
| `maxQueryTextLength` | `8192` | The maximum number of characters of an SQL text. |
| `exportInterval` | 5 seconds | The time that finished spans stay in memory before the export. |
| `exportTimeout` | 10 seconds | The time limit of one export request. |
| `minExportGap` | 100 milliseconds | The minimum time between two export requests of one isolate. |
| `maxBatchSpans` | `512` | The maximum number of spans in one export request. |
| `maxQueueSpans` | `2048` | The maximum number of spans that stay in memory in each isolate. |
| `maxQueueBytes` | `4194304` | The maximum number of bytes of the spans that stay in memory in each isolate. |

### Send an API key

Most hosted backends need a key in a header. Set the header in `.env`:

```bash
OTEL_EXPORTER_OTLP_HEADERS=x-api-key=my-secret-key
```

Or set it in the config, for example from a getter of your [env class](../digging-deeper/env.md):

```dart
OtelConfig(
  enabled: env.otelEnabled,
  headers: <OtelHeader>[OtelHeader('x-api-key', env.otelApiKey)],
)
```

### Sample the traces

Each trace has a cost in the app and in the backend. On a busy app, send only a part of the traces:

```bash
OTEL_SAMPLE_RATIO=0.1
```

With `0.1`, the app sends approximately 1 of 10 traces. With `0`, the app sends no traces.

### Use a standard sampler

Set `OTEL_TRACES_SAMPLER` when your other services use the standard sampler names, so that all services make the same decision:

```bash
OTEL_TRACES_SAMPLER=parentbased_traceidratio
OTEL_TRACES_SAMPLER_ARG=0.1
```

| Sampler | Ratio | The caller decides |
| --- | --- | --- |
| `always_on` | 1 | no |
| `always_off` | 0 | no |
| `traceidratio` | `OTEL_TRACES_SAMPLER_ARG` | no |
| `parentbased_always_on` | 1 | yes |
| `parentbased_always_off` | 0 | yes |
| `parentbased_traceidratio` | `OTEL_TRACES_SAMPLER_ARG` | yes |

### Ignore paths

Some requests are not useful in a trace, such as a health check. Give their paths to `ignorePaths`:

```dart
OtelConfig.fromEnv(
  ignorePaths: <String>['/health', '/telescope'],
)
```

### Choose the sources

All sources are on. To stop the spans of one source, set its field in `OtelInstruments` to `false`:

```dart
OtelConfig.fromEnv(
  instruments: const OtelInstruments(redis: false, cache: false),
)
```

| Field | The spans that it turns on |
| --- | --- |
| `requests` | One span for each request. |
| `queries` | One span for each SQL query of the ORM. |
| `cache` | One span for each cache call. |
| `redis` | One span for each Redis command. |
| `httpClient` | One span for each request of `DoxHttpClient`. |
| `jobs` | One span for each run of a queue job. |
| `schedule` | One span for each run of a scheduled task. |
| `views` | One span for each render of a view or an Inertia page. |
| `mail` | One span for each email and each notification. |

A request, a job run and a task run each start a trace. The other sources add spans to that trace. Thus, when `requests` is `false`, a query in a request makes no span.

## Traces in your app

After the setup, your code needs no changes. The sections below show what each source sends, and the options that change it.

### Requests

Each request to a route makes one span with the name of the route, for example `GET /users/{id}`. The span has the method, the path, the status code and the user agent.

The IP address of the client is not sent. To send it, set `captureClientAddress`:

```dart
OtelConfig.fromEnv(captureClientAddress: true)
```

### Errors

When a request, a job or a task throws, its span gets the status ERROR, the type of the error and the stack trace.

The text of an error can contain the values of a database row, thus it is not sent. To send it, set `captureExceptionMessage`:

```dart
OtelConfig.fromEnv(captureExceptionMessage: true)
```

### Queries

Each query of the [ORM](../database/index.md) makes a span with the operation and the table as its name, for example `SELECT users`. The span has the SQL text with placeholders. The values of a query are never sent.

To send no SQL text, set `captureQueryText` to `false`:

```dart
OtelConfig.fromEnv(captureQueryText: false)
```

### Outgoing HTTP calls

Each call with `DoxHttpClient` makes a span with the method, the URL and the status code. The call also gets a `traceparent` header. Thus the service that you call can continue the same trace:

```dart
DoxHttpClient client = DoxHttpClient();
await client.get(Uri.parse('https://api.example.com/orders'));
```

In the same way, a request that comes with a `traceparent` header continues the trace of its caller.

### Jobs and scheduled tasks

Each run of a [queue](../digging-deeper/queue.md) job and of a [scheduled task](../digging-deeper/scheduler.md) starts a trace of its own. The queries and the calls of the run are spans in that trace. A run that throws has the status ERROR.

To stop these traces, turn the two sources off:

```dart
OtelConfig.fromEnv(
  instruments: const OtelInstruments(jobs: false, schedule: false),
)
```

### Trace IDs in logs

Each log line of a sampled request, job or task gets the IDs of its trace and its span. Thus you can find the trace of a log line. Your code needs no changes. A line outside a sampled trace does not change.

In JSON logs (`LoggerConfig(prettyPrint: false)`), the IDs are the fields `trace_id` and `span_id`, in W3C hex:

```json
{"timestamp":"2026-12-15T10:00:00.000","status":"info","message":"order saved","trace_id":"4bf92f3577b34da6a3ce929d0e0e4736","span_id":"00f067aa0ba902b7"}
```

In pretty logs, the first 8 characters of the trace ID show after the tag, for example `[app 4bf92f35]`.

Datadog links a log to its trace with the fields `dd.trace_id` and `dd.span_id`. To add these fields too, set `datadogLogIds`:

```dart
OtelConfig.fromEnv(datadogLogIds: true)
```

## Hide secrets

`dox_otel` never sends a request body, a cookie, session data or a header value, apart from the user agent. It hides two more parts that can contain a secret.

### Hide query fields of a URL

The value of a query field such as `password`, `token` or `api_key` is sent as `REDACTED`. To hide more fields, give your own list. Start it with the default list to keep the default names:

```dart
OtelConfig.fromEnv(
  hiddenQueryKeys: <String>[...UrlMask.defaultHiddenKeys, 'invite'],
)
```

### Hide cache keys

A cache key that starts with `session:`, `rate_limit:` or `auth:throttle:` is sent up to the end of that prefix, then `REDACTED`. To hide more keys, add your own prefixes:

```dart
OtelConfig.fromEnv(
  hiddenKeyPrefixes: <String>[...KeyMask.defaultPrefixes, 'otp:'],
)
```

!!! warning
    The path of a request and all other cache keys are sent as they are. Do not put a secret in a path or in a cache key.

## Next steps

- [Sentry](sentry.md): get Issues with errors, logs and traces in Sentry.
- [Providers](../digging-deeper/providers.md): how the app starts a package.
- [Env](../digging-deeper/env.md): read the `.env` keys in a config file.
- [Telescope](telescope.md): see the requests and queries of your app in development.
