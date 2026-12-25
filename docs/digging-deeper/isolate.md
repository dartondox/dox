---
icon: lucide/cpu
---

# Isolate

Dox runs your app on many isolates (threads) at the same time, so it uses each CPU core.

Each isolate runs the full app and its own [HTTP server](http-server.md) on the same port:

<div class="dox-fan" role="group" aria-label="One port, one HTTP server and one isolate per CPU">
  <div class="dox-fan__top"><strong>Port 3000</strong><span>each connection goes to one isolate</span></div>
  <div class="dox-fan__cols">
    <ol>
      <li><strong>HTTP server</strong></li>
      <li><strong>Isolate 1, main</strong><span>own memory cache</span></li>
      <li data-via="crash: the process exits"><strong>Supervisor</strong><span>restarts the process: Docker, systemd</span></li>
    </ol>
    <ol>
      <li><strong>HTTP server</strong></li>
      <li><strong>Isolate 2</strong><span>own memory cache</span><em>crash: started again after 1 second</em></li>
    </ol>
    <ol>
      <li><strong>HTTP server</strong></li>
      <li><strong>Isolate N</strong><span>own memory cache</span><em>crash: started again after 1 second</em></li>
    </ol>
  </div>
</div>

## Setting the number of isolates

Dox starts one isolate for each CPU. In a container, it uses the CPU limit. To change the number, set `totalIsolate` in the app config. A new app reads it from `APP_TOTAL_ISOLATE`:

```dart title="lib/config/app.dart"
AppConfig appConfig = AppConfig(
  // ...
  totalIsolate: env.appTotalIsolate,
);
```

### Setting the number in code

Call `Dox().totalIsolate()` before `startServer()`. It has priority over the config:

```dart title="bin/server.dart"
Dox().initialize(appConfig);
Dox().totalIsolate(2);
await Dox().startServer();
```

## Each isolate has its own memory

A static value, a singleton and the memory cache store exist one time in each isolate. To share data between isolates or servers, use a database, Redis or files.

For a server with more than 8 cores, see [Servers with more than 8 cores](deployment.md#give-each-isolate-its-own-memory).

## Finding the current isolate

`Dox().isolateId` is the id of the isolate that runs your code. The first isolate is 1. `Dox().isolateCount` is the number of running isolates:

```dart
int id = Dox().isolateId;
int count = Dox().isolateCount;
```

`Dox().isPrimary` is true in the first isolate only:

```dart
if (Dox().isPrimary) {
  // runs one time, not in each isolate
}
```

## Sending a message to the other isolates

`IsolateBus` sends a message from one isolate to all the other isolates of the same process. Listen in the `setup()` of a provider, and publish from any code:

```dart
IsolateBus.instance.on('users').listen(onMessage);
IsolateBus.instance.publish('users', <Object>['changed', 42]);
```

An isolate does not get its own message. `publish` can throw an `ArgumentError` for a value that can not go to a different isolate. For many servers, use Redis.

## Opening connections {#what-each-isolate-does-at-start}

Each isolate gets a copy of the config and the providers, and an open socket or a database pool can not be copied. Open them in `setup()` of a provider, not in the config. See [Providers](providers.md).

## Heavy CPU work

Heavy CPU work in a request blocks every other request on the same isolate. Run it on a worker isolate with `Dox().compute`:

```dart
Future<List<int>> renderPdf(Map<String, dynamic> data) {
  return Dox().compute(() => buildPdf(data));
}
```

The task can use only values that can go between isolates, and a closure also takes the variables around it. So make the task in a small top-level or static function. The task can not use the container, a database connection or a cache store. Read the data first and pass it in.

### Changing the number of workers

The tasks run on a pool of 4 workers, and more tasks wait in line. Set `computeWorkers` to change the number:

```dart
AppConfig(
  // ...
  computeWorkers: 8,
);
```

`compute` also works with no server, for example in a command, a test or a queue job.

## When an isolate crashes

An error in a request gives a 500, and an async error outside a request goes to the [exception handler](../the-basic/errors.md). The isolate continues. If an isolate other than the first one stops, Dox starts a new one after 1 second.

If the first isolate stops, the process exits with an error code. Let a supervisor start the process again, like Docker `restart:` or systemd `Restart=always`. See [Deployment](deployment.md#keep-it-running).

## Next steps

- [Providers](providers.md): code that runs in each isolate at start.
- [HTTP server](http-server.md): the HTTP server in each isolate.
- [Deployment](deployment.md): run the app on a server.
