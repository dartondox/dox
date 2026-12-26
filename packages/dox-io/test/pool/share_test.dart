import 'package:dox_io/pool.dart';
import 'package:test/test.dart';

/// Links with no isolate: they do what the messages of the keeper say.
class Table {
  Table(this.max, int links) : shares = Shares(max) {
    for (int i = 0; i < links; i++) {
      seats.add(Seat());
      shares.seats.add(seats.last);
    }
  }

  final int max;
  final Shares shares;
  final List<Seat> seats = <Seat>[];

  int get free => max - seats.fold(0, (int n, Seat seat) => n + seat.held);

  /// like the keeper after each message
  void balance() {
    while (free > 0) {
      Seat? seat = shares.next();
      if (seat == null) break;
      shares.gave(seat);
    }
    for (Seat seat in seats) {
      if (seat.ready && seat.wanted > 0) seat.greedy = true;
    }
    shares.limit();
    expect(free, greaterThanOrEqualTo(0));
  }

  void want(int link, int count, {bool stuck = false}) {
    seats[link].want(seats[link].held, count, stuck: stuck);
    balance();
  }

  /// The free connections over the limits go back, until nothing changes.
  void drain() {
    for (int i = 0; i < 100; i++) {
      Iterable<Seat> over = seats.where((Seat s) => s.held > s.keep);
      if (over.isEmpty) return;
      over.first.held--;
      balance();
    }
    fail('it never ends');
  }

  List<int> get held => <int>[for (Seat seat in seats) seat.held];
  List<int> get keep => <int>[for (Seat seat in seats) seat.keep];
}

const int none = Seat.noLimit;

void main() {
  test('one link alone gets all, with no limit', () {
    Table t = Table(4, 2)..want(0, 9);
    expect(t.held, <int>[4, 0]);
    expect(t.keep, <int>[none, none]);
    expect(t.seats[0].greedy, isTrue);
    expect(t.seats[0].spare, isFalse);
  });

  test('a second busy link gets its share, and no more goes round', () {
    Table t = Table(4, 2)
      ..want(0, 9)
      ..want(1, 9);
    expect(t.keep[0], 2);
    t.drain();
    expect(t.held, <int>[2, 2]);
    // their queues are on their connections now
    t
      ..want(0, 0)
      ..want(1, 0);
    t.drain();
    expect(t.held, <int>[2, 2]);
  });

  test('stuck: all of its share is in transactions, it gets one more', () {
    Table t = Table(8, 2)
      ..want(0, 8)
      ..want(0, 0)
      ..want(1, 4)
      ..drain();
    expect(t.held, <int>[4, 4]);
    t.want(1, 1);
    expect(t.keep[0], none, reason: 'its own connections get free');
    t
      ..want(1, 1, stuck: true)
      ..drain();
    expect(t.held, <int>[3, 5]);
    // never the last one
    for (int i = 0; i < 5; i++) {
      t
        ..want(1, 1, stuck: true)
        ..drain();
    }
    expect(t.held, <int>[1, 7]);
    t.seats[0].greedy = true;
    t.want(1, 0);
    expect(t.keep[1], 4, reason: 'the first one is busy, under its share');
  });

  test('fewer slots than links: they go round', () {
    Table t = Table(2, 3)
      ..want(0, 1)
      ..want(1, 1)
      ..want(2, 1);
    expect(t.held, <int>[1, 1, 0]);
    expect(t.keep, <int>[0, 0, none]);
    t.seats[0].held--;
    t.balance();
    expect(t.held, <int>[0, 1, 1]);
    expect(t.keep[1], none, reason: 'nobody waits');
  });

  test('an idle link gives what it does not use to a busy one', () {
    Table t = Table(4, 2)
      ..want(1, 2)
      ..want(0, 9);
    expect(t.held, <int>[2, 2]);
    t.want(0, 0);
    expect(t.seats[1].spare, isTrue);
    expect(t.keep[1], none);
    // not used for some time
    t.seats[1].held -= 2;
    t.balance();
    expect(t.held, <int>[4, 0], reason: 'the greedy one gets them');
    // the first one is idle: nobody wants anything
    t.seats[0].greedy = false;
    t.balance();
    expect(t.seats[1].spare, isFalse);
    // the other one is back
    t
      ..want(1, 4)
      ..drain();
    expect(t.held, <int>[2, 2]);
  });

  test('a link that went idle does not wait any more', () {
    Table t = Table(2, 2)
      ..want(0, 2)
      ..want(1, 1);
    expect(t.keep[0], 1);
    t.want(1, 0);
    // also when its message to stop is late, it takes nothing from others
    t.seats[1].greedy = false;
    t.balance();
    expect(t.keep[0], none);
    expect(t.seats[0].spare, isFalse);
  });

  test('a link that is not ready gets nothing', () {
    Table t = Table(2, 1);
    t.seats[0].ready = false;
    t.want(0, 1);
    expect(t.held, <int>[0]);
    t.seats[0].ready = true;
    t.balance();
    expect(t.held, <int>[1]);
  });

  test('slots on the way count, so no request gets two', () {
    Seat seat = Seat()..held = 3;
    // the link had 1 when it asked for 4 more
    seat.want(1, 4, stuck: false);
    expect(seat.wanted, 2);
    // one that it has can be gone at the keeper
    seat.want(4, 1, stuck: false);
    expect(seat.wanted, 1);
  });
}
