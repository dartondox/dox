import 'dart:typed_data';
import 'dart:io';

/// The addresses of a host in the sequence to try them (RFC 8305, 4):
/// the family of the first address, then the other family, and so on. A
/// host with 8 IPv6 addresses and 8 IPv4 addresses must not send only IPv6
/// addresses to the connect race, as the race holds only a few of them.
List<InternetAddress> interleaveAddresses(List<InternetAddress> found) {
  if (found.length < 2) return found;
  bool v6 = found.first.type == InternetAddressType.IPv6;
  List<InternetAddress> same = <InternetAddress>[];
  List<InternetAddress> other = <InternetAddress>[];
  for (InternetAddress address in found) {
    bool is6 = address.type == InternetAddressType.IPv6;
    (is6 == v6 ? same : other).add(address);
  }
  if (other.isEmpty) return found;
  List<InternetAddress> out = <InternetAddress>[];
  for (int i = 0; i < same.length || i < other.length; i++) {
    if (i < same.length) out.add(same[i]);
    if (i < other.length) out.add(other[i]);
  }
  return out;
}

/// The bytes of one address in a request record: the family, a u16 port
/// (0 here, the request puts its own) and 16 bytes of address.
const int addressBlock = 19;

/// All [found] as blocks, one after the other, made once for a lookup.
Uint8List encodeAddresses(List<InternetAddress> found) {
  Uint8List out = Uint8List(found.length * addressBlock);
  for (int i = 0; i < found.length; i++) {
    Uint8List raw = found[i].rawAddress;
    int at = i * addressBlock;
    out[at] = raw.length == 16 ? 6 : 4;
    out.setRange(at + 3, at + 3 + raw.length, raw);
  }
  return out;
}

// The sequence in which the addresses of a request are tried, from
// `index` on. An address that won before (`front`, a place after `index`)
// goes first, and is not in the rest of the sequence. When it was tried
// already (`tried`), it is not in the sequence at all.

/// How many addresses are left to try.
int dialCount(int length, int index, int front, bool tried) =>
    length - index - (front > index && tried ? 1 : 0);

/// The place in the list of the address at place [i] of the sequence.
int dialSlot(int index, int front, bool tried, int i) {
  bool head = front > index && !tried;
  if (head) {
    if (i == 0) return front;
    i--;
  }
  int k = index + i;
  if (front > index && k >= front) k++;
  return k;
}

/// The index after [count] addresses of the sequence were tried.
int dialAdvance(int index, int front, bool tried, int count) {
  bool head = front > index && !tried;
  int k = index + count - (head ? 1 : 0);
  if (front > index && k >= front) k++;
  return k;
}
