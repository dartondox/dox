---
icon: lucide/bell
---

# Notification channels

`dox_notification` sends the notifications of your app by SMS, Slack, Telegram, Discord, push, a database inbox and webhooks.

It adds channels to the [mail notifications](../digging-deeper/notifications.md) of `dox_mailer`. A notification that you wrote for email works with no change. Read [mail notifications](../digging-deeper/notifications.md) first: it shows how to write, send and queue a notification.

| Channel | Service |
| --- | --- |
| `MailChannel` | Your [mail](../digging-deeper/mail.md) setup, from `dox_mailer` |
| `SmsChannel` | Twilio, or your own SMS provider |
| `SlackChannel` | An incoming webhook, or a bot token with `chat.postMessage` |
| `TelegramChannel` | The Telegram Bot API |
| `DiscordChannel` | A Discord webhook |
| `PushChannel` | Firebase Cloud Messaging (HTTP v1) |
| `DatabaseChannel` | A table of the [ORM](../database/index.md), for an in-app inbox |
| `WebhookChannel` | A POST of JSON to a URL, signed with HMAC-SHA256 |

## Setup

Add the package:

```bash
dart pub add dox_notification
```

### Add the config

Put the settings in a config file. Set only the channels that you use. All the fields of `NotificationConfig` are optional:

```dart title="lib/config/notification.dart"
import 'package:dox_core/dox_core.dart';
import 'package:dox_notification/database.dart';
import 'package:dox_notification/dox_notification.dart';

NotificationConfig notificationConfig = NotificationConfig(
  sms: TwilioSmsDriver(
    accountSid: Env.get('TWILIO_SID'),
    authToken: Env.get('TWILIO_TOKEN'),
    from: Env.get('TWILIO_FROM'),
  ),
  slack: SlackConfig(botToken: Env.get('SLACK_BOT_TOKEN')),
  telegram: TelegramConfig(botToken: Env.get('TELEGRAM_BOT_TOKEN')),
  discord: DiscordConfig(webhookUrl: Env.get<String?>('DISCORD_WEBHOOK')),
  push: FcmPushDriver(
    GoogleServiceAccount.fromJson(Env.get('FCM_SERVICE_ACCOUNT')),
  ),
  database: OrmNotificationStore(),
  webhook: WebhookConfig(secret: Env.get('WEBHOOK_SECRET')),
);
```

