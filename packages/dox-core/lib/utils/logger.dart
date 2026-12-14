/// coverage:ignore-file
library;

import 'package:dox_core/app.dart';
import 'package:dox_core/interfaces/app_config.dart';
import 'package:dox_core/utils/json.dart';
import 'package:dox_core/utils/log_buffer.dart';

/// one log line, see [Logger.listen]
class LogEvent {
  const LogEvent(this.level, this.message, this.data, this.tag);

  /// the level in lower case, like `info` or `error`
  final String level;
  final dynamic message;
  final dynamic data;

  /// where the line comes from, like `request`. `app` when none was given.
  final String tag;
}

/// a function that gets each log line, see [Logger.listen]
typedef LogListener = void Function(LogEvent event);

/// a function that gives fields for each log line, see [Logger.addContext].
/// It returns null when it has nothing to add.
typedef LogContext = Map<String, Object?>? Function();

class Logger {
  static final List<LogListener> _listeners = <LogListener>[];
  static final List<LogContext> _contexts = <LogContext>[];

  /// Add the fields of [provider] to each line that is written, for
  /// example the trace ID of the running request. It runs in the zone of
  /// the code that logs. In JSON the fields go at the top level, after the
  /// standard fields and before the fields of `data`. In pretty output a
  /// `trace_id` shows as its first 8 characters after the tag. Null or an
  /// error from [provider] adds nothing. With no provider, the cost is one
  /// check of an empty list.
  /// ```
  /// Logger.addContext(traceFields);
  /// Map<String, Object?>? traceFields() => <String, Object?>{'trace_id': id};
  /// ```
  static void addContext(LogContext provider) => _contexts.add(provider);

  /// stop calling [provider]. False when it was not added.
  static bool removeContext(LogContext provider) => _contexts.remove(provider);

  /// Run [listener] for every line that [log] gets, also when the logger
  /// is off or the level hides the line (eg. a debug tool that keeps
  /// the logs). An error in [listener] is dropped: a log never fails
  /// the caller.
  /// ```
  /// Logger.listen(onLog);
  /// void onLog(LogEvent e) => print('${e.level} ${e.message}');
  /// ```
  static void listen(LogListener listener) => _listeners.add(listener);

  /// stop calling [listener]. False when it was not listening.
  static bool removeListener(LogListener listener) =>
      _listeners.remove(listener);

  /// rank of each level. a line prints when its rank is at least
  /// the rank of `LoggerConfig.level`.
  static const Map<String, int> _ranks = <String, int>{
    'debug': 0,
    'info': 1,
    'success': 1,
    'warn': 2,
    'warning': 2,
    'danger': 3,
    'error': 3,
  };

  /// true when a line of [level] passes the [minLevel] setting.
  /// an unknown [minLevel] prints every line, so no log is lost.
  static bool shouldLog(String level, String minLevel) {
    int min = _ranks[minLevel.toLowerCase()] ?? 0;
    return (_ranks[level.toLowerCase()] ?? 3) >= min;
  }

  /// [tag] names where the line comes from, like `request` or `server`.
  /// No tag gives `app`. It is the third positional argument, because
  /// Dart does not allow a named argument next to the optional [data].
  /// ```
  /// Logger.info('done', null, 'billing');
  /// ```
  static void log(String level, dynamic message, [dynamic data, String? tag]) {
    // an empty tag would print `[]`
    if (tag == null || tag.isEmpty) tag = 'app';
    // `INFO` from a filter ranks as `info`
    level = level.toLowerCase();
    if (_listeners.isNotEmpty) _tell(LogEvent(level, message, data, tag));
    LoggerConfig config = Dox().config.logger;
    if (!config.enabled || !shouldLog(level, config.level)) return;
    Map<String, Object?>? context = _contexts.isEmpty ? null : _context();
    String line;
    try {
      line = _build(config, level, message, data, tag, context);
    } catch (_) {
      // data that can not become JSON must not break the caller (eg. a
      // request). Log its text instead.
      try {
        line = _build(config, level, message, data?.toString(), tag, context);
      } catch (_) {
        return;
      }
    }
    // a warning or an error is written at once, it must not be lost
    LogBuffer.write(line, now: (_ranks[level] ?? 3) >= 2);
  }

