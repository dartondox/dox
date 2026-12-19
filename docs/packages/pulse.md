---
icon: lucide/activity
---

# Pulse

`dox_pulse` is a dashboard and a supervisor for your queues: it runs the workers and shows the jobs, the failures and the metrics at `/pulse`.

Use it in production to see what the [queue](../digging-deeper/queue.md) does, to retry failed jobs and to keep the correct number of workers on each queue.

## Setup

Pulse runs the jobs of the [queue](../digging-deeper/queue.md) and keeps its data in the database, so it needs the queue (`dox add queue`), the [ORM](../database/index.md) and `dox_migration`. `dox add orm` adds the ORM and `dox_migration`.

Use the `database` or the `redis` [queue driver](../digging-deeper/queue.md). With the `sync` driver, Pulse records no jobs and the dashboard stays empty.

Add Pulse with one command:

```bash
dox add pulse
dox migrate
```

`dox add pulse` writes the config, the provider, the file `bin/pulse.dart` and a [migration](../database/migration.md) for the Pulse tables. It never overwrites a file. Without `dox_migration`, it does not write the migration. `dox migrate` makes the tables.

### Set up by hand

To set up Pulse without `dox add`, add the package and write the migration. Your app must have the queue, the ORM and `dox_migration`, because the migration imports `dox_migration`:

```bash
dart pub add dox_pulse
dox pulse:table
dox migrate
```

Put the settings in a config file. With no options, Pulse uses the defaults:

```dart title="lib/config/pulse.dart"
import 'package:dox_pulse/dox_pulse.dart';

PulseConfig pulseConfig = PulseConfig();
```

Add a [provider](../digging-deeper/providers.md) that extends `PulseProvider`, and give it the config:

```dart title="lib/providers/pulse_provider.dart"
import 'package:dox_pulse/dox_pulse.dart';
import 'package:my_app/config/pulse.dart';

class AppPulseProvider extends PulseProvider {
  AppPulseProvider() : super(pulseConfig);
}
```

Add the file that starts the supervisors:

```dart title="bin/pulse.dart"
import 'dart:io';

import 'package:dox_pulse/dox_pulse.dart';
import 'package:my_app/config/app.dart';
import 'package:my_app/config/pulse.dart';

Future<void> main(List<String> args) async {
  exitCode = await PulseRunner(
    app: appConfig,
    config: pulseConfig,
  ).run(args);
}
```

Add the build tools, if your app does not have them. Then run the build to add the provider to `lib/generated/container.g.dart`:

```bash
dart pub add dev:dox_builder dev:build_runner
dart run build_runner build
```

### Start the supervisors

Start Pulse next to the server, in place of `dox queue:work`:

```bash
dox pulse
```

Pulse starts the workers of your queues and keeps them in operation. `dart run bin/pulse.dart` does the same.

### Open the dashboard

Start the app, then open the dashboard in the browser:

```text
http://127.0.0.1:3000/pulse
```

## Configuration

### Change the path

Set `path` to move the dashboard:

```dart
PulseConfig(path: '/admin/pulse')
```

### Use another database connection

The tables are on the default connection. Set `connection` to keep them away from the data of the app:

```dart
PulseConfig(connection: 'pulse')
```

Add a connection with that name to `connections` in `lib/config/database.dart`. `dox migrate` uses only the default connection, so the Pulse migration needs its own folder and its own script.

Move the Pulse migration out of `db/migration` before you run `dox migrate`:

```bash
mkdir -p db/pulse
mv db/migration/*_create_pulse_tables.dart \
    db/pulse/create_pulse_tables.dart
```

Add a script that runs it on the `pulse` connection:

```dart title="bin/migrate_pulse.dart"
import 'dart:io';

import 'package:dox_migration/dox_migration.dart';
import 'package:my_app/config/database.dart';

import '../db/pulse/create_pulse_tables.dart';

Future<void> main(List<String> args) async {
  exitCode = await Migrator(
    migrations: <MigrationEntry>[
      MigrationEntry('create_pulse_tables', CreatePulseTables()),
    ],
    directory: Directory('db/pulse'),
    config: databaseConfig.connections['pulse'],
  ).run(args);
}
```

Run the script to make the tables:

```bash
dart run bin/migrate_pulse.dart
```

### Turn Pulse off

Pulse is on in all environments. Set `enabled` to false to record no jobs and to add no dashboard:

```dart
PulseConfig(enabled: false)
```

