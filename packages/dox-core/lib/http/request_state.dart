import 'dart:async';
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

  /// The request is in a `PriorityLane` that did not start it (yet), or in
  /// the queue of a `BatchRequest`. It stays true when the lane refuses it
  /// or the batch skips it: then nothing ran, and `SingleFlight` does not
  /// give that answer to other requests.
  bool heldByLane = false;

  /// The `PriorityLane` of the route, once the request came to it.
  PriorityLane? lane;

  /// When the request came to its lane, on the clock of the lane. With a
  /// `SingleFlight` before the lane: when it came there. The deadline
  /// counts from it.
  int? laneArrival;

  /// The place of the request in the queue of its lane, the lowest goes
  /// first. A merged request with a better one gives it to the first request.
  double? laneRank;

  /// Moves the request to [laneRank], while it is in the queue.
  void Function()? moveInLane;

  /// What must run when a `PriorityLane` starts the request, just before the
  /// controller. `waited` is true when it was in the queue. A throw stops
  /// the request.
  List<FutureOr<void> Function(bool waited)>? onLaneStart;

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
