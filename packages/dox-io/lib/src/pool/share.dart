/// Who gets the connections of one pool.
library;

import 'dart:collection';
import 'dart:math' as math;

/// What one isolate (a link) has of a pool, and wants of it.
class Seat {
  Seat({this.ready = true});

  /// In [keep]: all.
  static const int noLimit = 1 << 30;

  /// The VM will say when the isolate ends. It gets no slot before that.
  bool ready;

  /// its slots, also the ones on the way to it
  int held = 0;

  /// the slots that it still wants for the requests in its queue
  int wanted = 0;

  /// None of the connections that it keeps can take the next request, now or
  /// after its current ones: all are in transactions or used alone.
  bool stuck = false;

  /// The pool was full for it, and it is still busy. It takes any slot that
  /// gets free. The link knows it too, by a `full` message.
  bool greedy = false;

  /// How many connections it uses. It gives the others back when they are free.
  int keep = noLimit;

  /// It gives back each connection that it did not use for some time.
  bool spare = false;

  /// Its requests wait in its queue until it has [have] and [wanted] slots. The
  /// slots on the way to it are not in [have].
  void want(int have, int wanted, {required bool stuck}) {
    this.wanted = math.max(0, wanted - math.max(0, held - have));
    this.stuck = stuck;
  }
}

/// The rules of the fair share. It has no socket and sends no message: the
/// keeper gives the slots that it names, and tells the links what changed.
class Shares {
  Shares(this.max);

  /// the most slots of all links
  final int max;

  /// The one that got a slot last is the last one.
  final Queue<Seat> seats = Queue<Seat>();

  /// The fair share of one link: [max] by the links that have a slot or want
  /// one, at least 1.
  int get share => math.max(1, max ~/ math.max(1, _active));

  int get _active {
    int count = 0;
    for (Seat seat in seats) {
      if (seat.held > 0 || seat.wanted > 0) count++;
    }
    return count;
  }

  /// It needs a slot of another link when none is free. Else its own
  /// connections get free and take its requests.
  static bool _waits(Seat seat, int share) =>
      seat.ready && seat.wanted > 0 && (seat.held < share || seat.stuck);

  /// The seat for the next free slot, or null: first one that waits, then one
  /// that has a request for it, then one that is busy.
  Seat? next() {
    int share = this.share;
    Seat? wants;
    Seat? busy;
    for (Seat seat in seats) {
      if (!seat.ready) continue;
      if (_waits(seat, share)) return seat;
      if (seat.wanted > 0) {
        wants ??= seat;
      } else if (seat.greedy) {
        busy ??= seat;
      }
    }
    return wants ?? busy;
  }

  /// [seat] got a slot.
  void gave(Seat seat) {
    seat.held++;
    if (seat.wanted > 0) seat.wanted--;
    seats
      ..remove(seat)
      ..add(seat);
  }

  /// Sets the limits, after all free slots are given: a link that waits now
  /// needs one of another link. Gives the seats whose limits changed.
  ///
  /// - Another link waits: one less than now, and not more than the share. At
  ///   least 1, or 0 when there are fewer slots than links: then they go round.
  ///   So a link with all its share in transactions still gets one more.
  /// - Another link is greedy with less than its share: the share.
  /// - Else no limit.
  ///
  /// The share is only a limit against links that are busy. While another link
  /// wants more, the connections that nobody uses are for all, see
  /// [Seat.spare].
  List<Seat> limit() {
    int active = _active;
    int share = this.share;
    int waiting = 0;
    int greedy = 0;
    int hungry = 0;
    for (Seat seat in seats) {
      if (_waits(seat, share)) waiting++;
      if (!seat.greedy) continue;
      greedy++;
      if (seat.held < share) hungry++;
    }
    List<Seat> changed = <Seat>[];
    for (Seat seat in seats) {
      bool waits = _waits(seat, share);
      bool othersWait = waiting > (waits ? 1 : 0);
      bool othersGreedy = greedy > (seat.greedy ? 1 : 0);
      bool othersHungry = hungry > (seat.greedy && seat.held < share ? 1 : 0);
      int keep = Seat.noLimit;
      if (othersWait) {
        keep = max < active
            ? math.max(0, seat.held - 1)
            : math.max(1, math.min(share, seat.held - 1));
      } else if (othersHungry) {
        keep = share;
      }
      bool spare = !waits && !seat.greedy && (othersWait || othersGreedy);
      if (keep == seat.keep && spare == seat.spare) continue;
      seat
        ..keep = keep
        ..spare = spare;
      changed.add(seat);
    }
    return changed;
  }
}