### All options

| Option | Default | Meaning |
| --- | --- | --- |
| `enabled` | `true` | Pulse records the jobs and adds the dashboard only when it is true. |
| `path` | `/pulse` | The path of the dashboard. |
| `connection` | the default connection | The database connection of the tables. |
| `authorize`, `middleware` | none | [Who can open the dashboard](#who-can-open-the-dashboard). |
| `environments` | one supervisor on the queue `default` | [The supervisors](#supervisors) of each `APP_ENV`. |
| `waits` | none | The [alert limit](#long-wait-alerts) of each queue. |
| `defaultWait` | 60 seconds | The alert limit of a queue that is not in `waits`. Zero turns the alert off. |
| `alerts` | none | [Where the alerts go](#send-the-alerts). |
| `silenced` | none | The [jobs that do not show](#silence-a-job) in the completed list. |
| `autoTags` | `true` | Makes [tags from the id fields](#automatic-tags) of a job. |
| `tagger` | none | Gives [more tags](#tag-every-job) to each job. |
| `hiddenFields` | see [Hide secrets](#hide-secrets) | The fields of the job data to hide. |
| `schedule` | none | Shows your [scheduled tasks](#scheduled-tasks) on the Schedule page. |
| `trim` | `PulseTrim()` | [How long Pulse keeps its data](#remove-old-data). |
| `store` | the default cache store | The [cache store](../digging-deeper/cache.md) of the task locks. Set a Redis store when [many servers](#run-on-many-servers) run Pulse. |
| `heartbeat` | 3 seconds | How frequently a supervisor writes its status and reads the commands of the dashboard. |

## Who can open the dashboard

In `development`, `local`, `test` and `testing`, everyone can open the dashboard. In all other environments the dashboard answers 403 until you set `authorize`.

!!! warning
    The dashboard shows the data and the errors of your jobs. A user of the dashboard can also delete jobs and stop the workers. Set `authorize` and let only trusted users in.

`authorize` gets the request and says if the dashboard opens. `middleware` runs before it. Use [`AuthMiddleware`](../security/authentication.md) there, so that `authorize` can read `req.auth`:

```dart
PulseConfig(
  middleware: <Object>[AuthMiddleware()],
  authorize: (DoxRequest req) => req.auth?.id() == 1,
)
```

## Supervisors

A **supervisor** runs the worker processes of a list of queues. It starts a process again when the process stops, and it can move processes to the queues that have the most work.

### Set the supervisors of each environment

`environments` gives the supervisors for each value of `APP_ENV`. The key `*` is for all other environments:

```dart
PulseConfig(
  environments: <String, List<SupervisorConfig>>{
    'production': <SupervisorConfig>[
      SupervisorConfig(
        name: 'supervisor-1',
        queues: <String>['high', 'default'],
        maxProcesses: 10,
        tries: 3,
      ),
    ],
    '*': <SupervisorConfig>[
      SupervisorConfig(maxProcesses: 3),
    ],
  },
)
```

Each supervisor of one environment must have its own `name`.

### Balance the processes

`balance` says how a supervisor divides its processes between its queues:

| Value | What it does |
| --- | --- |
| `Balance.auto` | Moves the processes to the queues with the most work. This is the default. |
| `Balance.simple` | Divides `maxProcesses` equally between the queues. Each queue gets a minimum of one process. |
| `Balance.off` | Runs `maxProcesses` processes. Each process works all the queues, the first queue first. |

With `Balance.auto`, each queue keeps a minimum of `minProcesses`, and the supervisor runs a maximum of `maxProcesses` for all its queues together:

```dart
SupervisorConfig(
  queues: <String>['high', 'default'],
  balance: Balance.auto,
  autoScalingStrategy: AutoScalingStrategy.time,
  minProcesses: 1,
  maxProcesses: 10,
  balanceMaxShift: 1,
  balanceCooldown: Duration(seconds: 3),
)
```

`AutoScalingStrategy.time` reads the work of a queue as its pending jobs multiplied by their average run time. `AutoScalingStrategy.size` reads only the number of pending jobs.

### All supervisor options

| Option | Default | Meaning |
| --- | --- | --- |
| `name` | `supervisor-1` | The name of the supervisor. The dashboard shows it after the host name. |
| `connection` | the main connection | The [queue connection](../digging-deeper/queue.md#queue-connections) of the queues. |
| `queues` | `default` | The queues. The first one goes first. |
| `balance` | `Balance.auto` | How the processes are divided between the queues. |
| `autoScalingStrategy` | `AutoScalingStrategy.time` | What `Balance.auto` reads as the work of a queue. |
| `minProcesses` | `1` | With `Balance.auto`, the minimum number of processes of each queue. With 0, an empty queue can have no process. |
| `maxProcesses` | `4` | The maximum number of processes of the supervisor. |
| `balanceMaxShift` | `1` | With `Balance.auto`, how many processes a queue can get or lose in one step. |
| `balanceCooldown` | 3 seconds | With `Balance.auto`, the time between two steps. |
| `concurrency` | `1` | Jobs at the same time in each process. |
| `tries` | `1` | The tries of a job that does not set `tries`. |
| `timeout` | 60 seconds | The maximum run time of a job that does not set `timeout`. |
| `sleep` | 3 seconds | The time that a process waits when its queues are empty. |
| `backoff` | none | The time before each retry of a job that does not set `backoff`. |
| `timeoutGrace` | none | After a timeout, how long the process waits for the old run to stop. |
| `maxJobs` | no limit | A process starts again after this number of jobs. |
| `maxTime` | no limit | A process starts again after this time. |
| `memory` | no limit | A process starts again when it uses more than this number of MB. |

### Pause and stop the supervisors

`dox pulse:pause` tells the supervisors to take no new jobs. `dox pulse:continue` tells them to take jobs again. `dox pulse:terminate` stops Pulse after the jobs that run:

```bash
dox pulse:pause
dox pulse:continue
dox pulse:terminate
```

`--supervisor` sends the command to one supervisor. Give the full name that `dox pulse:supervisors` shows:

```bash
dox pulse:pause --supervisor=web-1:supervisor-1
```

`dox pulse:terminate` stops the full `dox pulse` process, with all its supervisors. The buttons on the Overview page do the same as these commands.

## Use the dashboard

The menu has these pages:

| Page | Shows |
| --- | --- |
| Overview | The status of Pulse, the jobs each minute, the failed jobs of the last 7 days, and each queue with its pending jobs, its processes and its wait. It also shows the supervisors. |
| Monitoring | The [monitored tags](#monitor-a-tag) and the number of their jobs. |
| Pending | The jobs that wait or run. |
| Completed | The jobs that ended without an error. |
| Silenced | The completed runs of the [silenced jobs](#silence-a-job). |
| Failed | The failed jobs, with their error. |
| Metrics | The throughput, the failures, the run time and the wait of the last hour, for each queue and each job class. Click a row to see the charts. |
| Batches | The [job batches](../digging-deeper/queue.md#job-batching), with their progress and their jobs. |
| Schedule | The runs of the [scheduled tasks](#scheduled-tasks). |

On a job list, the search box finds a part of a job name, a part of a tag, or a full job id. The queue filter shows the jobs of one queue. **Go live** refreshes the page every 5 seconds, and **Live** stops the refresh.

Click a job to see its page: the queue, the tries, the wait, the run time, the tags, the data, and the error with its stack trace. The switch at the bottom of the menu sets the theme.

### Retry failed jobs

On the page of a failed job, **Retry** puts the job back on its queue. **Forget** deletes the job from the failed jobs, and you cannot retry it after that.

On the Failed page, **Retry all** retries all the failed jobs of the list, with the search and the filters that you set. On the page of a batch, a button retries the failed jobs of that batch.

### Retry from code

`Pulse.retry` and `Pulse.forget` take the id of a failed job. They return false when the job is not found:

```dart
bool retried = await Pulse.retry(jobId);
bool deleted = await Pulse.forget(jobId);
```

`Pulse.retryAll` retries all failed jobs, or only those that match `tag`, `queue`, `search` or `batchId`. It returns the number of jobs that it put back:

```dart
int count = await Pulse.retryAll(queue: 'emails', tag: 'order:5');
```

### Clear a queue

**Clear** on the Overview page deletes all the jobs that wait on a queue. Pulse uses the [queue connection](../digging-deeper/queue.md#queue-connections) of the supervisors that work the queue. If no supervisor works it, Pulse uses the main connection. For a queue on more than one connection, the page shows one button for each connection.

`Pulse.clearQueue` does the same from code, and returns the number of deleted jobs:

```dart
int count = await Pulse.clearQueue('emails');
```

When the queue is on more than one connection, `Pulse.clearQueue` uses the main connection if it is one of them. If it is not, the method throws an `ArgumentError`. Give the name of the connection to select one:

```dart
int count = await Pulse.clearQueue('emails', connection: 'second');
```

The command does the same:

```bash
dox pulse:clear emails --connection=second
```

!!! note
    When two connections have a queue with the same name and you clear one, the Pending page also hides the jobs that wait on the other. Those jobs stay in their queue, and they show again when a worker takes them.

## Tags

A **tag** is a label on a job, like `order:5`. The job lists show the tags, and you can search for them.

### Add tags to a job

Add the `Tagged` mixin to a job, and return its tags from `tags()`:

```dart
@Job()
class ProcessOrder extends DoxJob with Tagged {
  ProcessOrder({required this.orderId});

  final int orderId;

  @override
  List<String> tags() => <String>['orders'];

  @override
  Future<void> handle() async {
    // ...
  }
}
```

### Automatic tags

Pulse makes a tag from each field of the job data whose name ends in `Id`, `_id` or `ID`. The job above also gets the tag `order:5` when `orderId` is 5. Set `autoTags` to false to turn this off:

```dart
PulseConfig(autoTags: false)
```

### Tag every job

`tagger` gets each job and its data, and returns more tags:

```dart
PulseConfig(
  tagger: (DoxJob job, Map<String, Object?> data) =>
      <String>['plan:${data['plan']}'],
)
```

A job keeps a maximum of 32 tags.

### Monitor a tag

On the Monitoring page, add a tag such as `user:42`. Pulse then keeps the jobs with that tag for a minimum of 7 days, and the page shows how many of them failed.

## Silence a job

A job that runs very frequently can fill the Completed page. Add the `Silenced` mixin to move its completed runs to the Silenced page:

```dart
@Job()
class PingServer extends DoxJob with Silenced {
  // ...
}
```

For a job that you cannot change, put its name in `silenced`:

```dart
PulseConfig(silenced: <String>['PingServer'])
```

The metrics count a silenced job too, and its failures show on the Failed page.

## Long-wait alerts

The **wait** of a queue is the time that the workers need to empty it: the pending jobs multiplied by their average run time, divided by the number of processes. Pulse does a check of each queue every minute, and sends an alert when the wait is longer than the limit.

### Set the limits

`waits` sets the limit of a queue by its name, and `defaultWait` sets the limit of all other queues. A limit of zero turns the alert off:

```dart
PulseConfig(
  waits: <String, Duration>{
    'high': Duration(seconds: 20),
    'reports': Duration.zero,
  },
  defaultWait: Duration(seconds: 60),
)
```

### Send the alerts

`alerts` says where the alerts go. Pulse sends them through [Notifications](notification.md):

```dart
PulseConfig(
  alerts: PulseAlerts(
    mail: 'ops@example.com',
    slack: 'https://hooks.slack.com/services/...',
    dashboardUrl: 'https://example.com/pulse',
  ),
)
```

| Option | Default | Meaning |
| --- | --- | --- |
| `mail` | none | An email address. Your app must have [mail](../digging-deeper/mail.md) set up. |
| `slack` | none | A Slack webhook URL. A channel id also works, with the bot token of your [Slack config](notification.md#slack). |
| `discord` | none | A Discord webhook URL. |
| `telegram` | none | A Telegram chat id. Your app must have the [Telegram config](notification.md#telegram). |
| `cooldown` | 5 minutes | A queue gets a maximum of one alert in this time. |
| `dashboardUrl` | none | The address of the dashboard, for the link in the alert. |

### Listen in code

`Pulse.onLongWait` runs your function for each alert, also when `alerts` is empty. Add it in a [provider](../digging-deeper/providers.md), because the check runs in the `dox pulse` process:

```dart
Pulse.onLongWait((LongWait wait) {
  Logger.warn(wait.summary);
});
```

`LongWait` has the `queue`, the `wait`, the `limit`, the number of `pending` jobs and `processes`, and how long the `oldest` job waits.

## Hide secrets

Pulse replaces the secret values of the job data with `********` before it saves a job. By default it hides these fields, at all depths:

```text
password, password_confirmation, token, access_token, refresh_token,
secret, client_secret, api_key, apikey, card_number, cvv
```

Give your own list to `hiddenFields` to hide more. The list replaces the default, so keep the default in it. The case of the names is ignored:

```dart
PulseConfig(
  hiddenFields: <String>[
    ...PulseConfig.defaultHiddenFields,
    'license_key',
  ],
)
```

Pulse saves no data for an [encrypted job](../digging-deeper/queue.md#encrypting-job-data).

!!! warning
    Pulse does not hide the messages and the stack traces of errors. Do not put secrets in them.

## Scheduled tasks

The Schedule page shows each run of your [scheduled tasks](../digging-deeper/scheduler.md): the result, the time that it took and the error. Give your schedule function to `schedule` to also see all the tasks and their next run:

```dart title="lib/config/pulse.dart"
import 'package:dox_pulse/dox_pulse.dart';
import 'package:my_app/config/schedule.dart';

PulseConfig pulseConfig = PulseConfig(schedule: schedule);
```

## Remove old data

While `dox pulse` runs, it removes old data every 5 minutes. `trim` sets how long each type of data stays. For example, keep the completed jobs for 6 hours and the failed jobs for 14 days:

```dart
PulseConfig(
  trim: PulseTrim(
    completed: Duration(hours: 6),
    failed: Duration(days: 14),
  ),
)
```

| Option | Default | Keeps |
| --- | --- | --- |
| `completed` | 60 minutes | Completed and silenced jobs. |
| `failed` | 7 days | Failed jobs, and the batches. |
| `pending` | 7 days | Jobs that did not end. |
| `recent` | 60 minutes | Jobs that were deleted before they ended, for example from a queue that you cleared. |
| `monitored` | 7 days | Jobs with a [monitored tag](#monitor-a-tag). If the time of their type is longer, Pulse uses that time. |
| `metrics` | 1 day | The metrics. |
| `taskRuns` | 1 day | The runs of the scheduled tasks. |

`dox pulse:prune` removes the old data immediately.

## Commands

| Command | What it does |
| --- | --- |
| `dox pulse` | Starts the supervisors of `APP_ENV`. |
| `dox pulse:status` | Says if Pulse is running, paused or inactive. |
| `dox pulse:supervisors` | Lists the supervisors, with their status and their processes. |
| `dox pulse:pause [--supervisor=NAME]` | Tells the supervisors to take no new jobs. |
| `dox pulse:continue [--supervisor=NAME]` | Tells the supervisors to take jobs again. |
| `dox pulse:terminate [--supervisor=NAME]` | Stops Pulse after the jobs that run. |
| `dox pulse:snapshot` | Saves the metrics immediately. |
| `dox pulse:prune` | Removes the old data immediately. |
| `dox pulse:clear [queue] [--connection=NAME]` | Deletes the jobs that wait on a queue. The default queue is `default`. |
| `dox pulse:table` | Writes the migration of the tables. |
| `dox pulse:install` | Sets up Pulse in the app. `dox add pulse` runs it. |

You can run all of these commands except `pulse:table` and `pulse:install` without the `dox` CLI, for example `dart run bin/pulse.dart status`. With no command, `dart run bin/pulse.dart` starts the supervisors, the same as `dox pulse`.

## Deploy

In production, run `dox pulse` or `dart run bin/pulse.dart` as its own process, next to the web server. Let a process manager start it again when it stops, like `Restart=always` in systemd:

```ini
# /etc/systemd/system/pulse.service
[Service]
WorkingDirectory=/srv/app
ExecStart=/usr/bin/env dart run bin/pulse.dart
EnvironmentFile=/srv/app/.env
Restart=always

[Install]
WantedBy=multi-user.target
```

### Restart after a deploy

Pulse keeps your code in memory, so stop it after each deploy:

```bash
dox pulse:terminate
```

Pulse stops after the jobs that run, and your process manager starts it again with the new code. The command exits with code 1 when no supervisor runs.

Ctrl+C and SIGTERM stop Pulse in the same way. A second signal stops it immediately. `dox queue:restart` stops Pulse too.

### Run on many servers

Two servers can run `dox pulse` with the same config, because Pulse puts the host name before the name of each supervisor. Set `store` to a Redis [cache store](../digging-deeper/cache.md), so that only one server at a time saves the metrics, sends the alerts and removes old data:

```dart
PulseConfig(store: 'redis')
```

## Next steps

- [Queue](../digging-deeper/queue.md): write and dispatch the jobs that Pulse runs.
- [Notifications](notification.md): set up the channels of the alerts.
- [Scheduler](../digging-deeper/scheduler.md): define the tasks of the Schedule page.
- [Authentication](../security/authentication.md): log the user in before `authorize`.
