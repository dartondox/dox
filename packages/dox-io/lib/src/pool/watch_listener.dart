part of 'engine.dart';

/// What an isolate has of a [Watch], see [Engine.openWatch]. A driver adds what
/// it does with the news.
///
/// It does not keep the isolate alive.
abstract base class WatchListener {
  /// null before the open, and after the end
  _Link? _link;
  int _number = 0;
  bool _opened = false;

  /// The watch published [bytes]. The last ones come also at the start.
  void news(Uint8List bytes);

  /// The watch ended, and nothing comes any more. [error]: why, or null when
  /// another isolate closed it. Not after a [close] here. To go on, open it
  /// again, after some time when there is an [error].
  void ended(Object? error);

  /// It gets the news.
  bool get isOpen => _link != null;

  /// Says [bytes] to the watch, see [Watch.told]. Does nothing after the end.
  void tell(Uint8List bytes) =>
      _link?.sendSoon(Say.tell, <Object>[_number, bytes]);

  /// No news any more. The watch ends with the last close of its opens.
  void close() {
    _Link? link = _link;
    if (link == null) return;
    _link = null;
    link._listeners.remove(_number);
    link.sendSoon(Say.leaveWatch, <Object>[_number, _opened]);
  }

  void _enter(_Link link, int number, bool opened) {
    if (_link != null) throw StateError('the listener has a watch already');
    _link = link;
    _number = number;
    _opened = opened;
  }

  void _end(Object? error) {
    _link = null;
    ended(error);
  }
}