The options of each channel are in [Channels](#channels).

### Add the provider

Add a [provider](../digging-deeper/providers.md) that extends `NotificationProvider`, and give it the config:

```dart title="lib/providers/notification_provider.dart"
import 'package:dox_notification/dox_notification.dart';
import 'package:my_app/config/notification.dart';

class AppNotificationProvider extends NotificationProvider {
  AppNotificationProvider() : super(notificationConfig);
}
```

Run `dart run build_runner build` to add the provider to `lib/generated/container.g.dart`.

### Set up mail

The mail channel uses the mailers of `dox_mailer`. To send email, also set up [mail](../digging-deeper/mail.md).

## Write a notification

A notification gives its channels in `via`. For each channel, it implements the `To...` interface of that channel, which gives the content:

```dart
class InvoicePaid extends Notification
    implements ToSms, ToSlack, ToDiscord, ToDatabase {
  InvoicePaid(this.invoice);

  final Invoice invoice;

  @override
  List<NotificationChannel> via(Object notifiable) {
    return const <NotificationChannel>[
      MailChannel(),
      SmsChannel(),
      SlackChannel(),
      DiscordChannel(),
      DatabaseChannel(),
    ];
  }

  @override
  Mailable toMail(Object notifiable) {
    return MailMessage(subject: 'Invoice paid')
      ..line('We got your payment.');
  }

  @override
  SmsMessage toSms(Object notifiable) {
    return SmsMessage('Invoice ${invoice.id} is paid');
  }

  @override
  SlackMessage toSlack(Object notifiable) {
    return SlackMessage(text: 'Invoice ${invoice.id} is paid');
  }

  @override
  DiscordMessage toDiscord(Object notifiable) {
    return DiscordMessage(
      embeds: <DiscordEmbed>[
        DiscordEmbed(title: 'Invoice ${invoice.id}', color: 0x2ecc71),
      ],
    );
  }

  @override
  Map<String, Object?> toDatabase(Object notifiable) {
    return <String, Object?>{'invoice_id': invoice.id};
  }
}
```

`via` gets the notifiable. Thus you can select the channels for each user, for example push only when the user has a device.

### Give each channel an address

The `routeNotificationFor` method of the notifiable gives the address for each channel:

```dart
class User extends Model<User> with Notifiable, HasDatabaseNotifications {
  @override
  Object? routeNotificationFor(String channel) {
    return switch (channel) {
      'mail' => Address(email!, name),
      'sms' => phone, // '+66812345678'
      'slack' => slackWebhook, // a webhook URL, or a channel ID
      'telegram' => telegramChatId, // a chat ID, or '@channel'
      'discord' => discordWebhook, // a webhook URL
      'push' => deviceTokens, // a token, a list, or PushTopic('news')
      'database' => id, // or NotifiableKey('User', '1')
      'webhook' => webhookUrl,
      _ => null,
    };
  }
}
```

When a notifiable has no route for SMS, Telegram, push, database or webhook, that channel skips it. Slack and Discord then use the default webhook or channel of their config.

## Send a notification

Send it as in [mail notifications](../digging-deeper/notifications.md#sending-notifications):

```dart
await user.notify(InvoicePaid(invoice));
await Notification.send(users, InvoicePaid(invoice));
```

To send to addresses with no model, give the routes:

```dart
await Notifications.route('slack', 'https://hooks.slack.com/services/...')
    .route('sms', '+66812345678')
    .notify(ServerDown());
```

When one channel fails, the other channels still send. At the end, you get a `NotificationException`, as in [Handling errors](../digging-deeper/notifications.md#handling-errors). The channels of this package throw a `NotificationChannelException`, with the channel name, the HTTP status and the response body. An error message never contains a bot token or a webhook URL.

## Channels

Each config has a `timeout` (30 seconds by default) and an optional `client`, for example a `DoxHttpClient` with more trusted certificates.

### SMS

Send SMS with Twilio:

```dart
TwilioSmsDriver(
  accountSid: Env.get('TWILIO_SID'),
  authToken: Env.get('TWILIO_TOKEN'),
  from: '+15551234567', // or messagingServiceSid: 'MG...'
)
```

The route is a phone number. To change the sender of one message, give `from`:

```dart
SmsMessage('Invoice 42 is paid', from: '+15557654321')
```

To use a different SMS provider, implement `SmsDriver` and give it as `sms`.

### Slack

Send to Slack with an incoming webhook or a bot token:

```dart
SlackConfig(
  botToken: Env.get('SLACK_BOT_TOKEN'), // xoxb-..., needs chat:write
  webhookUrl: Env.get('SLACK_WEBHOOK'), // for a user with no route
  defaultChannel: 'C0123456789', // with the bot token
)
```

When the route is a URL, the channel sends to that incoming webhook. Other routes are channel IDs for `chat.postMessage` with the bot token.

A message can have a sender name, an icon and Block Kit `blocks`:

```dart
SlackMessage(
  text: 'Invoice 42 is paid',
  username: 'Billing',
  iconEmoji: ':moneybag:',
)
```

### Telegram

Send to Telegram with the token of your bot:

```dart
TelegramConfig(botToken: Env.get('TELEGRAM_BOT_TOKEN'))
```

The route is a chat ID, or `@channelname` for a public channel.

A message can have a parse mode and rows of buttons:

```dart
TelegramMessage(
  '*Invoice 42* is paid',
  parseMode: 'MarkdownV2',
  buttons: <List<TelegramButton>>[
    <TelegramButton>[
      TelegramButton('Open', url: 'https://my.app/invoices/42'),
    ],
  ],
)
```

### Discord

Send to Discord with a webhook:

```dart
DiscordConfig(
  webhookUrl: Env.get('DISCORD_WEBHOOK'), // for a user with no route
  maxRetryWait: const Duration(seconds: 5), // the longest wait for a retry
)
```

The route is a webhook URL. A message can have text, a sender name and embeds:

```dart
DiscordMessage(
  content: 'Invoice 42 is paid',
  username: 'Billing',
  allowMentions: true,
)
```

A mention such as `@everyone` does not alert users, unless you set `allowMentions: true`. When Discord answers 429, the channel tries again one time.

### Push

Send push messages with Firebase Cloud Messaging. Download a service account key (JSON) from the Firebase console, in "Project settings", then "Service accounts". Keep it in an env variable or in a secret file:

```dart
FcmPushDriver(
  GoogleServiceAccount.fromJson(Env.get('FCM_SERVICE_ACCOUNT')),
  concurrency: 10, // the tokens that it sends at the same time
)
```

The route is a token, a list of tokens, `PushTopic('news')` or `PushCondition("'a' in topics && 'b' in topics")`.

A message has a title, a body and data for the app:

```dart
PushMessage(
  title: 'Invoice paid',
  body: 'We got your payment.',
  data: <String, String>{'invoice_id': '42'},
)
```

When a user removes your app, FCM answers `UNREGISTERED`. This is not an error. The channel gives the token to your handler, so that you can delete it:

```dart
PushChannel.onInvalidToken = (Object notifiable, String token) async {
  await DeviceToken().where('token', token).delete();
};
```

### Database

The database channel keeps notifications in a table, for an in-app inbox. Import `database.dart` and give an `OrmNotificationStore`:

```dart
import 'package:dox_notification/database.dart';

NotificationConfig(database: OrmNotificationStore())
```

Make the table one time, for example in a [migration](../database/migration.md):

```dart
await OrmNotificationStore.createTable();
```

The table has the columns `id` (UUID), `type`, `notifiable_type`, `notifiable_id`, `data` (JSON text), `read_at` and `created_at`. It works on PostgreSQL, MySQL, MariaDB and SQLite.

Add `HasDatabaseNotifications` to the notifiable to read its inbox:

```dart
List<DatabaseNotification> unread =
    await user.unreadNotifications(limit: 20);
int count = await user.unreadNotificationCount();
await user.markNotificationsAsRead(<String>[unread.first.id]);
await user.markNotificationsAsRead(); // all of them
await user.deleteNotifications(<String>[unread.first.id]);
```

To keep notifications in a different place, implement `NotificationStore`.

### Webhooks

Send a signed POST request with JSON to a URL:

```dart
WebhookConfig(
  secret: Env.get('WEBHOOK_SECRET'), // null: no signature
  headers: <String, String>{'x-app': 'billing'}, // sent with each call
)
```

The route is the URL. The channel sends a POST with this body:

```json
{
  "id": "<uuid>",
  "event": "invoice.paid",
  "timestamp": 1765700000,
  "data": {"invoice_id": 42}
}
```

The call has the headers `x-dox-webhook-id`, `x-dox-webhook-timestamp` and `x-dox-webhook-signature`. The receiver can use the ID to find a call that came two times. The signature is `sha256=` and the hex HMAC-SHA256 of `<timestamp>.<body>`. To check it, the receiver calls `WebhookSignature.verify`:

```dart
bool ok = WebhookSignature.verify(
  secret: secret,
  timestamp: timestampHeader,
  body: rawBodyBytes,
  signature: signatureHeader,
);
```

`verify` also refuses a timestamp that is more than 5 minutes from now. This stops replays.

## Custom channels

To send a notification another way, like to an audit table, write a channel. A channel implements `NotificationChannel` and gets the data from `toArray()`:

```dart
import 'dart:convert';

class AuditChannel implements NotificationChannel {
  @override
  Future<void> send(Object notifiable, Notification notification) async {
    // only a user has a row. An Address or an email text has none.
    if (notifiable is! User) return;
    AuditLog row = AuditLog()
      ..userId = notifiable.id
      ..data = jsonEncode(notification.toArray(notifiable));
    await row.save();
  }
}
```

Then add the channel to `via()`, and give the data in `toArray()`:

```dart
class InvoicePaid extends Notification {
  @override
  List<NotificationChannel> via(Object notifiable) {
    return <NotificationChannel>[const MailChannel(), AuditChannel()];
  }

  @override
  Map<String, Object?> toArray(Object notifiable) {
    return <String, Object?>{
      'type': 'invoice_paid',
      'invoice_id': invoiceId,
    };
  }

  // ...
}
```

To send to a service, use `routeFor(notifiable, 'line')` to get the route of the notifiable. `ApiClient('line').postJson(...)` sends the request, and changes a failure into a `NotificationChannelException`.

For SMS or push with a different provider, you do not need a new channel. Implement `SmsDriver` or `PushDriver`, and give it to the config.

## Testing

Use the drivers that keep the data in memory. They send nothing on the network:

```dart
ArraySmsDriver sms = ArraySmsDriver();
ArrayNotificationStore inbox = ArrayNotificationStore();
Notifications.configure(NotificationConfig(sms: sms, database: inbox));

await user.notify(InvoicePaid(invoice));

expect(sms.sent.single.to, '+66812345678');
expect(await user.unreadNotificationCount(), 1);
```

For mail, use `Mail.fake()`, as in [mail notifications](../digging-deeper/notifications.md#testing).

For Slack, Telegram, Discord, push and webhooks, start a local HTTP server in your test, and set its URL in the config: `SlackConfig(webhookUrl: ...)`, `TelegramConfig(apiUrl: ...)`, `TwilioSmsDriver(baseUrl: ...)`, or `FcmPushDriver(apiUrl: ...)` with `GoogleServiceAccount.fromJson(..., tokenUri: ...)`. For a webhook, use the local URL as the route.

## Without Dox

Outside a Dox app, there is no provider. Call `Notifications.configure` one time when the program starts:

```dart
Notifications.configure(notificationConfig);
```

## Next steps

- [Mail notifications](../digging-deeper/notifications.md): write, send and queue a notification.
- [Mail](../digging-deeper/mail.md): mailables, templates and transports.
- [Providers](../digging-deeper/providers.md): how the app starts a package.
- [Env](../digging-deeper/env.md): read the `.env` keys in a config file.