  /// The fields of every [addContext] provider; null when none has any.
  /// With one provider that has fields, its map as it is (no copy): the
  /// line only reads it.
  static Map<String, Object?>? _context() {
    Map<String, Object?>? first;
    Map<String, Object?>? merged;
    // by index: a provider may add or remove a provider while it runs
    for (int i = 0; i < _contexts.length; i++) {
      try {
        Map<String, Object?>? fields = _contexts[i]();
        if (fields == null || fields.isEmpty) continue;
        if (first == null) {
          first = fields;
        } else {
          (merged ??= <String, Object?>{...first}).addAll(fields);
        }
      } catch (_) {
        // a log never fails the caller
      }
    }
    return merged ?? first;
  }

  static void _tell(LogEvent event) {
    // a copy: a listener may remove itself
    for (LogListener listener in List<LogListener>.of(_listeners)) {
      try {
        listener(event);
      } catch (_) {
        // a log never fails the caller
      }
    }
  }

  /// log the text using info color (lightblue)
  /// ```
  /// Logger.info('using dox is fun');
  /// ```
  static void info(dynamic message, [dynamic data, String? tag]) {
    log('info', message, data, tag);
  }

  /// log the text using warn color (yellow)
  /// ```
  /// Logger.warn('careful!');
  ///
  static void warn(dynamic message, [dynamic data, String? tag]) {
    log('warn', message, data, tag);
  }

  /// log the text using success color (green)
  /// ```
  /// Logger.success('success');
  ///
  static void success(dynamic message, [dynamic data, String? tag]) {
    log('success', message, data, tag);
  }

  /// log the text using danger color (red)
  /// ```
  /// Logger.danger('failed');
  ///
  static void danger(dynamic message, [dynamic data, String? tag]) {
    log('danger', message, data, tag);
  }

  static String _build(
    LoggerConfig config,
    String level,
    dynamic message,
    dynamic data,
    String tag, [
    Map<String, Object?>? context,
  ]) {
    if (!config.prettyPrint) {
      return _log(config, level, message, data, tag, context);
    }
    Object? traceId = context?['trace_id'];
    // a short trace ID is enough to find the trace by eye
    if (traceId is String && traceId.length >= 8) {
      tag = '$tag ${traceId.substring(0, 8)}';
    }
    return _prettyLog(level, message, data, tag);
  }

  /// the colored text line, after a dim `[tag]`
  static String _prettyLog(
    String level,
    dynamic message,
    dynamic data,
    String tag,
  ) {
    String? payload = '';
    if (data == null || data is String) {
      payload = data;
    } else if (data is DateTime) {
      payload = data.toIso8601String();
    } else {
      payload = JSON.stringify(data);
    }
    Map<String, String> colors = <String, String>{
      'debug': '90',
      'info': '36',
      'warn': '33',
      'warning': '33',
      'success': '32',
      'danger': '31',
      'error': '31',
    };
    // an unknown level gets the default color
    String color = colors[level] ?? '0';
    String prefix = '\x1B[2m[$tag]\x1B[0m ';
    if (payload == null || payload.isEmpty) {
      return '$prefix\x1B[${color}m$message\x1B[0m';
    }
    return '$prefix\x1B[${color}m$message => $payload\x1B[0m';
  }

  /// one JSON line, with the standard attributes of log services
  /// (eg. datadog). A Map in [data] is merged into the top level.
  /// Any other value goes under `payload`.
  static String _log(
    LoggerConfig config,
    String level,
    dynamic message,
    dynamic data,
    String tag, [
    Map<String, Object?>? context,
  ]) {
    Map<String, dynamic> text = <String, dynamic>{
      'timestamp': DateTime.now().toIso8601String(),
      'status': level,
      'message': message.toString(),
      if (config.name.isNotEmpty)
        'logger': <String, dynamic>{'name': config.name},
    };
    // the standard fields stay; the context wins over `data`
    if (context != null) {
      for (MapEntry<String, Object?> e in context.entries) {
        // no closure per field, as putIfAbsent would make
        if (!text.containsKey(e.key)) text[e.key] = e.value;
      }
    }
    if (data is Map) {
      for (MapEntry<dynamic, dynamic> e in data.entries) {
        // the standard fields stay: a key with the same name is dropped
        String key = e.key is String ? e.key : '${e.key}';
        // `logger` is always ours: it is left out when the name is empty
        if (key == 'logger') continue;
        if (!text.containsKey(key)) text[key] = e.value;
      }
    } else if (data != null) {
      text['payload'] = data;
    }
    // added last: a `source` from the data wins, and no old field moves
    if (!text.containsKey('source')) text['source'] = tag;
    return JSON.stringify(text);
  }
}
