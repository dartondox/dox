import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/server/dox_server.dart';

/// What Dox keeps for one request. The server keeps it
/// (`ServerAdapter.stateOf`): in a field of its request, or in an
/// `Expando`.
class RequestState {
  /// the request of a route with `Route.renderErrorsWith`
  DoxRequest? withRenderer;

  /// the handler sends the answer itself (`DoxRequest.takeOverResponse`)
  bool owned = false;

  /// a mount handler started, or Dox sent an answer for it
  bool started = false;

  /// the JSON body has a number like `1e309`, which is `Infinity` here
  bool hasInfinity = false;

  /// `RequestTimeout` answered 503, and the controller may still run
  bool timedOut = false;

  /// A `PriorityLane` did not let the request run (its own deadline, or its
  /// client left). `SingleFlight` does not give that answer to others.
  bool refusedByLane = false;

  /// What must run when the request waited in a `PriorityLane` and gets its
  /// slot, before the controller. A throw stops the request. See
  /// `SameRequest.keepClaim`.
  List<Future<void> Function()>? afterWait;

  /// the body of a `Route.webhook` as it came, when it came in parts
  Uint8List? rawBody;

  /// the state of [req], made on first use
  static RequestState of(HttpRequest req) {
    Object? state = DoxServer.adapter.stateOf(req);
    if (state is RequestState) return state;
    RequestState made = RequestState();
    DoxServer.adapter.setStateOf(req, made);
    return made;
  }

  /// the state of [req], or null when none was made
  static RequestState? peek(HttpRequest req) {
    Object? state = DoxServer.adapter.stateOf(req);
    return state is RequestState ? state : null;
  }
}
